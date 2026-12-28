## World/time foundation (M2.1): game clock (calendar + time of day), rounds
## and heartbeats, the deterministic event loop (delayed commands, action
## stacks), the natives that need the clock or scheduler, and module load.
## Sim time is ms since module start and never goes backwards; the calendar
## is derived from it at the module's minutes-per-hour rate.

import std/[algorithm, math, options, sequtils, streams, strutils, tables]

import neverwinter/[resman, resref, gff]
import newnw/[nwvm, natives, host, rules, combat, effects, items, campaign,
              space]

const
  WalkSpeed* = 1.5'f32     # meters per second (ActionMove* bRun = FALSE)
  RunSpeed* = 4.0'f32      # meters per second (ActionMove* bRun = TRUE)
  MoveTickMs* = 100'i64    # movement simulation step

type
  ResourceResolver* = proc (resref, ext: string): Option[string]

  SpaceCmdKind* = enum
    scMoveToLocation, scMoveToObject, scMoveAwayFromObject,
    scMoveAwayFromLocation, scOpenDoor, scCloseDoor, scJumpToLocation,
    scJumpToObject, scInteractObject, scRandomWalk

  SpaceCmd* = object
    kind*: SpaceCmdKind
    loc*: Location
    obj*: uint32
    run*: bool
    range*: float32
    doorAction*: int32

  MoveState* = object
    areaId*: uint32
    path*: seq[Vec3]
    idx*: int
    speed*: float32
    nextStepMs*: int64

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
    spaces*: Table[uint32, AreaSpace]  # area id -> walkmesh (M2.7)
    cmdQueues*: Table[uint32, seq[SpaceCmd]]  # queued Action* commands
    moves*: Table[uint32, MoveState]    # active movement per object
    triggersInside*: Table[uint32, seq[uint32]]  # object -> triggers entered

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
proc installSpaceNatives*(w: World)
proc combatTurn(w: World, id: uint32)
proc processCommands(w: World): bool
proc processMoves(w: World): bool
proc nextMoveDue(w: World): int64
proc pendingCommands(w: World): bool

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
                rng: Rng(state: DefaultCombatSeed),
                spaces: initTable[uint32, AreaSpace](),
                cmdQueues: initTable[uint32, seq[SpaceCmd]](),
                moves: initTable[uint32, MoveState](),
                triggersInside: initTable[uint32, seq[uint32]]())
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
  w.installSpaceNatives()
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

proc spendFromBurst(w: World): bool =
  if w.burstAt != w.simMs:
    w.burstAt = w.simMs
    w.burstLeft = w.maxBurst
  if w.burstLeft > 0:
    dec w.burstLeft
    true
  else:
    false

proc pass(w: World) =
  ## One event-loop pass at the current sim time: delayed commands, action
  ## stacks, queued space commands, movement ticks, combat turns, effect and
  ## item-property events, then heartbeats (newnw-defined order).
  let ctx = w.host.ctx
  if w.burstAt != w.simMs:
    w.burstAt = w.simMs
    w.burstLeft = w.maxBurst
  var dropped = false
  template spend(): bool =
    if spendFromBurst(w):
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
  if processCommands(w): dropped = true
  if processMoves(w): dropped = true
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
    if pendingCommands(w): t = min(t, w.simMs)
    let nextMove = nextMoveDue(w)
    if nextMove < t: t = nextMove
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
    var pending = pendingCommands(w) or nextMoveDue(w) <= w.simMs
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
    var areObj: WorldObject
    if are.isSome:
      try:
        let g = readGffRoot(newStringStream(are.get()), lazyLoad = false)
        tag = g.getOrDefault("Tag", "")
        if tag.len == 0: tag = resref
        name = locText(g.getOrDefault("Name", newCExoLocString()))
        if name.len == 0: name = resref
        areObj = WorldObject(onEnter: $g.getOrDefault("OnEnter", GffResRef("")),
          onExit: $g.getOrDefault("OnExit", GffResRef("")),
          onHeartbeat: $g.getOrDefault("OnHeartbeat", GffResRef("")),
          onUserDefined: $g.getOrDefault("OnUserDefined", GffResRef("")))
      except CatchableError:
        discard
    let areaId = ctx.addObject(okArea, tag, name, resref)
    if areObj.onEnter.len > 0: ctx.objects[areaId].onEnter = areObj.onEnter
    if areObj.onExit.len > 0: ctx.objects[areaId].onExit = areObj.onExit
    if areObj.onHeartbeat.len > 0:
      w.setHeartbeat(areaId, areObj.onHeartbeat)
    if areObj.onUserDefined.len > 0:
      ctx.objects[areaId].onUserDefined = areObj.onUserDefined
    if are.isSome:
      let sp = buildAreaSpace(areaId, are.get(), getResource)
      w.spaces[areaId] = sp
      let git = getResource(resref, "git")
      if git.isSome:
        loadAreaObjects(ctx, areaId, git.get(), getResource)
  # Module entry location (Mod_Entry_Area / X / Y / Z / Dir_X / Dir_Y).
  let entryArea = $ifo.getOrDefault("Mod_Entry_Area", GffResRef(""))
  var startArea = 0'u32
  if entryArea.len > 0:
    for id in ctx.areas:
      if id != 0 and ctx.objects.hasKey(id) and
         ctx.objects[id].resref.toLowerAscii == entryArea.toLowerAscii:
        startArea = id
        break
  if startArea == 0 and ctx.areas.len > 0: startArea = ctx.areas[0]
  let dirX = float32(ifo.getOrDefault("Mod_Entry_Dir_X", GffFloat(0.0)))
  let dirY = float32(ifo.getOrDefault("Mod_Entry_Dir_Y", GffFloat(0.0)))
  let startFacing = if abs(dirX) < 1e-6'f32 and abs(dirY) < 1e-6'f32:
                      0.0'f32
                    else: arctan2(dirY, dirX)
  ctx.startLocation = Location(areaId: startArea,
    x: float32(ifo.getOrDefault("Mod_Entry_X", GffFloat(0.0))),
    y: float32(ifo.getOrDefault("Mod_Entry_Y", GffFloat(0.0))),
    z: float32(ifo.getOrDefault("Mod_Entry_Z", GffFloat(0.0))),
    facing: startFacing)
  resolveTransitions(ctx)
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

# ---- space: movement, triggers, doors, placeables, transitions (M2.7) ----

proc liveId(ctx: EngineCtx, raw: uint32): uint32 =
  let id = resolveObj(ctx, raw)
  if ctx.objects.hasKey(id): id else: 0'u32

proc locOf(ctx: EngineCtx, raw: uint32): Location =
  if raw != 0 and ctx.locations.hasKey(raw): ctx.locations[raw]
  else: Location()

proc objLocOf(ctx: EngineCtx, id: uint32): Location =
  if id != 0 and ctx.objects.hasKey(id):
    let o = ctx.objects[id]
    result = Location(areaId: o.areaId, x: o.posX, y: o.posY, z: o.posZ,
                      facing: o.facing)

proc runSpaceHook(w: World, objId: uint32, script: string, kind: EventKind,
                  otherId: uint32): bool =
  ## Runs a space-event script under the burst budget. Returns true when the
  ## budget blocked the run.
  if script.len == 0: return false
  if not spendFromBurst(w): return true
  w.runHookFrom(objId, script, kind, otherId)
  false

proc updateTriggers*(w: World, objId: uint32): bool
proc performTransition*(w: World, actorId, targetId: uint32): bool
proc jumpActorTo*(w: World, objId: uint32, dest: Location): bool

proc triggerContains(t: WorldObject, wx, wy: float32): bool =
  t.triggerPoly.len >= 3 and
    pointInPolygon(t.triggerPoly, wx - t.posX, wy - t.posY)

proc exitAllTriggers(w: World, objId: uint32): bool =
  let ctx = w.host.ctx
  result = false
  let olds = w.triggersInside.getOrDefault(objId, @[])
  w.triggersInside[objId] = @[]
  for tid in olds:
    if not ctx.objects.hasKey(tid): continue
    let t = ctx.objects[tid]
    if t.kind == okTrigger and t.onExit.len > 0:
      if runSpaceHook(w, tid, t.onExit, evTriggerExit, objId): result = true

proc updateTriggers*(w: World, objId: uint32): bool =
  ## Recomputes which triggers contain `objId` and fires OnExit/OnEnter and
  ## automatic linked-trigger transitions. Returns true if the burst budget
  ## blocked a hook.
  let ctx = w.host.ctx
  result = false
  if not ctx.objects.hasKey(objId): return
  let o = ctx.objects[objId]
  if o.kind != okCreature: return
  let areaId = o.areaId
  var nowInside: seq[uint32] = @[]
  if areaId != 0 and ctx.residents.hasKey(areaId):
    for tid in ctx.residents[areaId]:
      if not ctx.objects.hasKey(tid): continue
      let t = ctx.objects[tid]
      if t.kind == okTrigger and triggerContains(t, o.posX, o.posY):
        nowInside.add tid
  let olds = w.triggersInside.getOrDefault(objId, @[])
  w.triggersInside[objId] = nowInside
  for tid in olds:
    if tid in nowInside: continue
    if not ctx.objects.hasKey(tid): continue
    let t = ctx.objects[tid]
    if t.onExit.len > 0 and runSpaceHook(w, tid, t.onExit, evTriggerExit, objId):
      result = true
  for tid in nowInside:
    if tid in olds: continue
    if not ctx.objects.hasKey(tid): continue
    let t = ctx.objects[tid]
    if t.onEnter.len > 0 and runSpaceHook(w, tid, t.onEnter, evTriggerEnter, objId):
      result = true
    if not ctx.objects.hasKey(tid) or not ctx.objects.hasKey(objId): break
    let t2 = ctx.objects[tid]
    if t2.transitionTarget != 0 and ctx.objects.hasKey(t2.transitionTarget) and
       ctx.objects[objId].kind == okCreature:
      discard performTransition(w, objId, t2.transitionTarget)
      if not ctx.objects.hasKey(objId) or ctx.objects[objId].areaId != areaId:
        break

proc jumpActorTo*(w: World, objId: uint32, dest: Location): bool =
  ## Moves an object to a location, possibly across areas: fires trigger
  ## exits in the old area, the old area's OnExit, the new area's OnEnter,
  ## then re-evaluates triggers. Cancels active movement.
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(objId): return false
  if ctx.objects[objId].kind in [okModule, okArea, okItem]: return false
  if dest.areaId == 0 or not ctx.objects.hasKey(dest.areaId) or
     ctx.objects[dest.areaId].kind != okArea: return false
  var x = dest.x
  var y = dest.y
  var z = dest.z
  let sp = w.spaces.getOrDefault(dest.areaId)
  if sp != nil and sp.faces.len > 0 and locateFace(sp, x, y) < 0:
    let p = nearestWalkablePoint(sp, x, y)
    x = p[0]
    y = p[1]
    z = p[2]
  let oldArea = ctx.objects[objId].areaId
  w.moves.del objId
  if oldArea == dest.areaId:
    var no = ctx.objects[objId]
    no.posX = x
    no.posY = y
    no.posZ = z
    no.facing = dest.facing
    ctx.objects[objId] = no
    discard updateTriggers(w, objId)
    return true
  if oldArea != 0:
    discard exitAllTriggers(w, objId)
    if ctx.objects.hasKey(oldArea):
      let oa = ctx.objects[oldArea]
      if oa.kind == okArea and oa.onExit.len > 0:
        discard runSpaceHook(w, oldArea, oa.onExit, evAreaExit, objId)
  discard moveToArea(ctx, objId, dest.areaId)
  if not ctx.objects.hasKey(objId): return false
  var no = ctx.objects[objId]
  no.posX = x
  no.posY = y
  no.posZ = z
  no.facing = dest.facing
  ctx.objects[objId] = no
  let na = ctx.objects[dest.areaId]
  if na.onEnter.len > 0:
    discard runSpaceHook(w, dest.areaId, na.onEnter, evAreaEnter, objId)
  discard updateTriggers(w, objId)
  true

proc performTransition*(w: World, actorId, targetId: uint32): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(actorId) or not ctx.objects.hasKey(targetId): return false
  if ctx.objects[actorId].kind != okCreature: return false
  let t = ctx.objects[targetId]
  var dest = Location(areaId: t.areaId, x: t.posX, y: t.posY, z: t.posZ,
                      facing: t.facing)
  if t.kind == okDoor:
    dest.facing = t.facing + PI
    dest.x = t.posX + cos(dest.facing) * 1.0'f32
    dest.y = t.posY + sin(dest.facing) * 1.0'f32
  jumpActorTo(w, actorId, dest)

# ---- movement ----

proc dist2D(a, b: Location): float32 =
  let dx = a.x - b.x
  let dy = a.y - b.y
  sqrt(dx * dx + dy * dy)

proc startMoveTo(w: World, actorId: uint32, dest: Location, run: bool): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(actorId): return false
  let actor = ctx.objects[actorId]
  if actor.kind != okCreature: return false
  if dest.areaId != actor.areaId: return false
  let start: Vec3 = [actor.posX, actor.posY, actor.posZ]
  let goal: Vec3 = [dest.x, dest.y, dest.z]
  if abs(start[0] - goal[0]) < 0.001'f32 and
     abs(start[1] - goal[1]) < 0.001'f32 and
     abs(start[2] - goal[2]) < 0.001'f32:
    return false
  var path: seq[Vec3]
  let sp = w.spaces.getOrDefault(actor.areaId)
  if sp != nil and sp.faces.len > 0:
    path = findPath(sp, start, goal)
    if path.len < 2: return false
  else:
    path = @[start, goal]
  w.moves[actorId] = MoveState(areaId: actor.areaId, path: path, idx: 1,
    speed: (if run: RunSpeed else: WalkSpeed),
    nextStepMs: w.simMs + MoveTickMs)
  true

proc stepMove(w: World, objId: uint32): bool =
  let ctx = w.host.ctx
  if not w.moves.hasKey(objId) or not ctx.objects.hasKey(objId):
    w.moves.del objId
    return false
  var mv = w.moves[objId]
  let o = ctx.objects[objId]
  if o.areaId != mv.areaId or o.kind != okCreature:
    w.moves.del objId
    return false
  var budget = float32(MoveTickMs) / 1000.0'f32 * mv.speed
  var pos: Vec3 = [o.posX, o.posY, o.posZ]
  var facing = o.facing
  while budget > 0 and mv.idx < mv.path.len:
    let tgt = mv.path[mv.idx]
    let dx = tgt[0] - pos[0]
    let dy = tgt[1] - pos[1]
    let dz = tgt[2] - pos[2]
    let d = sqrt(dx * dx + dy * dy)
    if d < 0.0001'f32:
      pos = tgt
      inc mv.idx
      continue
    facing = arctan2(dy, dx)
    if d <= budget:
      pos = tgt
      budget -= d
      inc mv.idx
    else:
      let k = budget / d
      pos[0] += dx * k
      pos[1] += dy * k
      pos[2] += dz * k
      budget = 0.0'f32
  var no = ctx.objects[objId]
  no.posX = pos[0]
  no.posY = pos[1]
  no.posZ = pos[2]
  no.facing = facing
  ctx.objects[objId] = no
  if mv.idx >= mv.path.len:
    w.moves.del objId
  else:
    mv.nextStepMs = w.simMs + MoveTickMs
    w.moves[objId] = mv
  updateTriggers(w, objId)

proc nextMoveDue(w: World): int64 =
  result = high(int64)
  for _, mv in w.moves:
    if mv.nextStepMs < result: result = mv.nextStepMs

proc pendingCommands(w: World): bool =
  for id, q in w.cmdQueues:
    if q.len > 0 and not w.moves.hasKey(id):
      if w.host.ctx.objects.hasKey(id): return true
  false

proc processMoves(w: World): bool =
  result = false
  if w.moves.len == 0: return
  var ids = toSeq(w.moves.keys)
  ids.sort()
  for id in ids:
    if w.moves.hasKey(id) and w.moves[id].nextStepMs <= w.simMs:
      if stepMove(w, id): result = true

proc moveGoalFromObject(w: World, actorId, targetId: uint32,
                        range: float32, away: bool):
                        tuple[ok: bool, loc: Location] =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(actorId) or not ctx.objects.hasKey(targetId):
    return (false, Location())
  let a = ctx.objects[actorId]
  let t = ctx.objects[targetId]
  if a.areaId != t.areaId or targetId == actorId:
    return (false, Location())
  let dx = a.posX - t.posX
  let dy = a.posY - t.posY
  let d = sqrt(dx * dx + dy * dy)
  let r = max(0.0'f32, range)
  if not away and d <= r: return (false, Location())
  if away and d >= r: return (false, Location())
  var ux = 1.0'f32
  var uy = 0.0'f32
  if d > 1e-4'f32:
    ux = dx / d
    uy = dy / d
  let gx = t.posX + ux * r
  let gy = t.posY + uy * r
  (true, Location(areaId: a.areaId, x: gx, y: gy, z: t.posZ,
                  facing: arctan2(-uy, -ux)))

proc moveGoalFromLocation(w: World, actorId: uint32, src: Location,
                          range: float32, away: bool):
                          tuple[ok: bool, loc: Location] =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(actorId): return (false, Location())
  let a = ctx.objects[actorId]
  if a.areaId != src.areaId: return (false, Location())
  let dx = a.posX - src.x
  let dy = a.posY - src.y
  let d = sqrt(dx * dx + dy * dy)
  let r = max(0.0'f32, range)
  if not away and d <= r: return (false, Location())
  if away and d >= r: return (false, Location())
  var ux = 1.0'f32
  var uy = 0.0'f32
  if d > 1e-4'f32:
    ux = dx / d
    uy = dy / d
  (true, Location(areaId: a.areaId, x: src.x + ux * r, y: src.y + uy * r,
                  z: src.z, facing: arctan2(-uy, -ux)))

# ---- doors, placeables, transitions ----

proc hasKeyItem(ctx: EngineCtx, actorId: uint32, keyTag: string): bool =
  if keyTag.len == 0: return false
  let want = keyTag.toLowerAscii
  for itemId in ctx.inventory.getOrDefault(actorId, @[]):
    if ctx.objects.hasKey(itemId):
      let io = ctx.objects[itemId]
      if io.tag.toLowerAscii == want or io.resref.toLowerAscii == want:
        return true
    if ctx.items.hasKey(itemId) and ctx.items[itemId].resref.toLowerAscii == want:
      return true
  false

proc openDoor(w: World, actorId, doorId: uint32): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(doorId) or ctx.objects[doorId].kind != okDoor:
    return false
  let actor = if actorId != 0 and ctx.objects.hasKey(actorId) and
                 ctx.objects[actorId].kind == okCreature: actorId else: 0'u32
  var d = ctx.objects[doorId]
  if d.doorOpen:
    if actor != 0 and d.transitionTarget != 0:
      discard performTransition(w, actor, d.transitionTarget)
    return true
  if d.locked:
    if d.keyTag.len > 0 and actor != 0 and hasKeyItem(ctx, actor, d.keyTag):
      d.locked = false
      ctx.objects[doorId] = d
    else:
      if d.onFailToOpen.len > 0:
        discard runSpaceHook(w, doorId, d.onFailToOpen, evDoorOpen, actor)
      return false
  d.doorOpen = true
  ctx.objects[doorId] = d
  if d.onOpen.len > 0:
    discard runSpaceHook(w, doorId, d.onOpen, evDoorOpen, actor)
  if actor != 0 and d.transitionTarget != 0 and
     ctx.objects.hasKey(d.transitionTarget):
    discard performTransition(w, actor, d.transitionTarget)
  true

proc closeDoor(w: World, actorId, doorId: uint32): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(doorId) or ctx.objects[doorId].kind != okDoor:
    return false
  var d = ctx.objects[doorId]
  if not d.doorOpen: return true
  d.doorOpen = false
  ctx.objects[doorId] = d
  if d.onClosed.len > 0:
    discard runSpaceHook(w, doorId, d.onClosed, evDoorClosed, actorId)
  true

proc unlockDoor(w: World, actorId, doorId: uint32): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(doorId) or ctx.objects[doorId].kind != okDoor:
    return false
  var d = ctx.objects[doorId]
  if not d.locked: return true
  if d.keyRequired:
    if d.keyTag.len == 0 or actorId == 0 or
       not hasKeyItem(ctx, actorId, d.keyTag):
      return false
  d.locked = false
  ctx.objects[doorId] = d
  true

proc doorActionPossible(w: World, actorId, doorId: uint32, action: int32): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(doorId) or ctx.objects[doorId].kind != okDoor:
    return false
  let d = ctx.objects[doorId]
  case action
  of 0:
    if d.doorOpen: return false
    if not d.locked: return true
    d.keyTag.len > 0 and actorId != 0 and hasKeyItem(ctx, actorId, d.keyTag)
  of 1:
    if not d.locked: return false
    if not d.keyRequired: return true
    d.keyTag.len > 0 and actorId != 0 and hasKeyItem(ctx, actorId, d.keyTag)
  else: false

proc invokePlaceableUsed(w: World, placeId, actorId: uint32): bool =
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(placeId) or ctx.objects[placeId].kind != okPlaceable:
    return false
  let p = ctx.objects[placeId]
  if p.locked or not p.useable: return false
  if p.onUsed.len > 0:
    discard runSpaceHook(w, placeId, p.onUsed, evUsed, actorId)
  true

proc execSpaceCmd(w: World, actorId: uint32, cmd: SpaceCmd): bool =
  ## Returns true when a movement started (later queued commands wait).
  case cmd.kind
  of scMoveToLocation:
    startMoveTo(w, actorId, cmd.loc, cmd.run)
  of scMoveToObject:
    let g = moveGoalFromObject(w, actorId, cmd.obj, cmd.range, away = false)
    if g.ok: startMoveTo(w, actorId, g.loc, cmd.run) else: false
  of scMoveAwayFromObject:
    let g = moveGoalFromObject(w, actorId, cmd.obj, cmd.range, away = true)
    if g.ok: startMoveTo(w, actorId, g.loc, cmd.run) else: false
  of scMoveAwayFromLocation:
    let g = moveGoalFromLocation(w, actorId, cmd.loc, cmd.range, away = true)
    if g.ok: startMoveTo(w, actorId, g.loc, cmd.run) else: false
  of scOpenDoor:
    discard openDoor(w, actorId, cmd.obj)
    false
  of scCloseDoor:
    discard closeDoor(w, actorId, cmd.obj)
    false
  of scJumpToLocation:
    discard jumpActorTo(w, actorId, cmd.loc)
    false
  of scJumpToObject:
    let tid = liveId(w.host.ctx, cmd.obj)
    if tid != 0:
      discard jumpActorTo(w, actorId, objLocOf(w.host.ctx, tid))
    false
  of scInteractObject:
    discard invokePlaceableUsed(w, cmd.obj, actorId)
    false
  of scRandomWalk:
    false

proc processCommands(w: World): bool =
  result = false
  if w.cmdQueues.len == 0: return
  let ctx = w.host.ctx
  var ids = toSeq(w.cmdQueues.keys)
  ids.sort()
  for id in ids:
    if not ctx.objects.hasKey(id):
      w.cmdQueues.del id
      continue
    if w.moves.hasKey(id): continue
    var guard = 0
    while w.cmdQueues.hasKey(id) and w.cmdQueues[id].len > 0:
      inc guard
      if guard > 1024:
        w.host.errors.add("space command queue limit exceeded for object " & $id)
        w.cmdQueues[id] = @[]
        break
      let cmd = w.cmdQueues[id][0]
      w.cmdQueues[id].delete(0)
      if execSpaceCmd(w, id, cmd): break
    if w.cmdQueues.hasKey(id) and w.cmdQueues[id].len == 0:
      w.cmdQueues.del id

proc queueCommand(w: World, actorId: uint32, cmd: SpaceCmd) =
  let ctx = w.host.ctx
  if actorId == 0 or not ctx.objects.hasKey(actorId): return
  let k = ctx.objects[actorId].kind
  if not ctx.objects[actorId].commandable or
     k in [okModule, okArea, okItem]: return
  w.cmdQueues.mgetOrPut(actorId, @[]).add cmd

proc areaArg(w: World, raw: uint32): uint32 =
  let ctx = w.host.ctx
  let id = liveId(ctx, raw)
  if id != 0:
    if ctx.objects[id].kind == okArea: return id
    return ctx.objects[id].areaId
  let self = liveId(ctx, ObjSelfRaw)
  if self != 0:
    if ctx.objects[self].kind == okArea: return self
    if ctx.objects[self].kind == okModule:
      let locArea = ctx.areaId
      return locArea
    return ctx.objects[self].areaId
  ctx.areaId

proc nearestObject(w: World, filter: int32, origin: Location,
                   exclude: uint32, nth: int32): uint32 =
  let ctx = w.host.ctx
  if nth < 1 or origin.areaId == 0 or not ctx.objects.hasKey(origin.areaId):
    return ObjInvalidRaw2
  var cands: seq[tuple[d2: float32, id: uint32]] = @[]
  let list = ctx.residents.getOrDefault(origin.areaId, @[])
  for id in list:
    if id == exclude or not ctx.objects.hasKey(id): continue
    let o = ctx.objects[id]
    if (objectTypeBits(o.kind) and filter) == 0: continue
    let dx = o.posX - origin.x
    let dy = o.posY - origin.y
    let dz = o.posZ - origin.z
    cands.add (dx * dx + dy * dy + dz * dz, id)
  cands.sort(proc (a, b: tuple[d2: float32, id: uint32]): int =
    if a.d2 != b.d2: cmp(a.d2, b.d2) else: cmp(a.id, b.id))
  let idx = int(nth) - 1
  if idx >= 0 and idx < cands.len: cands[idx].id else: ObjInvalidRaw2

proc installSpaceNatives*(w: World) =
  ## Space natives (M2.7): movement actions, facing, jumps, doors,
  ## placeables, triggers/waypoint queries, transitions and area queries.
  let vm = w.host.vm
  let ctx = w.host.ctx

  # Facing: SetFacing(10), SetFacingPoint(143).
  vm.defineNative(10'u16, "SetFacing", @[nkFloat, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[1].objVal)
      if id != 0:
        var o = ctx.objects[id]
        o.facing = args[0].floatVal
        ctx.objects[id] = o
      vmInt(0))
  vm.defineNative(143'u16, "SetFacingPoint", @[nkVector, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[1].objVal)
      if id != 0:
        var o = ctx.objects[id]
        let v = args[0].vecVal
        let dx = v[0] - o.posX
        let dy = v[1] - o.posY
        if abs(dx) > 1e-6'f32 or abs(dy) > 1e-6'f32:
          o.facing = arctan2(dy, dx)
        ctx.objects[id] = o
      vmInt(0))

  # Queries: GetWaypointByTag(197), GetTransitionTarget(198),
  # SetTransitionTarget(863), GetStartingLocation(411).
  vm.defineNative(197'u16, "GetWaypointByTag", @[nkString], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let tag = args[0].strVal
      var wpId = ObjInvalidRaw2
      var found = false
      if ctx.tags.hasKey(tag):
        for id in ctx.tags[tag]:
          if ctx.objects.hasKey(id) and ctx.objects[id].kind == okWaypoint:
            wpId = id
            found = true
            break
      if not found:
        for id, o in ctx.objects:
          if o.kind == okWaypoint and o.tag.toLowerAscii == tag.toLowerAscii:
            wpId = id
            break
      vmObject(wpId))
  vm.defineNative(198'u16, "GetTransitionTarget", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0:
        let o = ctx.objects[id]
        if o.transitionTarget != 0 and ctx.objects.hasKey(o.transitionTarget):
          return vmObject(o.transitionTarget)
      vmObject(ObjInvalidRaw2))
  vm.defineNative(863'u16, "SetTransitionTarget",
    @[nkObject, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0:
        var o = ctx.objects[id]
        let tid = liveId(ctx, args[1].objVal)
        if tid != 0:
          o.transitionTarget = tid
          o.transitionTo = ctx.objects[tid].tag
        else:
          o.transitionTarget = 0'u32
          o.transitionTo = ""
        ctx.objects[id] = o
      vmInt(0))
  vm.defineNative(411'u16, "GetStartingLocation", @[], nrLocation,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      if ctx.startLocation.areaId == 0 or
         not ctx.objects.hasKey(ctx.startLocation.areaId):
        return vmLocation(0)
      vmLocation(newLocationHandle(ctx, ctx.startLocation)))

  # Actions queued on OBJECT_SELF: ActionMoveToLocation(21),
  # ActionMoveToObject(22), ActionMoveAwayFromObject(23),
  # ActionMoveAwayFromLocation(360), ActionForceMoveToLocation(382),
  # ActionForceMoveToObject(383), ActionJumpToLocation(214),
  # ActionJumpToObject(196), ActionOpenDoor(43), ActionCloseDoor(44),
  # ActionInteractObject(329), ActionRandomWalk(20).
  proc selfId(): uint32 = liveId(ctx, ObjSelfRaw)
  vm.defineNative(20'u16, "ActionRandomWalk", @[], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scRandomWalk))
      vmInt(0))
  vm.defineNative(21'u16, "ActionMoveToLocation", @[nkLocation, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scMoveToLocation,
        loc: locOf(ctx, args[0].locVal), run: args[1].intVal != 0))
      vmInt(0))
  vm.defineNative(22'u16, "ActionMoveToObject",
    @[nkObject, nkInt, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scMoveToObject,
        obj: resolveObj(ctx, args[0].objVal), run: args[1].intVal != 0,
        range: args[2].floatVal))
      vmInt(0))
  vm.defineNative(23'u16, "ActionMoveAwayFromObject",
    @[nkObject, nkInt, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scMoveAwayFromObject,
        obj: resolveObj(ctx, args[0].objVal), run: args[1].intVal != 0,
        range: args[2].floatVal))
      vmInt(0))
  vm.defineNative(360'u16, "ActionMoveAwayFromLocation",
    @[nkLocation, nkInt, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scMoveAwayFromLocation,
        loc: locOf(ctx, args[0].locVal), run: args[1].intVal != 0,
        range: args[2].floatVal))
      vmInt(0))
  vm.defineNative(382'u16, "ActionForceMoveToLocation",
    @[nkLocation, nkInt, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scMoveToLocation,
        loc: locOf(ctx, args[0].locVal), run: args[1].intVal != 0))
      vmInt(0))
  vm.defineNative(383'u16, "ActionForceMoveToObject",
    @[nkObject, nkInt, nkFloat, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scMoveToObject,
        obj: resolveObj(ctx, args[0].objVal), run: args[1].intVal != 0,
        range: args[2].floatVal))
      vmInt(0))
  vm.defineNative(214'u16, "ActionJumpToLocation", @[nkLocation], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scJumpToLocation,
        loc: locOf(ctx, args[0].locVal)))
      vmInt(0))
  vm.defineNative(196'u16, "ActionJumpToObject", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scJumpToObject,
        obj: resolveObj(ctx, args[0].objVal)))
      vmInt(0))
  vm.defineNative(313'u16, "JumpToLocation", @[nkLocation], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = selfId()
      if id != 0: discard jumpActorTo(w, id, locOf(ctx, args[0].locVal))
      vmInt(0))
  vm.defineNative(385'u16, "JumpToObject", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = selfId()
      let tid = liveId(ctx, args[0].objVal)
      if id != 0 and tid != 0:
        discard jumpActorTo(w, id, objLocOf(ctx, tid))
      vmInt(0))
  vm.defineNative(43'u16, "ActionOpenDoor", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scOpenDoor,
        obj: resolveObj(ctx, args[0].objVal), run: args[1].intVal != 0))
      vmInt(0))
  vm.defineNative(44'u16, "ActionCloseDoor", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scCloseDoor,
        obj: resolveObj(ctx, args[0].objVal), run: args[1].intVal != 0))
      vmInt(0))
  vm.defineNative(329'u16, "ActionInteractObject", @[nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      queueCommand(w, selfId(), SpaceCmd(kind: scInteractObject,
        obj: resolveObj(ctx, args[0].objVal)))
      vmInt(0))

  # Doors and locks: DoDoorAction(338), GetIsDoorActionPossible(337),
  # GetLocked(325), SetLocked(324), GetBlockingDoor(336).
  vm.defineNative(338'u16, "DoDoorAction", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let doorId = liveId(ctx, args[0].objVal)
      let actor = selfId()
      case args[1].intVal
      of 0: discard openDoor(w, actor, doorId)
      of 1: discard unlockDoor(w, actor, doorId)
      else: discard
      vmInt(0))
  vm.defineNative(337'u16, "GetIsDoorActionPossible",
    @[nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let doorId = liveId(ctx, args[0].objVal)
      vmInt(if doorActionPossible(w, selfId(), doorId, args[1].intVal): 1 else: 0))
  vm.defineNative(325'u16, "GetLocked", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0 and ctx.objects[id].kind in [okDoor, okPlaceable] and
         ctx.objects[id].locked: vmInt(1) else: vmInt(0))
  vm.defineNative(324'u16, "SetLocked", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0 and ctx.objects[id].kind in [okDoor, okPlaceable]:
        var o = ctx.objects[id]
        o.locked = args[1].intVal != 0
        ctx.objects[id] = o
      vmInt(0))
  vm.defineNative(336'u16, "GetBlockingDoor", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ObjInvalidRaw2))

  # Placeables: GetUseableFlag(587), SetUseableFlag(835),
  # GetIsPlaceableObjectActionPossible(546), DoPlaceableObjectAction(547),
  # GetClickingObject(326), GetLastUsedBy(330),
  # GetPlaceableLastClickedBy(826).
  vm.defineNative(587'u16, "GetUseableFlag", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      vmInt(if id != 0 and ctx.objects[id].useable: 1 else: 0))
  vm.defineNative(835'u16, "SetUseableFlag", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0:
        var o = ctx.objects[id]
        o.useable = args[1].intVal != 0
        ctx.objects[id] = o
      vmInt(0))
  vm.defineNative(546'u16, "GetIsPlaceableObjectActionPossible",
    @[nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0 and ctx.objects[id].kind == okPlaceable and
         args[1].intVal == 0 and ctx.objects[id].useable and
         not ctx.objects[id].locked:
        vmInt(1)
      else: vmInt(0))
  vm.defineNative(547'u16, "DoPlaceableObjectAction",
    @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = liveId(ctx, args[0].objVal)
      if id != 0 and args[1].intVal == 0:
        discard invokePlaceableUsed(w, id, selfId())
      vmInt(0))
  vm.defineNative(326'u16, "GetClickingObject", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))
  vm.defineNative(330'u16, "GetLastUsedBy", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))
  vm.defineNative(826'u16, "GetPlaceableLastClickedBy", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))

  # Area queries: GetIsAreaInterior(716), GetIsAreaNatural(725),
  # GetIsAreaAboveGround(726), GetAreaSize(829), GetNearestObject(227),
  # GetNearestObjectToLocation(228), GetNearestObjectByTag(229).
  vm.defineNative(716'u16, "GetIsAreaInterior", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = areaArg(w, args[0].objVal)
      let sp = if areaId != 0: w.spaces.getOrDefault(areaId) else: nil
      vmInt(if sp != nil and sp.interior: 1 else: 0))
  vm.defineNative(725'u16, "GetIsAreaNatural", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = areaArg(w, args[0].objVal)
      let sp = if areaId != 0: w.spaces.getOrDefault(areaId) else: nil
      vmInt(if sp != nil and sp.natural: 1 else: 0))
  vm.defineNative(726'u16, "GetIsAreaAboveGround", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = areaArg(w, args[0].objVal)
      let sp = if areaId != 0: w.spaces.getOrDefault(areaId) else: nil
      vmInt(if sp != nil and sp.aboveGround: 1 else: 0))
  vm.defineNative(829'u16, "GetAreaSize", @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = areaArg(w, args[1].objVal)
      let sp = if areaId != 0: w.spaces.getOrDefault(areaId) else: nil
      if sp == nil: return vmInt(0)
      if args[0].intVal == 0: vmInt(sp.height) else: vmInt(sp.width))
  vm.defineNative(227'u16, "GetNearestObject", @[nkInt, nkObject, nkInt],
    nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let target = liveId(ctx, args[1].objVal)
      if target == 0: return vmObject(ObjInvalidRaw2)
      vmObject(nearestObject(w, args[0].intVal, objLocOf(ctx, target),
                             target, args[2].intVal)))
  vm.defineNative(228'u16, "GetNearestObjectToLocation",
    @[nkInt, nkLocation, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let loc = locOf(ctx, args[1].locVal)
      vmObject(nearestObject(w, args[0].intVal, loc, 0'u32, args[2].intVal)))
  vm.defineNative(229'u16, "GetNearestObjectByTag",
    @[nkString, nkObject, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let tag = args[0].strVal
      let target = liveId(ctx, args[1].objVal)
      var foundId = ObjInvalidRaw2
      if target != 0 and ctx.objects.hasKey(target) and ctx.tags.hasKey(tag):
        var cands: seq[tuple[d2: float32, id: uint32]] = @[]
        let origin = objLocOf(ctx, target)
        for id in ctx.tags[tag]:
          if id == target or not ctx.objects.hasKey(id): continue
          let o = ctx.objects[id]
          if o.areaId != origin.areaId: continue
          let dx = o.posX - origin.x
          let dy = o.posY - origin.y
          let dz = o.posZ - origin.z
          cands.add (dx * dx + dy * dy + dz * dz, id)
        cands.sort(proc (a, b: tuple[d2: float32, id: uint32]): int =
          if a.d2 != b.d2: cmp(a.d2, b.d2) else: cmp(a.id, b.id))
        let idx = int(args[2].intVal) - 1
        if idx >= 0 and idx < cands.len: foundId = cands[idx].id
      vmObject(foundId))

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
