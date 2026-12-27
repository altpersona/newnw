## Native surface v1 (M1.3): minimal engine context, logging natives,
## object queries, locals, event argument natives, and event dispatch.
## Builtin IDs/arg counts are from nwscript.nss (base 8193.37-17) and the
## mined corpus (reports/builtin-frequency.csv).

import std/[tables, strutils, options, sequtils]

import newnw/[ncs, nwvm]

const
  ObjIdBase* = 0x1000'u32
  ObjSelfRaw* = 0'u32
  ObjInvalidRaw* = 1'u32
  ObjInvalidRaw2* = 0x7F000000'u32
  ObjInvalidRaw3* = 0xFFFFFFFF'u32

type
  ObjKind* = enum
    okInvalid, okModule, okArea, okCreature, okPlaceable, okDoor, okTrigger,
    okWaypoint, okItem

  WorldObject* = object
    id*: uint32
    kind*: ObjKind
    tag*: string
    name*: string
    resref*: string
    areaId*: uint32
    isPC*: bool

  EventKind* = enum
    evNone, evModuleLoad, evAreaEnter, evAreaExit, evCreatureSpawn,
    evCreatureDeath, evHeartbeat, evUserDefined

  EventArgs* = object
    kind*: EventKind
    selfId*: uint32
    otherId*: uint32
    spellTargetId*: uint32
    speakerId*: uint32

  EngineCtx* = ref object
    objects*: Table[uint32, WorldObject]
    nextId*: uint32
    moduleId*: uint32
    areaId*: uint32
    events*: EventArgs
    logs*: seq[string]
    locals*: Table[uint32, Table[string, VmValue]]
    pcs*: seq[uint32]

proc newEngineCtx*(): EngineCtx =
  result = EngineCtx(nextId: ObjIdBase,
                     objects: initTable[uint32, WorldObject](),
                     locals: initTable[uint32, Table[string, VmValue]](),
                     logs: @[], pcs: @[])

proc addObject*(ctx: EngineCtx, kind: ObjKind, tag = "", name = "",
                resref = "", areaId: uint32 = 0,
                isPC = false): uint32 =
  let id = ctx.nextId
  inc ctx.nextId
  ctx.objects[id] = WorldObject(id: id, kind: kind, tag: tag, name: name,
                                resref: resref, areaId: areaId, isPC: isPC)
  if kind == okModule: ctx.moduleId = id
  if kind == okArea: ctx.areaId = id
  if kind == okCreature and isPC: ctx.pcs.add id
  if ctx.events.selfId == 0: ctx.events.selfId = id
  result = id

proc resolveObj(ctx: EngineCtx, raw: uint32): uint32 =
  if raw == ObjSelfRaw: return ctx.events.selfId
  if raw in [ObjInvalidRaw, ObjInvalidRaw2, ObjInvalidRaw3]: return 0
  raw

proc getObj*(ctx: EngineCtx, raw: uint32): WorldObject =
  let id = resolveObj(ctx, raw)
  if ctx.objects.hasKey(id): ctx.objects[id]
  else: WorldObject(kind: okInvalid)

proc validId(ctx: EngineCtx, raw: uint32): uint32 =
  let id = resolveObj(ctx, raw)
  if ctx.objects.hasKey(id): id else: 0

proc objectTypeBits(kind: ObjKind): int32 =
  case kind
  of okCreature: 1
  of okItem: 2
  of okTrigger: 4
  of okDoor: 8
  of okWaypoint: 32
  of okPlaceable: 64
  else: 0

proc installV1Natives*(vm: Vm, ctx: EngineCtx) =
  ## Logging: PrintString (1), PrintFloat (2), PrintInteger (4), PrintObject (5)
  vm.defineNative(1'u16, "PrintString", @[nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      ctx.logs.add args[0].strVal
      vmInt(0))
  vm.defineNative(2'u16, "PrintFloat", @[nkFloat, nkInt, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let width = int(args[1].intVal)
      let decimals = max(0, int(args[2].intVal))
      let s = formatFloat(args[0].floatVal, ffDecimal, decimals)
      ctx.logs.add align(s, max(width, s.len))
      vmInt(0))
  vm.defineNative(4'u16, "PrintInteger", @[nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      ctx.logs.add $args[0].intVal
      vmInt(0))
  vm.defineNative(5'u16, "PrintObject", @[nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let o = ctx.getObj(args[0].objVal)
      ctx.logs.add(if o.kind == okInvalid: "OBJECT_INVALID" else: o.name)
      vmInt(0))

  # Object queries: GetArea(24), GetIsObjectValid(42), GetObjectType(106),
  # GetTag(168), GetIsPC(217), GetModule(242), GetName(253), GetResRef(582),
  # GetFirstPC(548), GetNextPC(549).
  vm.defineNative(24'u16, "GetArea", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let o = ctx.getObj(args[0].objVal)
      if o.kind == okInvalid: return vmObject(0)
      if o.kind == okArea: return vmObject(o.id)
      vmObject(o.areaId))
  vm.defineNative(42'u16, "GetIsObjectValid", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if ctx.validId(args[0].objVal) != 0: 1 else: 0))
  vm.defineNative(106'u16, "GetObjectType", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(objectTypeBits(ctx.getObj(args[0].objVal).kind)))
  vm.defineNative(168'u16, "GetTag", @[nkObject], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(ctx.getObj(args[0].objVal).tag))
  vm.defineNative(217'u16, "GetIsPC", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let o = ctx.getObj(args[0].objVal)
      vmInt(if o.kind != okInvalid and o.isPC: 1 else: 0))
  vm.defineNative(242'u16, "GetModule", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.moduleId))
  vm.defineNative(253'u16, "GetName", @[nkObject, nkInt], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(ctx.getObj(args[0].objVal).name))
  vm.defineNative(582'u16, "GetResRef", @[nkObject], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(ctx.getObj(args[0].objVal).resref))
  vm.defineNative(548'u16, "GetFirstPC", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(if ctx.pcs.len > 0: ctx.pcs[0] else: 0))
  vm.defineNative(549'u16, "GetNextPC", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let cur = resolveObj(ctx, args[0].objVal)
      let idx = ctx.pcs.find(cur)
      if idx >= 0 and idx + 1 < ctx.pcs.len: vmObject(ctx.pcs[idx + 1])
      else: vmObject(0))

  # Event arguments: GetEnteringObject(25), GetExitingObject(26),
  # GetLastAttacker(36), GetSpellTargetObject(47), GetPCSpeaker(238),
  # GetLastClosedBy(260), GetLastOpenedBy(376).
  vm.defineNative(25'u16, "GetEnteringObject", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))
  vm.defineNative(26'u16, "GetExitingObject", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))
  vm.defineNative(36'u16, "GetLastAttacker", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))
  vm.defineNative(47'u16, "GetSpellTargetObject", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.spellTargetId))
  vm.defineNative(238'u16, "GetPCSpeaker", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.speakerId))
  vm.defineNative(260'u16, "GetLastClosedBy", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))
  vm.defineNative(376'u16, "GetLastOpenedBy", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(ctx.events.otherId))

  # Object-local variables: GetLocalInt(51), GetLocalFloat(52),
  # GetLocalString(53), GetLocalObject(54), SetLocalInt(55),
  # SetLocalFloat(56), SetLocalString(57), SetLocalObject(58).
  vm.defineNative(51'u16, "GetLocalInt", @[nkObject, nkString], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id != 0 and ctx.locals.hasKey(id) and
         ctx.locals[id].hasKey(args[1].strVal) and
         ctx.locals[id][args[1].strVal].kind == vkInt:
        return ctx.locals[id][args[1].strVal]
      vmInt(0))
  vm.defineNative(52'u16, "GetLocalFloat", @[nkObject, nkString], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id != 0 and ctx.locals.hasKey(id) and
         ctx.locals[id].hasKey(args[1].strVal) and
         ctx.locals[id][args[1].strVal].kind == vkFloat:
        return ctx.locals[id][args[1].strVal]
      vmFloat(0))
  vm.defineNative(53'u16, "GetLocalString", @[nkObject, nkString], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id != 0 and ctx.locals.hasKey(id) and
         ctx.locals[id].hasKey(args[1].strVal) and
         ctx.locals[id][args[1].strVal].kind == vkString:
        return ctx.locals[id][args[1].strVal]
      vmString(""))
  vm.defineNative(54'u16, "GetLocalObject", @[nkObject, nkString], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id != 0 and ctx.locals.hasKey(id) and
         ctx.locals[id].hasKey(args[1].strVal) and
         ctx.locals[id][args[1].strVal].kind == vkObject:
        return ctx.locals[id][args[1].strVal]
      vmObject(0))
  proc setLocal(args: seq[VmValue], v: VmValue) =
    let id = validId(ctx, args[0].objVal)
    if id == 0: return
    if not ctx.locals.hasKey(id):
      ctx.locals[id] = initTable[string, VmValue]()
    ctx.locals[id][args[1].strVal] = v
  vm.defineNative(55'u16, "SetLocalInt", @[nkObject, nkString, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      setLocal(args, vmInt(args[2].intVal)); vmInt(0))
  vm.defineNative(56'u16, "SetLocalFloat",
    @[nkObject, nkString, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      setLocal(args, vmFloat(args[2].floatVal)); vmInt(0))
  vm.defineNative(57'u16, "SetLocalString",
    @[nkObject, nkString, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      setLocal(args, vmString(args[2].strVal)); vmInt(0))
  vm.defineNative(58'u16, "SetLocalObject",
    @[nkObject, nkString, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      setLocal(args, vmObject(args[2].objVal)); vmInt(0))

  # Conversions: IntToString(92), StringToInt(232).
  vm.defineNative(92'u16, "IntToString", @[nkInt], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString($args[0].intVal))
  vm.defineNative(232'u16, "StringToInt", @[nkString], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      var n = 0'i32
      try:
        n = int32(parseInt(args[0].strVal.strip))
      except ValueError:
        n = 0
      vmInt(n))

proc runEvent*(ctx: EngineCtx, vm: Vm, program: NcsProgram,
               ev: EventArgs, state: ScriptState = ScriptState()): VmValue =
  ## Dispatches an event script: sets the event context, then runs the
  ## program entry with the script state's globals/locals.
  ctx.events = ev
  if ctx.events.selfId == 0:
    ctx.events.selfId = ctx.moduleId
  let s = newScript(vm, program)
  execute(vm, s, state, state.entryOffset)
