## World/time foundation (M2.1): game clock (calendar + time of day), rounds
## and heartbeats, the deterministic event loop (delayed commands, action
## stacks), the natives that need the clock or scheduler, and module load.
## Sim time is ms since module start and never goes backwards; the calendar
## is derived from it at the module's minutes-per-hour rate.

import std/[algorithm, math, options, streams, strutils, tables]

import neverwinter/[resman, resref, gff]
import newnw/[nwvm, natives, host, rules, combat, effects, items, campaign]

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
    rng*: Rng                    # deterministic combat dice stream
    resources*: ResourceResolver # generic resref/ext lookup (e.g. .uti)
    campaignDb*: CampaignStore   # campaign variables (lazy in-memory default)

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
proc installCombatNatives*(w: World)
proc installBridgeNatives*(w: World)
proc combatTurn(w: World, id: uint32)

proc campaign*(w: World): CampaignStore =
  ## Campaign variable store; lazily opens an in-memory DB when none was
  ## configured at construction.
  if w.campaignDb.isNil: w.campaignDb = openCampaignDb("")
  w.campaignDb

proc newWorld*(resolver: proc (name: string): Option[string],
               moduleTag = "module", moduleName = "Module",
               rules: Rules = nil, campaignPath = ""): World =
  ## Module object only; loadModule adds areas. The sim clock is injected
  ## into the object model (heartbeat scheduling) and the VM. With `rules`,
  ## the character/class natives are installed too. `campaignPath` selects a
  ## SQLite campaign DB file; empty uses an in-memory store opened on demand.
  let w = World(host: newScriptHost(resolver, moduleName, moduleTag,
                                    withPlaceholderArea = false),
                clock: newGameClock(), nextHbMs: high(int64),
                maxBurst: 10_000, burstAt: -1, haltedAt: -1, rules: rules,
                rng: Rng(state: DefaultCombatSeed))
  if campaignPath.len > 0:
    w.campaignDb = openCampaignDb(campaignPath)
  w.host.ctx.now = proc (): int64 = w.simMs
  w.host.vm.clock = proc (): int64 = w.simMs
  w.installWorldNatives()
  if rules != nil: installCharacterNatives(w.host.vm, w.host.ctx, rules)
  w.installCombatNatives()
  installEffectNatives(w.host.vm, w.host.ctx)
  installItemNatives(w.host.vm, w.host.ctx, rules,
    proc (resref, ext: string): Option[string] =
      if w.resources.isNil: return none(string)
      w.resources(resref, ext))
  w.installBridgeNatives()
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
  var dueCombat: seq[uint32] = @[]
  for id, st in ctx.combat:
    if st.inCombat and st.nextAttackMs <= w.simMs and ctx.objects.hasKey(id):
      dueCombat.add id
  if dueCombat.len > 1:
    dueCombat.sort(proc (a, b: uint32): int =
      let ia = ctx.combat[a].initiative
      let ib = ctx.combat[b].initiative
      if ia != ib: cmp(ib, ia) else: cmp(a, b))
  for id in dueCombat:
    if not ctx.combat.hasKey(id) or not ctx.combat[id].inCombat: continue
    if spend(): w.combatTurn(id)
  processEffectEvents(ctx, w.simMs)
  processItemPropEvents(ctx, w.simMs)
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
    for id, st in w.host.ctx.combat:
      if st.inCombat and st.nextAttackMs < t: t = st.nextAttackMs
    let nextEffect = effectNextEventMs(w.host.ctx)
    if nextEffect < t: t = nextEffect
    let nextProp = itemPropNextEventMs(w.host.ctx)
    if nextProp < t: t = nextProp
    if w.nextHbMs < t: t = w.nextHbMs
    if t > w.simMs:
      w.simMs = t
      w.clock.tick(t)
    pass(w)
    if w.haltedAt == w.simMs: break
    var pending = false
    for e in w.delayed:
      if e.dueMs <= w.simMs: pending = true
    for id, st in w.host.ctx.combat:
      if st.inCombat and st.nextAttackMs <= w.simMs: pending = true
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

# ---- combat (M2.3) ----

proc runHookFrom*(w: World, objId: uint32, script: string, kind: EventKind,
                  otherId: uint32) =
  ## Runs an object script with `otherId` as the event's other object (e.g.
  ## attacker/damager/killer for combat events).
  let ctx = w.host.ctx
  if script.len == 0 or not ctx.objects.hasKey(objId): return
  w.dispatch(EventArgs(kind: kind, selfId: objId, otherId: otherId),
             proc () = discard w.host.runNamed(script))

proc runUserEvent*(w: World, objId: uint32, number: int32) =
  ## Runs an object's OnUserDefined script with the user-defined event
  ## number (SignalEvent / EventUserDefined).
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(objId): return
  let script = ctx.objects[objId].onUserDefined
  if script.len == 0: return
  w.dispatch(EventArgs(kind: evUserDefined, selfId: objId,
                       userDefined: number),
             proc () = discard w.host.runNamed(script))

proc installBridgeNatives*(w: World) =
  ## Script bridge natives (M2.6): user-defined events, opaque event-script
  ## slots, running-event query and the campaign DB surface.
  let vm = w.host.vm
  let ctx = w.host.ctx
  installCampaignNatives(vm, ctx, proc (): CampaignStore = w.campaign)

  # User-defined events: EventUserDefined(132), GetUserDefinedEventNumber
  # (247), SignalEvent(131), GetCurrentlyRunningEvent(938).
  vm.defineNative(132'u16, "EventUserDefined", @[nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(args[0].intVal))
  vm.defineNative(247'u16, "GetUserDefinedEventNumber", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(ctx.events.userDefined))
  vm.defineNative(131'u16, "SignalEvent", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if ctx.objects.hasKey(id): w.runUserEvent(id, args[1].intVal)
      vmInt(0))
  vm.defineNative(938'u16, "GetCurrentlyRunningEvent", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if id == ctx.events.selfId: vmInt(int32(ord(ctx.events.kind)))
      else: vmInt(0))

  # Event-script slots: GetEventScript(885), SetEventScript(886). Slot ids
  # are opaque NWScript enum values stored per object; slot 0 on the module
  # mirrors its heartbeat and slot 1 its OnUserDefined script.
  vm.defineNative(885'u16, "GetEventScript", @[nkObject, nkInt], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.objects.hasKey(id): return vmString("")
      let o = ctx.objects[id]
      if o.eventScripts.hasKey(args[1].intVal):
        return vmString(o.eventScripts[args[1].intVal])
      if o.kind == okModule and args[1].intVal == 0: return vmString(o.onHeartbeat)
      if o.kind == okModule and args[1].intVal == 1:
        return vmString(o.onUserDefined)
      vmString(""))
  vm.defineNative(886'u16, "SetEventScript",
    @[nkObject, nkInt, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.objects.hasKey(id): return vmInt(0)
      var o = ctx.objects[id]
      let script = args[2].strVal.toLowerAscii
      if script.len == 0:
        o.eventScripts.del args[1].intVal
      else:
        o.eventScripts[args[1].intVal] = script
      ctx.objects[id] = o
      if o.kind == okModule and args[1].intVal == 0:
        w.setHeartbeat(id, script)
      elif o.kind == okModule and args[1].intVal == 1:
        ctx.objects[id].onUserDefined = script
      vmInt(0))

proc endCombat*(w: World, id: uint32) =
  let ctx = w.host.ctx
  if not ctx.combat.hasKey(id): return
  var st = ctx.combat[id]
  st.inCombat = false
  st.attackTarget = 0
  st.attemptedTarget = 0
  ctx.combat[id] = st

proc startCombat*(w: World, attackerId, targetId: uint32) =
  ## Puts `attackerId` into combat against `targetId`; initiative is rolled
  ## on the first entry and its attacks land on round boundaries.
  let ctx = w.host.ctx
  if attackerId == targetId: return
  if not ctx.isCreature(attackerId) or not ctx.isCreature(targetId): return
  if creatureDead(ctx, attackerId) or creatureDead(ctx, targetId): return
  var st = ctx.stateOf(attackerId)
  let was = st.inCombat
  let changed = not was or st.attackTarget != targetId
  st.inCombat = true
  st.attackTarget = targetId
  st.attemptedTarget = targetId
  let boundary = (w.simMs div RoundMs + 1) * RoundMs
  if not was:
    st.initiative = w.rng.initiativeRoll(ctx, attackerId)
    st.nextAttackMs = boundary
  elif changed or st.nextAttackMs <= w.simMs:
    st.nextAttackMs = boundary
  ctx.combat[attackerId] = st

proc performAttack(w: World, attackerId, targetId: uint32) =
  let ctx = w.host.ctx
  let weapon = ctx.effectiveWeapon(attackerId)
  var dmgBonus = ctx.stateOf(attackerId).damageBonus +
                 ctx.stateOf(attackerId).effectDamage
  if ctx.chars.hasKey(attackerId):
    let ch = ctx.chars[attackerId]
    let abil = if weapon.ranged: int32(abDex.ord) else: int32(abStr.ord)
    dmgBonus += abilityModifier(ch.abilityScore(abil))
  let ab = ctx.attackBonus(w.rules, attackerId)
  let ac = ctx.armorClass(w.rules, targetId)
  let roll = resolveAttack(w.rng, ab, ac, weapon, dmgBonus)
  block:
    var atk = ctx.stateOf(attackerId)
    atk.attemptedTarget = targetId
    ctx.combat[attackerId] = atk
  if not ctx.objects.hasKey(targetId): return
  w.runHookFrom(targetId, ctx.objects[targetId].onAttacked, evAttacked,
                attackerId)
  var killed = false
  if roll.hit:
    block:
      var tst = ctx.stateOf(targetId)
      tst.lastAttacker = attackerId
      tst.lastDamager = attackerId
      ctx.combat[targetId] = tst
    let res = ctx.applyDamage(targetId, roll.damage, roll.damageType,
                              weapon.enhancement)
    killed = res.killed
    if res.applied > 0 and ctx.objects.hasKey(targetId):
      w.runHookFrom(targetId, ctx.objects[targetId].onDamaged, evDamaged,
                    attackerId)
    if killed and ctx.objects.hasKey(targetId):
      w.runHookFrom(targetId, ctx.objects[targetId].onDeath, evCreatureDeath,
                    attackerId)
      w.endCombat(targetId)
      var others: seq[uint32] = @[]
      for id, st in ctx.combat:
        if st.attackTarget == targetId: others.add id
      for id in others: w.endCombat(id)
  if not killed and ctx.isCreature(targetId) and not creatureDead(ctx, targetId):
    if not ctx.stateOf(targetId).inCombat:
      w.startCombat(targetId, attackerId)

proc combatTurn(w: World, id: uint32) =
  ## One combatant's round: an attack sequence based on BAB, then the next
  ## turn a round later. Dead or missing targets end combat.
  let ctx = w.host.ctx
  if not ctx.combat.hasKey(id): return
  var st = ctx.combat[id]
  if not st.inCombat: return
  let target = st.attackTarget
  if target == 0 or not ctx.isCreature(target) or creatureDead(ctx, target):
    w.endCombat(id)
    return
  if creatureDead(ctx, id):
    w.endCombat(id)
    return
  let bab = baseBab(ctx, w.rules, id)
  for i in 0 ..< attackCount(bab):
    if creatureDead(ctx, id) or creatureDead(ctx, target): break
    w.performAttack(id, target)
  if not ctx.combat.hasKey(id): return
  st = ctx.combat[id]
  if st.inCombat:
    if creatureDead(ctx, id) or st.attackTarget == 0 or
       not ctx.isCreature(st.attackTarget) or
       creatureDead(ctx, st.attackTarget):
      w.endCombat(id)
    else:
      st.nextAttackMs = w.simMs + RoundMs
      ctx.combat[id] = st

proc installCombatNatives*(w: World) =
  ## Combat natives (M2.3): dice/RNG, attacks, saves, AC, immunity, death
  ## and damage bookkeeping. IDs/arg counts from nwscript.nss (8193.37-17).
  let vm = w.host.vm
  let ctx = w.host.ctx

  vm.defineNative(0'u16, "Random", @[nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(w.rng.randomInt(args[0].intVal)))

  proc addDie(id: uint16, name: string, sides: int32) =
    vm.defineNative(id, name, @[nkInt], nrInt,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmInt(w.rng.rollDice(args[0].intVal, sides)))
  addDie(95'u16, "d2", 2)
  addDie(96'u16, "d3", 3)
  addDie(97'u16, "d4", 4)
  addDie(98'u16, "d6", 6)
  addDie(99'u16, "d8", 8)
  addDie(100'u16, "d10", 10)
  addDie(101'u16, "d12", 12)
  addDie(102'u16, "d20", 20)
  addDie(103'u16, "d100", 100)

  vm.defineNative(37'u16, "ActionAttack", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      let target = resolveObj(ctx, args[0].objVal)
      w.startCombat(selfId, target)
      vmInt(0))

  proc addSave(id: uint16, name: string, kind: SavingThrowKind) =
    vm.defineNative(id, name, @[nkObject, nkInt, nkInt, nkObject], nrInt,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        let target = resolveObj(ctx, args[0].objVal)
        vmInt(savingThrowNative(w.rng, ctx, w.rules, target, kind,
                                args[1].intVal, args[2].intVal)))
  addSave(108'u16, "FortitudeSave", stFort)
  addSave(109'u16, "ReflexSave", stReflex)
  addSave(110'u16, "WillSave", stWill)

  vm.defineNative(116'u16, "GetAC", @[nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.objects.hasKey(id): return vmInt(-1)
      let kind = ctx.objects[id].kind
      if kind == okCreature: return vmInt(armorClass(ctx, w.rules, id))
      if kind in [okItem, okDoor, okPlaceable]: return vmInt(0)
      vmInt(-1))

  vm.defineNative(274'u16, "GetIsImmune", @[nkObject, nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id): return vmInt(0)
      let t = int(args[1].intVal)
      if t <= 0 or t >= 64: return vmInt(0)
      let st = ctx.stateOf(id)
      vmInt(if ((st.immunityMask or st.effectImmunityMask or
                 st.equipImmunityMask) and (1'u64 shl t)) != 0: 1 else: 0))

  vm.defineNative(316'u16, "GetAttackTarget", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id): return vmObject(ObjInvalidRaw2)
      let st = ctx.stateOf(id)
      if not st.inCombat or not ctx.isCreature(st.attackTarget):
        return vmObject(ObjInvalidRaw2)
      vmObject(st.attackTarget))

  vm.defineNative(320'u16, "GetIsInCombat", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id): return vmInt(0)
      let st = ctx.stateOf(id)
      vmInt(if st.inCombat and not creatureDead(ctx, id): 1 else: 0))

  vm.defineNative(361'u16, "GetAttemptedAttackTarget", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, ObjSelfRaw)
      if not ctx.isCreature(id): return vmObject(ObjInvalidRaw2)
      let st = ctx.stateOf(id)
      if not ctx.isCreature(st.attemptedTarget):
        return vmObject(ObjInvalidRaw2)
      vmObject(st.attemptedTarget))

  vm.defineNative(344'u16, "GetDamageDealtByType", @[nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, ObjSelfRaw)
      let st = ctx.stateOf(id)
      vmInt(st.damageTaken.getOrDefault(args[0].intVal, 0)))

  vm.defineNative(345'u16, "GetTotalDamageDealt", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, ObjSelfRaw)
      vmInt(ctx.stateOf(id).totalDamageTaken))

  vm.defineNative(346'u16, "GetLastDamager", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id): return vmObject(ObjInvalidRaw2)
      let last = ctx.stateOf(id).lastDamager
      if ctx.isCreature(last): vmObject(last) else: vmObject(ObjInvalidRaw2))

  vm.defineNative(437'u16, "GetLastKiller", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let other = ctx.events.otherId
      if ctx.isCreature(other): vmObject(other) else: vmObject(ObjInvalidRaw2))

  vm.defineNative(422'u16, "GetIsWeaponEffective",
    @[nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      let versus = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(selfId): return vmInt(0)
      if not ctx.isCreature(versus): return vmInt(1)
      let weapon = ctx.effectiveWeapon(selfId)
      let tst = ctx.stateOf(versus)
      if (tst.damageReduction > 0 and
          weapon.enhancement < tst.damageReductionPower) or
         (tst.equipDamageReduction > 0 and
          weapon.enhancement < tst.equipDamageReductionPower):
        return vmInt(0)
      if max(tst.damageImmunity.getOrDefault(weapon.damageType, 0),
             tst.equipDamageImmunity.getOrDefault(weapon.damageType, 0)) >= 100:
        return vmInt(0)
      vmInt(1))

  vm.defineNative(511'u16, "GetWeaponRanged", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id): return vmInt(0)
      vmInt(if ctx.effectiveWeapon(id).ranged: 1 else: 0))

  vm.defineNative(494'u16, "GetChallengeRating", @[nkObject], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id) or not ctx.chars.hasKey(id):
        return vmFloat(0.0'f32)
      vmFloat(float32(ctx.chars[id].totalLevel)))

  vm.defineNative(522'u16, "GetCurrentAction", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if ctx.isCreature(id) and ctx.stateOf(id).inCombat and
         not creatureDead(ctx, id):
        return vmInt(ActionAttackObject)
      vmInt(ActionInvalid))

  vm.defineNative(689'u16, "GetIsSkillSuccessful",
    @[nkObject, nkInt, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.isCreature(id): return vmInt(0)
      let total = skillTotal(ctx, w.rules, id, args[1].intVal)
      vmInt(if skillCheck(w.rng, total, args[2].intVal): 1 else: 0))

  vm.defineNative(755'u16, "SetBaseAttackBonus", @[nkInt, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[1].objVal)
      if ctx.isCreature(id):
        var st = ctx.stateOf(id)
        st.babOverride = max(0'i32, args[0].intVal)
        ctx.combat[id] = st
      vmInt(0))

  vm.defineNative(323'u16, "SetIsDestroyable",
    @[nkInt, nkInt, nkInt, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[3].objVal)
      if ctx.objects.hasKey(id):
        var st = ctx.stateOf(id)
        st.destroyable = args[0].intVal != 0
        st.raiseable = args[1].intVal != 0
        st.selectableWhenDead = args[2].intVal != 0
        ctx.combat[id] = st
      vmInt(0))
