## World/time foundation (M2.1): game clock (calendar + time of day), rounds
## and heartbeats, the deterministic event loop (delayed commands, action
## stacks), the natives that need the clock or scheduler, and module load.
## Sim time is ms since module start and never goes backwards; the calendar
## is derived from it at the module's minutes-per-hour rate.

import std/[algorithm, math, options, streams, strutils, tables]

import neverwinter/[resman, resref, gff]
import newnw/[nwvm, natives, host, rules]

type
  ResourceResolver* = proc (resref, ext: string): Option[string]

  CalendarTime* = object
    year*, month*, day*, hour*, minute*, second*, millisecond*: int32

  GameClock* = ref object
    hoursPerDay*, daysPerMonth*, monthsPerYear*: int32
    dawnHour*, duskHour*: int32  # module Mod_DawnHour / Mod_DuskHour
    minPerHour*: int32           # real minutes per game hour; 0 = real time
    gameMs*: int64               # since year 0, month 1, day 1, 00:00:00.000
    simMs*: int64                # sim time of the last tick
    baseSimMs*, baseGameMs*: int64  # rate-mapping anchor (moved by set*)

  TimedEvent* = object
    dueMs*: int64
    ownerId*: uint32
    action*: VmValue

  World* = ref object
    host*: ScriptHost
    clock*: GameClock
    rules*: Rules              # character rules tables (optional)
    simMs*: int64                # ms since module start
    round*: int64                # simMs div RoundMs
    delayed*: seq[TimedEvent]    # DelayCommand events, schedule order
    hbIds*: seq[uint32]          # objects with a heartbeat script, id order
    nextHbMs*: int64
    maxBurst*: int               # script runs allowed at one sim timestamp
    burstAt*: int64              # sim timestamp the budget belongs to (-1 = none)
    burstLeft*: int              # runs left at burstAt
    haltedAt*: int64             # sim ms of the last pass's burst halt (-1 = none)

proc `$`*(t: CalendarTime): string =
  $t.year & "/" & $t.month & "/" & $t.day & " " & $t.hour & ":" &
    align($t.minute, 2, '0') & ":" & align($t.second, 2, '0') & "." &
    align($t.millisecond, 3, '0')

proc dayMs(c: GameClock): int64 = int64(c.hoursPerDay) * 3_600_000'i64

proc newGameClock*(startYear: int32 = 0, startMonth: int32 = 1,
                   startDay: int32 = 1, startHour: int32 = 0,
                   dawnHour: int32 = 5, duskHour: int32 = 18,
                   minPerHour: int32 = 2, hoursPerDay: int32 = 24,
                   daysPerMonth: int32 = 28,
                   monthsPerYear: int32 = 12): GameClock =
  let startDayNo = (int64(startYear) * monthsPerYear + startMonth - 1) *
                  daysPerMonth + startDay - 1
  let start = startDayNo * int64(hoursPerDay) * 3_600_000'i64 +
              int64(startHour) * 3_600_000'i64
  GameClock(hoursPerDay: hoursPerDay, daysPerMonth: daysPerMonth,
            monthsPerYear: monthsPerYear, dawnHour: dawnHour,
            duskHour: duskHour, minPerHour: minPerHour,
            gameMs: start, baseGameMs: start)

proc tick*(c: GameClock, simMs: int64) =
  ## Maps sim time to game time. Absolute anchors keep the mapping exact
  ## for rates that do not divide evenly.
  c.simMs = simMs
  if c.minPerHour <= 0:
    c.gameMs = c.baseGameMs + (simMs - c.baseSimMs)
  else:
    c.gameMs = c.baseGameMs + (simMs - c.baseSimMs) * 3_600_000'i64 div
               (int64(c.minPerHour) * 60_000'i64)

proc parts*(c: GameClock): CalendarTime =
  let dayTotal = floorDiv(c.gameMs, dayMs(c))
  let tod = c.gameMs - dayTotal * dayMs(c)
  let monthTotal = floorDiv(dayTotal, c.daysPerMonth)
  let yearTotal = floorDiv(monthTotal, c.monthsPerYear)
  result.year = int32(yearTotal)
  result.month = int32(monthTotal - yearTotal * c.monthsPerYear) + 1
  result.day = int32(dayTotal - monthTotal * c.daysPerMonth) + 1
  result.hour = int32(tod div 3_600_000'i64)
  result.minute = int32((tod div 60_000'i64) mod 60)
  result.second = int32((tod div 1_000'i64) mod 60)
  result.millisecond = int32(tod mod 1_000'i64)

proc reanchor(c: GameClock) =
  c.baseGameMs = c.gameMs
  c.baseSimMs = c.simMs

proc setCalendar*(c: GameClock, year, month, day: int32) =
  ## Forward only (no change when the target is not ahead); out-of-range
  ## fields wrap and advance the next field.
  let monthNo = floorDiv(month - 1, c.monthsPerYear)
  let monthIdx = (month - 1) - monthNo * c.monthsPerYear
  let monthExtra = floorDiv(day - 1, c.daysPerMonth)
  let dayIdx = (day - 1) - monthExtra * c.daysPerMonth
  let months = int64(monthNo) * c.monthsPerYear + monthIdx + monthExtra
  let dayNo = (int64(year) + floorDiv(months, c.monthsPerYear)) *
              c.monthsPerYear * c.daysPerMonth +
              (months mod c.monthsPerYear) * c.daysPerMonth + dayIdx
  let target = dayNo * dayMs(c) + (c.gameMs mod dayMs(c))
  if target > c.gameMs:
    c.gameMs = target
    reanchor(c)

proc setTime*(c: GameClock, hour, minute, second, millisecond: int32) =
  ## Forward only: a time earlier than now lands on the next day; fields
  ## beyond their maximum spill into the next field.
  let total = int64(hour) * 3_600_000'i64 + int64(minute) * 60_000'i64 +
              int64(second) * 1_000'i64 + millisecond
  let extraDays = floorDiv(total, dayMs(c))
  var target = c.gameMs - (c.gameMs mod dayMs(c)) +
               extraDays * dayMs(c) + (total mod dayMs(c))
  if target < c.gameMs: target += dayMs(c)
  if target != c.gameMs:
    c.gameMs = target
    reanchor(c)

proc isDay*(c: GameClock): bool =
  let h = parts(c).hour
  h >= c.dawnHour and h < c.duskHour

proc isNight*(c: GameClock): bool = not c.isDay
proc isDawn*(c: GameClock): bool = parts(c).hour == c.dawnHour
proc isDusk*(c: GameClock): bool = parts(c).hour == c.duskHour

# ---- event loop ----

proc installWorldNatives*(w: World)

proc newWorld*(resolver: proc (name: string): Option[string],
               moduleTag = "module", moduleName = "Module",
               rules: Rules = nil): World =
  ## Module object only; loadModule adds areas. The sim clock is injected
  ## into the object model (heartbeat scheduling) and the VM. With `rules`,
  ## the character/class natives are installed too.
  let w = World(host: newScriptHost(resolver, moduleName, moduleTag,
                                    withPlaceholderArea = false),
                clock: newGameClock(), nextHbMs: high(int64),
                maxBurst: 10_000, burstAt: -1, haltedAt: -1, rules: rules)
  w.host.ctx.now = proc (): int64 = w.simMs
  w.host.vm.clock = proc (): int64 = w.simMs
  w.installWorldNatives()
  if rules != nil: installCharacterNatives(w.host.vm, w.host.ctx, rules)
  result = w

proc dispatch*(w: World, ev: EventArgs, run: proc ()) =
  ## Runs `run` with `ev` as the current event context (OBJECT_SELF etc.).
  let saved = w.host.ctx.events
  w.host.ctx.events = ev
  try:
    run()
  finally:
    w.host.ctx.events = saved

proc runAction*(w: World, ownerId: uint32, a: VmValue) =
  ## Executes a captured action as `ownerId`; the event kind carries over,
  ## event arguments do not.
  if a.kind != vkAction or not w.host.ctx.objects.hasKey(ownerId): return
  let kind = w.host.ctx.events.kind
  w.dispatch(EventArgs(kind: kind, selfId: ownerId),
             proc () = discard w.host.runAction(a.actVal))

proc runHook*(w: World, objId: uint32, script: string, kind: EventKind) =
  if script.len == 0 or not w.host.ctx.objects.hasKey(objId): return
  w.dispatch(EventArgs(kind: kind, selfId: objId),
             proc () = discard w.host.runNamed(script))

proc setHeartbeat*(w: World, objRaw: uint32, script: string) =
  ## Registers (or clears) an object's heartbeat script; its first run is
  ## one round from now.
  let ctx = w.host.ctx
  let id = resolveObj(ctx, objRaw)
  if not ctx.objects.hasKey(id): return
  ctx.objects[id].onHeartbeat = script
  let idx = w.hbIds.find(id)
  if script.len == 0:
    if idx >= 0: w.hbIds.delete(idx)
  elif idx < 0:
    ctx.objects[id].nextHeartbeatMs = w.simMs + RoundMs
    w.hbIds.add id
    w.hbIds.sort()
    w.nextHbMs = min(w.nextHbMs, w.simMs + RoundMs)

proc addDelayed*(w: World, delayMs: int64, ownerId: uint32, a: VmValue) =
  if a.kind != vkAction: return
  w.delayed.add TimedEvent(dueMs: w.simMs + max(0, delayMs), ownerId: ownerId,
                           action: a)

proc pass(w: World) =
  ## One event-loop pass at the current sim time: delayed commands, then
  ## every object's action stack, then heartbeats (newnw-defined order).
  let ctx = w.host.ctx
  if w.burstAt != w.simMs:
    w.burstAt = w.simMs
    w.burstLeft = w.maxBurst
  var dropped = false
  template spend(): bool =
    if w.burstLeft > 0:
      dec w.burstLeft
      true
    else:
      dropped = true
      false
  var due = newSeq[TimedEvent]()
  var keep = newSeq[TimedEvent]()
  for e in w.delayed:
    if e.dueMs <= w.simMs: due.add e else: keep.add e
  w.delayed = keep                  # scripts run below may schedule more
  for e in due:
    if spend(): w.runAction(e.ownerId, e.action)
  for id in ObjIdBase ..< ctx.nextId:
    if not ctx.objects.hasKey(id) or ctx.objects[id].queue.len == 0: continue
    let pending = ctx.objects[id].queue
    ctx.objects[id].queue = @[]
    for a in pending:
      if spend(): w.runAction(id, a)
  var nextHb = high(int64)
  var i = 0
  while i < w.hbIds.len:
    let id = w.hbIds[i]
    if not ctx.objects.hasKey(id) or ctx.objects[id].onHeartbeat.len == 0:
      w.hbIds.delete(i)
      continue
    let due = ctx.objects[id].nextHeartbeatMs
    if due <= w.simMs:
      ctx.objects[id].nextHeartbeatMs = due + RoundMs
      if spend(): w.runHook(id, ctx.objects[id].onHeartbeat, evHeartbeat)
    nextHb = min(nextHb, ctx.objects[id].nextHeartbeatMs)
    inc i
  w.nextHbMs = nextHb
  w.haltedAt = -1
  if dropped:
    w.haltedAt = w.simMs
    w.host.errors.add("event burst limit exceeded at sim ms " & $w.simMs)

proc advance*(w: World, deltaMs: int64) =
  ## Advances sim time, stopping at every event time; scripts scheduled for
  ## "now" run in a further pass at the same timestamp. A burst halt ends
  ## the advance at its target time with that timestamp's work dropped.
  if deltaMs < 0: return
  let target = w.simMs + deltaMs
  while true:
    var t = target
    for e in w.delayed:
      if e.dueMs < t: t = e.dueMs     # earliest scheduled event
    if w.nextHbMs < t: t = w.nextHbMs
    if t > w.simMs:
      w.simMs = t
      w.clock.tick(t)
    pass(w)
    if w.haltedAt == w.simMs: break
    var pending = false
    for e in w.delayed:
      if e.dueMs <= w.simMs: pending = true
    if t >= target and not pending: break
  if w.simMs < target:
    w.simMs = target
    w.clock.tick(target)
  w.round = w.simMs div RoundMs

# ---- natives ----

proc installWorldNatives*(w: World) =
  let vm = w.host.vm
  let ctx = w.host.ctx

  # Scheduler: DelayCommand(7) runs the action on OBJECT_SELF after fSeconds.
  vm.defineNative(7'u16, "DelayCommand", @[nkFloat, nkAction], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      w.addDelayed(int64(max(0.0'f32, args[0].floatVal) * 1000.0'f32),
                   ctx.events.selfId, args[1])
      vmInt(0))

  # Calendar/time: SetCalendar(11), SetTime(12), GetCalendarYear(13),
  # GetCalendarMonth(14), GetCalendarDay(15), GetTimeHour(16),
  # GetTimeMinute(17), GetTimeSecond(18), GetTimeMillisecond(19),
  # GetIsDay(405), GetIsNight(406), GetIsDawn(407), GetIsDusk(408).
  vm.defineNative(11'u16, "SetCalendar", @[nkInt, nkInt, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      w.clock.setCalendar(args[0].intVal, args[1].intVal, args[2].intVal)
      vmInt(0))
  vm.defineNative(12'u16, "SetTime", @[nkInt, nkInt, nkInt, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      w.clock.setTime(args[0].intVal, args[1].intVal, args[2].intVal,
                      args[3].intVal)
      vmInt(0))
  vm.defineNative(13'u16, "GetCalendarYear", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.year))
  vm.defineNative(14'u16, "GetCalendarMonth", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.month))
  vm.defineNative(15'u16, "GetCalendarDay", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.day))
  vm.defineNative(16'u16, "GetTimeHour", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.hour))
  vm.defineNative(17'u16, "GetTimeMinute", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.minute))
  vm.defineNative(18'u16, "GetTimeSecond", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.second))
  vm.defineNative(19'u16, "GetTimeMillisecond", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.clock.parts.millisecond))
  vm.defineNative(405'u16, "GetIsDay", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if w.clock.isDay: 1 else: 0))
  vm.defineNative(406'u16, "GetIsNight", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if w.clock.isNight: 1 else: 0))
  vm.defineNative(407'u16, "GetIsDawn", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if w.clock.isDawn: 1 else: 0))
  vm.defineNative(408'u16, "GetIsDusk", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if w.clock.isDusk: 1 else: 0))

# ---- module load ----

proc resourceResolver*(rm: ResMan): ResourceResolver =
  result = proc (resref, ext: string): Option[string] =
    let rrOpt = tryNewResolvedResRef(resref.toLowerAscii & "." & ext)
    if rrOpt.isNone: return none(string)
    let res = rm[rrOpt.get()]
    if res.isNone: return none(string)
    some(res.get().readAll())

proc locText(s: GffCExoLocString): string =
  ## Stored English text; TLK strrefs need a talk table and resolve empty.
  if s.isNil or s.entries.isNil: "" else: s.entries.getOrDefault(0, "")

proc setLocal(ctx: EngineCtx, id: uint32, name: string, v: VmValue) =
  if name.len == 0: return
  if not ctx.locals.hasKey(id):
    ctx.locals[id] = initTable[string, VmValue]()
  ctx.locals[id][name] = v

proc loadModule*(w: World, getResource: ResourceResolver): bool =
  ## Loads module.ifo (name, tag, OnHeartbeat, clock settings, int/string
  ## variables) and its areas into the world's module object. A module name
  ## that is only a TLK strref keeps the object's existing name. False when
  ## module.ifo is unreadable.
  let data = getResource("module", "ifo")
  if data.isNone: return false
  let ifo = readGffRoot(newStringStream(data.get()), lazyLoad = false)
  let ctx = w.host.ctx
  let modId = ctx.moduleId
  var m = ctx.objects[modId]
  let title = locText(ifo.getOrDefault("Mod_Name", newCExoLocString()))
  if title.len > 0: m.name = title
  m.tag = ifo.getOrDefault("Mod_Tag", "")
  m.onHeartbeat = $ifo.getOrDefault("Mod_OnHeartbeat", GffResRef(""))
  ctx.objects[modId] = m
  let old = w.clock
  w.clock = newGameClock(
    int32(ifo.getOrDefault("Mod_StartYear", GffDword(0))),
    int32(ifo.getOrDefault("Mod_StartMonth", GffByte(1))),
    int32(ifo.getOrDefault("Mod_StartDay", GffByte(1))),
    int32(ifo.getOrDefault("Mod_StartHour", GffByte(0))),
    int32(ifo.getOrDefault("Mod_DawnHour", GffByte(old.dawnHour))),
    int32(ifo.getOrDefault("Mod_DuskHour", GffByte(old.duskHour))),
    int32(ifo.getOrDefault("Mod_MinPerHour", GffByte(old.minPerHour))),
    old.hoursPerDay, old.daysPerMonth, old.monthsPerYear)
  w.clock.tick(w.simMs)
  for s in ifo.getOrDefault("Mod_Area_list", newGffList()):
    let resref = $s.getOrDefault("Area_Name", GffResRef(""))
    if resref.len == 0: continue
    var tag = resref
    var name = resref
    let are = getResource(resref, "are")
    if are.isSome:
      let g = readGffRoot(newStringStream(are.get()), lazyLoad = false)
      tag = g.getOrDefault("Tag", "")
      if tag.len == 0: tag = resref
      name = locText(g.getOrDefault("Name", newCExoLocString()))
      if name.len == 0: name = resref
    discard ctx.addObject(okArea, tag, name, resref)
  for v in ifo.getOrDefault("VarTable", newGffList()):
    let name = v.getOrDefault("Name", "")
    case v.getOrDefault("Type", GffDword(0))
    of 1: setLocal(ctx, modId, name, vmInt(v.getOrDefault("Value", GffInt(0))))
    of 3: setLocal(ctx, modId, name, vmString(v.getOrDefault("Value", "")))
    else: discard
  w.setHeartbeat(modId, m.onHeartbeat)
  result = true
