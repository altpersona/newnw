## Native surface v1 (M1.3): minimal engine context, logging natives,
## object queries, locals, event argument natives, and event dispatch.
## Builtin IDs/arg counts are from nwscript.nss (base 8193.37-17) and the
## mined corpus (reports/builtin-frequency.csv).

import std/[math, tables, strutils]

import newnw/[ncs, nwvm]

const
  ObjIdBase* = 0x1000'u32
  ObjSelfRaw* = 0'u32
  ObjInvalidRaw* = 1'u32
  ObjInvalidRaw2* = 0x7F000000'u32
  ObjInvalidRaw3* = 0xFFFFFFFF'u32

const RoundMs* = 6_000'i64   # one combat round = 6 s = heartbeat interval

const
  NumInventorySlots* = 18
  InvSlotHead* = 0
  InvSlotChest* = 1
  InvSlotBoots* = 2
  InvSlotArms* = 3
  InvSlotRightHand* = 4
  InvSlotLeftHand* = 5
  InvSlotCloak* = 6
  InvSlotLeftRing* = 7
  InvSlotRightRing* = 8
  InvSlotNeck* = 9
  InvSlotBelt* = 10
  InvSlotArrows* = 11
  InvSlotBullets* = 12
  InvSlotBolts* = 13
  InvSlotCWeaponL* = 14
  InvSlotCWeaponR* = 15
  InvSlotCWeaponB* = 16
  InvSlotCArmour* = 17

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
    commandable*: bool       # action stack accepts AssignCommand
    onHeartbeat*: string     # script resref run once per round
    onAttacked*: string      # creature script slots (combat events)
    onDamaged*: string
    onDeath*: string
    onUserDefined*: string   # OnUserDefined script (SignalEvent)
    onOpen*, onClosed*, onUsed*: string
    onFailToOpen*: string
    onEnter*, onExit*: string
    onConversation*: string
    onSpawn*: string
    onClick*: string
    eventScripts*: Table[int32, string]  # SetEventScript slots (opaque ids)
    posX*, posY*, posZ*: float32  # area-relative position
    facing*: float32
    doorOpen*: bool          # door state (M2.7)
    locked*: bool            # door/placeable lock state
    keyRequired*: bool
    keyTag*: string
    useable*: bool           # placeable Useable flag
    transitionFlags*: int32  # LinkedToFlags: 0 none, 1 door, 2 waypoint
    transitionTo*: string    # LinkedTo tag (unresolved)
    transitionTarget*: uint32  # resolved transition destination object
    triggerType*: int32
    triggerPoly*: seq[array[2, float32]]  # trigger polygon, offsets from pos
    placeableType*: int32
    appearance*: int32
    plot*: bool              # SetPlotFlag/GetPlotFlag (M2.8)
    masterId*: uint32        # associate master (M2.8)
    associateType*: int32    # Assoc* kind (0 = none, M2.8)
    actionModes*: int32      # ACTION_MODE_* bitmask (Set/GetActionMode)
    queue*: seq[VmValue]     # assigned actions, front first
    nextHeartbeatMs*: int64  # sim time of the next heartbeat

  Location* = object
    ## Script-visible location (M2.6): area handle, position, facing radians.
    areaId*: uint32
    x*, y*, z*: float32
    facing*: float32

  Ability* = enum
    abStr, abDex, abCon, abInt, abWis, abCha

  ClassLevel* = object
    classId*: int32          # row in classes.2da
    level*: int32

  Character* = object
    ## Character sheet attached to a creature object (M2.2). Class levels are
    ## a seq: any number of classes and any class row id, no legacy caps.
    race*: int32             # row in racialtypes.2da
    subRace*: string
    gender*: int32
    alignment*: array[2, int32]   # [good/evil, law/chaos], 0..100
    baseAbilities*: array[6, int32]    # ability order: STR DEX CON INT WIS CHA
    abilityBonuses*: array[6, int32]   # non-base bonuses (items/effects)
    classes*: seq[ClassLevel]
    xp*: int32
    currentHp*: int32
    maxHp*: int32
    baseSkills*: Table[int32, int32]   # skill id -> base ranks
    feats*: seq[int32]
    sizeCategory*: int32     # CREATURE_SIZE_* from appearance.2da
    effectAbility*: array[6, int32]    # derived from active effects (M2.4)
    effectSkills*: Table[int32, int32] # derived skill bonuses from effects
    itemAbility*: array[6, int32]      # derived from equipped items (M2.5)
    itemSkills*: Table[int32, int32]   # derived skill bonuses from items
    itemFeats*: seq[int32]             # feats granted by equipped items

  Rng* = object
    state*: uint64

  WeaponProfile* = object
    ## Weapon damage/crit profile (M2.3). diceCount == 0 means unarmed/none
    ## and is replaced by the size-based unarmed profile.
    diceCount*: int32
    dieSides*: int32
    flatDamage*: int32
    damageType*: int32       # DAMAGE_TYPE_* value
    critRange*: int32        # threat values: 1 = 20 only, 2 = 19-20
    critMultiplier*: int32   # x2, x3, ...
    attackBonus*: int32
    enhancement*: int32      # weapon power (bypasses DR up to this)
    ranged*: bool

  AcModifiers* = object
    armor*, shield*, natural*, deflection*, dodge*, misc*: int32
    maxDex*: int32           # -1 = uncapped

  CombatState* = object
    ## Per-object combat state (M2.3). Static bonuses are inputs for items/
    ## effects; the engine fills in combat/target/death fields.
    ac*: AcModifiers
    attackBonus*: int32
    damageBonus*: int32
    fortBonus*, reflexBonus*, willBonus*: int32
    babOverride*: int32      # -1 = derive from class tables
    inCombat*: bool
    attackTarget*: uint32
    attemptedTarget*: uint32
    lastAttacker*: uint32
    lastDamager*: uint32
    initiative*: int32
    nextAttackMs*: int64
    hp*, maxHp*: int32       # used only for creatures without a character sheet
    dead*: bool
    destroyable*, raiseable*, selectableWhenDead*: bool
    weapon*: WeaponProfile
    immunityMask*: uint64    # bit n = IMMUNITY_TYPE_n
    damageResistance*: Table[int32, int32]  # DAMAGE_TYPE_* -> flat reduction
    damageImmunity*: Table[int32, int32]    # DAMAGE_TYPE_* -> percent (0..100)
    damageTaken*: Table[int32, int32]       # damage received by type
    totalDamageTaken*: int32
    lastDamageTaken*: Table[int32, int32]   # last damage event by type
    lastDamageTotal*: int32                 # last damage event total
    damageReduction*: int32
    damageReductionPower*: int32
    # Derived effect aggregates (M2.4), rebuilt by effects.recomputeEffects.
    effectAc*, effectAttack*, effectDamage*: int32
    effectFort*, effectReflex*, effectWill*: int32
    effectImmunityMask*: uint64
    effectDamageImmunity*: Table[int32, int32]  # DAMAGE_TYPE_* -> percent
    effectResistance*: Table[int32, int32]      # DAMAGE_TYPE_* -> flat
    effectDamageReduction*: int32
    effectDamageReductionPower*: int32
    tempHp*: int32           # temporary hit points (consumed before HP)
    # Derived equipment aggregates (M2.5), rebuilt by items.recomputeEquipment.
    equipAc*, equipAttack*, equipDamage*: int32
    equipFort*, equipReflex*, equipWill*: int32
    equipImmunityMask*: uint64
    equipDamageImmunity*: Table[int32, int32]  # DAMAGE_TYPE_* -> percent
    equipResistance*: Table[int32, int32]      # DAMAGE_TYPE_* -> flat
    equipDamageReduction*, equipDamageReductionPower*: int32
    equipWeapon*: WeaponProfile
    equipHasWeapon*: bool

  Effect* = object
    ## Script-visible effect instance/template (M2.4). Plain value data so
    ## save/load (M2.6) can serialize it directly.
    id*: uint32
    effectType*: int32
    subtype*: int32
    durationType*: int32     # -1 template; 0 instant; 1 temporary; 2 permanent
    durationMs*: int64       # temporary duration requested in ms
    creator*: uint32
    spellId*: int32
    tag*: string
    ints*: seq[int32]
    floats*: seq[float32]
    strings*: seq[string]
    objects*: seq[uint32]
    iconId*: int32           # explicit EFFECT_ICON_* (0 = derive from type)
    hideIcon*: bool
    vsRace*: int32           # -1 = none
    vsLawChaos*: int32       # -1 = none
    vsGoodEvil*: int32       # -1 = none
    vsTrap*: bool
    links*: seq[uint32]      # template child handles (EffectLinkEffects)
    children*: seq[uint32]   # applied child handles
    parent*: uint32          # applied parent handle (0 = none)
    applied*: bool
    appliedTo*: uint32
    expireMs*: int64         # high(int64) = never
    nextTickMs*: int64       # next regeneration tick (high = none)
    tickIntervalMs*: int64
    tickAmount*: int32
    linkId*: string          # effects applied as one linked group share it
    seq*: int64              # application order

  VisualEvent* = object
    targetId*: uint32
    vfxId*: int32
    missEffect*: bool
    scale*: float32
    atSimMs*: int64

  ItemProperty* = object
    ## Script-visible item property (M2.5). Plain value data so save/load
    ## (M2.6) can serialize `EngineCtx.itemProps` directly.
    id*: uint32
    propType*: int32         # ITEM_PROPERTY_*
    subtype*: int32
    costTable*: int32
    costTableValue*: int32
    param1*: int32
    param1Value*: int32
    durationType*: int32     # -1 template; 0 instant; 1 temporary; 2 permanent
    durationMs*: int64
    expireMs*: int64         # high(int64) = never
    attachedItem*: uint32    # 0 when the property is an unattached template
    tag*: string

  ItemSheet* = object
    ## Runtime state of an item object (M2.5).
    resref*: string
    baseItem*: int32
    identified*: bool
    stackSize*: int32
    charges*: int32
    droppable*: bool
    pickpocketable*: bool
    cursed*: bool
    possessor*: uint32       # creature/placeable container id; 0 = none
    equippedSlot*: int32     # INVENTORY_SLOT_*; -1 = not equipped
    cost*: int32             # gold piece value (0 = derive from baseitems)
    appearance*: int32
    properties*: seq[uint32] # attached itemproperty handles, in order

  ItemStore* = object
    ## Merchant/store state attached to a placeable (M2.5).
    gold*: int32             # -1 = does not use gold
    maxBuyPrice*: int32      # -1 = unlimited
    identifyCost*: int32     # default 100; -1 = does not identify
    markup*: int32           # percent added to buy price
    markdown*: int32         # percent subtracted from sell price
    openFor*: uint32         # player the store is currently open for (0 = none)

  EventKind* = enum
    evNone, evModuleLoad, evAreaEnter, evAreaExit, evCreatureSpawn,
    evCreatureDeath, evHeartbeat, evAttacked, evDamaged, evUserDefined,
    evTriggerEnter, evTriggerExit, evDoorOpen, evDoorClosed, evUsed,
    evConversation, evPlayerDying, evPlayerDeath, evPlayerRespawn,
    evPlayerRest

  EventArgs* = object
    kind*: EventKind
    selfId*: uint32
    otherId*: uint32
    spellTargetId*: uint32
    speakerId*: uint32
    userDefined*: int32      # GetUserDefinedEventNumber for evUserDefined

  EngineCtx* = ref object
    objects*: Table[uint32, WorldObject]
    nextId*: uint32
    moduleId*: uint32
    areaId*: uint32
    events*: EventArgs
    logs*: seq[string]
    locals*: Table[uint32, Table[string, VmValue]]
    chars*: Table[uint32, Character]
    combat*: Table[uint32, CombatState]
    pcs*: seq[uint32]
    now*: proc (): int64                       # injected sim clock (ms)
    areas*: seq[uint32]                        # areas in creation order
    residents*: Table[uint32, seq[uint32]]     # area id -> objects, arrival order
    tags*: Table[string, seq[uint32]]          # tag -> objects in creation order
    areaCursor*: Table[uint32, int]            # GetFirst/NextObjectInArea position
    effects*: Table[uint32, Effect]
    nextEffectId*: uint32
    nextEffectSeq*: int64
    appliedEffects*: Table[uint32, seq[uint32]] # target -> applied handles
    effectCursor*: Table[uint32, int]           # GetFirst/NextEffect position
    visualEvents*: seq[VisualEvent]
    lastRunScriptEffect*: uint32
    lastRunScriptEffectType*: int32
    items*: Table[uint32, ItemSheet]
    itemProps*: Table[uint32, ItemProperty]
    nextItemPropId*: uint32
    inventory*: Table[uint32, seq[uint32]]      # possessor -> item ids (order)
    invCursor*: Table[uint32, int]              # GetFirst/NextItemInInventory
    itemPropCursor*: Table[uint32, int]         # GetFirst/NextItemProperty
    gold*: Table[uint32, int32]
    stores*: Table[uint32, ItemStore]
    lastEquipped*, lastEquippedBy*: uint32
    lastUnequipped*, lastUnequippedBy*: uint32
    onEquipmentChanged*: proc (ctx: EngineCtx, targetId: uint32) {.closure.}
    onCreatureDied*: proc (ctx: EngineCtx, creatureId, killerId: uint32) {.closure.}
    onXpGained*: proc (delta: int64) {.closure.}  # M2.9 stats
    locations*: Table[uint32, Location]
    nextLocId*: uint32
    lastLocation*: uint32
    startLocation*: Location   # module entry location (M2.7)
    pcPublicKeys*: Table[uint32, string]  # PC id -> CD-key public part (M3.2)
    gameDifficulty*: int32     # GAME_DIFFICULTY_* (GetGameDifficulty)

proc newEngineCtx*(): EngineCtx =
  result = EngineCtx(nextId: ObjIdBase,
                     objects: initTable[uint32, WorldObject](),
                     locals: initTable[uint32, Table[string, VmValue]](),
                     chars: initTable[uint32, Character](),
                     combat: initTable[uint32, CombatState](),
                     now: proc (): int64 = 0,
                     residents: initTable[uint32, seq[uint32]](),
                     tags: initTable[string, seq[uint32]](),
                     areaCursor: initTable[uint32, int](),
                     effects: initTable[uint32, Effect](),
                     nextEffectId: 1'u32,
                     appliedEffects: initTable[uint32, seq[uint32]](),
                     effectCursor: initTable[uint32, int](),
                     visualEvents: @[],
                     logs: @[], pcs: @[], areas: @[],
                     items: initTable[uint32, ItemSheet](),
                     itemProps: initTable[uint32, ItemProperty](),
                     nextItemPropId: 1'u32,
                     inventory: initTable[uint32, seq[uint32]](),
                     invCursor: initTable[uint32, int](),
                     itemPropCursor: initTable[uint32, int](),
                     gold: initTable[uint32, int32](),
                     stores: initTable[uint32, ItemStore](),
                     locations: initTable[uint32, Location](),
                     nextLocId: 1'u32,
                     pcPublicKeys: initTable[uint32, string](),
                     gameDifficulty: 2)   # GAME_DIFFICULTY_NORMAL

proc newLocationHandle*(ctx: EngineCtx, l: Location): uint32 =
  ## Allocates a script-visible location handle in `EngineCtx.locations`.
  let id = ctx.nextLocId
  inc ctx.nextLocId
  ctx.locations[id] = l
  ctx.lastLocation = id
  id

proc addObject*(ctx: EngineCtx, kind: ObjKind, tag = "", name = "",
                resref = "", areaId: uint32 = 0,
                isPC = false): uint32 =
  let id = ctx.nextId
  inc ctx.nextId
  ctx.objects[id] = WorldObject(id: id, kind: kind, tag: tag, name: name,
                                resref: resref, areaId: areaId, isPC: isPC,
                                commandable: true,
                                nextHeartbeatMs: ctx.now() + RoundMs)
  if kind == okModule: ctx.moduleId = id
  if kind == okArea:
    ctx.areaId = id
    ctx.areas.add id
  if kind == okCreature and isPC: ctx.pcs.add id
  if areaId != 0: ctx.residents.mgetOrPut(areaId, @[]).add id
  if tag.len > 0: ctx.tags.mgetOrPut(tag, @[]).add id
  if ctx.events.selfId == 0: ctx.events.selfId = id
  result = id

proc resolveObj*(ctx: EngineCtx, raw: uint32): uint32 =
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

proc removeId(list: var seq[uint32], id: uint32) =
  let idx = list.find(id)
  if idx >= 0: list.delete(idx)

proc destroyObject*(ctx: EngineCtx, objRaw: uint32): bool =
  ## Removes an object from the world; its handle becomes invalid and its
  ## locals go with it. Returns false when the object is already invalid.
  let id = resolveObj(ctx, objRaw)
  if not ctx.objects.hasKey(id): return false
  let o = ctx.objects[id]
  if ctx.residents.hasKey(o.areaId): removeId(ctx.residents[o.areaId], id)
  if ctx.tags.hasKey(o.tag): removeId(ctx.tags[o.tag], id)
  ctx.objects.del id
  ctx.locals.del id
  ctx.chars.del id
  ctx.combat.del id
  # Inventory/items: remove an item from its possessor, or detach the
  # contents of a destroyed container; drop attached item properties.
  var equipOwner = 0'u32
  if ctx.items.hasKey(id):
    let sheet = ctx.items[id]
    equipOwner = sheet.possessor
    if equipOwner != 0 and ctx.inventory.hasKey(equipOwner):
      removeId(ctx.inventory[equipOwner], id)
    for h in sheet.properties:
      ctx.itemProps.del h
    ctx.items.del id
    ctx.itemPropCursor.del id
    ctx.invCursor.del id
  if ctx.inventory.hasKey(id):
    for itemId in ctx.inventory[id]:
      if ctx.items.hasKey(itemId):
        var item = ctx.items[itemId]
        item.possessor = 0
        item.equippedSlot = -1
        ctx.items[itemId] = item
    ctx.inventory.del id
    ctx.invCursor.del id
  ctx.gold.del id
  ctx.stores.del id
  if equipOwner != 0 and ctx.objects.hasKey(equipOwner) and
     not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, equipOwner)
  # Drop effects applied to the destroyed object.
  if ctx.appliedEffects.hasKey(id):
    for h in ctx.appliedEffects[id]:
      ctx.effects.del h
    ctx.appliedEffects.del id
  ctx.effectCursor.del id
  removeId(ctx.pcs, id)
  true

proc moveToArea*(ctx: EngineCtx, objRaw, areaRaw: uint32): bool =
  ## Changes an object's area residency (arrival order = end of the list).
  ## Returns false for an invalid object, an invalid target area, or when
  ## the object is itself a module or area.
  let id = validId(ctx, objRaw)
  let areaId = resolveObj(ctx, areaRaw)
  if id == 0 or not ctx.objects.hasKey(areaId): return false
  if ctx.objects[areaId].kind != okArea: return false
  if ctx.objects[id].kind in [okModule, okArea]: return false
  let old = ctx.objects[id].areaId
  if old == areaId: return true
  if ctx.residents.hasKey(old): removeId(ctx.residents[old], id)
  ctx.objects[id].areaId = areaId
  ctx.residents.mgetOrPut(areaId, @[]).add id
  true

proc objectTypeBits*(kind: ObjKind): int32 =
  case kind
  of okCreature: 1
  of okItem: 2
  of okTrigger: 4
  of okDoor: 8
  of okWaypoint: 32
  of okPlaceable: 64
  else: 0

proc areaOf(ctx: EngineCtx, raw: uint32): uint32 =
  ## Area for the area-iteration natives: the given area, else the caller's.
  let o = ctx.getObj(raw)
  if o.kind == okArea: return o.id
  ctx.getObj(ObjSelfRaw).areaId

proc nextInArea(ctx: EngineCtx, areaId: uint32, filter: int32,
                fromIdx: int): uint32 =
  result = ObjInvalidRaw2             # 0 would read as OBJECT_SELF
  var i = max(0, fromIdx)
  if ctx.residents.hasKey(areaId):
    let list = ctx.residents[areaId]
    while i < list.len:
      let id = list[i]
      inc i
      if ctx.objects.hasKey(id) and
         (objectTypeBits(ctx.objects[id].kind) and filter) != 0:
        result = id
        break
  ctx.areaCursor[areaId] = i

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
      if o.kind == okInvalid: return vmObject(ObjInvalidRaw2)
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
  # GetPCPublicCDKey(369): public part of the CD key a player logged in with
  # (M3.2 world attach); empty for NPCs / offline PCs.
  vm.defineNative(369'u16, "GetPCPublicCDKey", @[nkObject, nkInt], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id == 0: return vmString("")
      vmString(ctx.pcPublicKeys.getOrDefault(id, "")))
  vm.defineNative(548'u16, "GetFirstPC", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmObject(if ctx.pcs.len > 0: ctx.pcs[0] else: ObjInvalidRaw2))
  vm.defineNative(549'u16, "GetNextPC", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let cur = resolveObj(ctx, args[0].objVal)
      let idx = ctx.pcs.find(cur)
      if idx >= 0 and idx + 1 < ctx.pcs.len: vmObject(ctx.pcs[idx + 1])
      else: vmObject(ObjInvalidRaw2))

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
      vmObject(ObjInvalidRaw2))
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

  # Local variable deletions and Location locals (M2.6): DeleteLocalInt(265),
  # DeleteLocalFloat(266), DeleteLocalString(267), DeleteLocalObject(268),
  # DeleteLocalLocation(269), SetLocalLocation(152), GetLocalLocation(153);
  # JSON locals SetLocalJson(998), GetLocalJson(997), DeleteLocalJson(999)
  # store opaque JSON text as a string local.
  proc delLocal(raw: uint32, name: string) =
    let id = validId(ctx, raw)
    if id != 0 and ctx.locals.hasKey(id): ctx.locals[id].del(name)
  vm.defineNative(265'u16, "DeleteLocalInt", @[nkObject, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      delLocal(args[0].objVal, args[1].strVal); vmInt(0))
  vm.defineNative(266'u16, "DeleteLocalFloat", @[nkObject, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      delLocal(args[0].objVal, args[1].strVal); vmInt(0))
  vm.defineNative(267'u16, "DeleteLocalString", @[nkObject, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      delLocal(args[0].objVal, args[1].strVal); vmInt(0))
  vm.defineNative(268'u16, "DeleteLocalObject", @[nkObject, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      delLocal(args[0].objVal, args[1].strVal); vmInt(0))
  vm.defineNative(269'u16, "DeleteLocalLocation", @[nkObject, nkString],
    nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      delLocal(args[0].objVal, args[1].strVal); vmInt(0))
  vm.defineNative(152'u16, "SetLocalLocation",
    @[nkObject, nkString, nkLocation], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      setLocal(args, vmLocation(args[2].locVal)); vmInt(0))
  vm.defineNative(153'u16, "GetLocalLocation", @[nkObject, nkString],
    nrLocation,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id != 0 and ctx.locals.hasKey(id) and
         ctx.locals[id].hasKey(args[1].strVal) and
         ctx.locals[id][args[1].strVal].kind == vkLocation:
        return ctx.locals[id][args[1].strVal]
      vmLocation(0))
  vm.defineNative(998'u16, "SetLocalJson",
    @[nkObject, nkString, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      setLocal(args, vmString(args[2].strVal)); vmInt(0))
  vm.defineNative(997'u16, "GetLocalJson", @[nkObject, nkString], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id != 0 and ctx.locals.hasKey(id) and
         ctx.locals[id].hasKey(args[1].strVal) and
         ctx.locals[id][args[1].strVal].kind == vkString:
        return ctx.locals[id][args[1].strVal]
      vmString("null"))
  vm.defineNative(999'u16, "DeleteLocalJson", @[nkObject, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      delLocal(args[0].objVal, args[1].strVal); vmInt(0))

  # Locations (M2.6): locations are handles into EngineCtx.locations.
  # GetLocation(213), Location(215), GetPosition(27), GetFacing(28),
  # GetPositionFromLocation(223), GetAreaFromLocation(224),
  # GetFacingFromLocation(225), GetDistanceBetween(151),
  # GetDistanceBetweenLocations(298), GetDistanceToObject(41).
  proc locHandle(ctx: EngineCtx, l: Location): uint32 =
    newLocationHandle(ctx, l)
  proc getLoc(ctx: EngineCtx, raw: uint32): Location =
    if raw != 0 and ctx.locations.hasKey(raw): ctx.locations[raw]
    else: Location()
  proc objLocation(ctx: EngineCtx, id: uint32): Location =
    if id != 0 and ctx.objects.hasKey(id):
      let o = ctx.objects[id]
      result = Location(areaId: o.areaId, x: o.posX, y: o.posY, z: o.posZ,
                        facing: o.facing)
  proc dist(a, b: Location): float32 =
    let dx = a.x - b.x
    let dy = a.y - b.y
    let dz = a.z - b.z
    sqrt(dx * dx + dy * dy + dz * dz)
  vm.defineNative(213'u16, "GetLocation", @[nkObject], nrLocation,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if id == 0: return vmLocation(0)
      vmLocation(locHandle(ctx, objLocation(ctx, id))))
  vm.defineNative(215'u16, "Location",
    @[nkVector, nkObject, nkFloat], nrLocation,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = validId(ctx, args[1].objVal)
      let area = if areaId != 0 and ctx.objects[areaId].kind == okArea:
                   areaId else: 0'u32
      let v = args[0].vecVal
      vmLocation(locHandle(ctx, Location(areaId: area, x: v[0], y: v[1],
                                         z: v[2], facing: args[2].floatVal))))
  vm.defineNative(27'u16, "GetPosition", @[nkObject], nrVector,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let l = objLocation(ctx, validId(ctx, args[0].objVal))
      vmVector(l.x, l.y, l.z))
  vm.defineNative(28'u16, "GetFacing", @[nkObject], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      vmFloat(if id != 0: ctx.objects[id].facing else: 0.0'f32))
  vm.defineNative(223'u16, "GetPositionFromLocation", @[nkLocation], nrVector,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let l = getLoc(ctx, args[0].locVal)
      vmVector(l.x, l.y, l.z))
  vm.defineNative(224'u16, "GetAreaFromLocation", @[nkLocation], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let l = getLoc(ctx, args[0].locVal)
      if l.areaId != 0 and ctx.objects.hasKey(l.areaId):
        vmObject(l.areaId)
      else: vmObject(ObjInvalidRaw2))
  vm.defineNative(225'u16, "GetFacingFromLocation", @[nkLocation], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmFloat(getLoc(ctx, args[0].locVal).facing))
  vm.defineNative(151'u16, "GetDistanceBetween", @[nkObject, nkObject],
    nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let a = objLocation(ctx, validId(ctx, args[0].objVal))
      let b = objLocation(ctx, validId(ctx, args[1].objVal))
      vmFloat(dist(a, b)))
  vm.defineNative(298'u16, "GetDistanceBetweenLocations",
    @[nkLocation, nkLocation], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmFloat(dist(getLoc(ctx, args[0].locVal),
                   getLoc(ctx, args[1].locVal))))
  vm.defineNative(41'u16, "GetDistanceToObject", @[nkObject, nkObject],
    nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let a = objLocation(ctx, validId(ctx, args[0].objVal))
      let b = objLocation(ctx, validId(ctx, args[1].objVal))
      vmFloat(dist(a, b)))

  # Action stack: AssignCommand(6) queues on the subject's front,
  # ActionDoCommand(294) queues on OBJECT_SELF's front; SetCommandable(162)
  # / GetCommandable(163) gate it. Modules, areas and items have no stack.
  proc queueFront(ctx: EngineCtx, id: uint32, a: VmValue) =
    ctx.objects[id].queue.insert a, 0
  proc canQueue(ctx: EngineCtx, id: uint32): bool =
    id != 0 and ctx.objects[id].commandable and
      ctx.objects[id].kind notin [okModule, okArea, okItem]
  vm.defineNative(6'u16, "AssignCommand", @[nkObject, nkAction], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      if canQueue(ctx, id): queueFront(ctx, id, args[1])
      vmInt(0))
  vm.defineNative(294'u16, "ActionDoCommand", @[nkAction], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, ObjSelfRaw)
      if canQueue(ctx, id): queueFront(ctx, id, args[0])
      vmInt(0))
  vm.defineNative(162'u16, "SetCommandable", @[nkInt, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[1].objVal)
      if id != 0: ctx.objects[id].commandable = args[0].intVal != 0
      vmInt(0))
  vm.defineNative(163'u16, "GetCommandable", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = validId(ctx, args[0].objVal)
      vmInt(if id != 0 and ctx.objects[id].commandable: 1 else: 0))

  # Area residency: GetFirstObjectInArea(93), GetNextObjectInArea(94) share
  # one cursor per area; GetObjectByTag(200) never returns the module.
  vm.defineNative(93'u16, "GetFirstObjectInArea", @[nkObject, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = areaOf(ctx, args[0].objVal)
      if areaId == 0: return vmObject(ObjInvalidRaw2)
      vmObject(nextInArea(ctx, areaId, args[1].intVal, 0)))
  vm.defineNative(94'u16, "GetNextObjectInArea", @[nkObject, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let areaId = areaOf(ctx, args[0].objVal)
      if areaId == 0: return vmObject(ObjInvalidRaw2)
      vmObject(nextInArea(ctx, areaId, args[1].intVal,
                          ctx.areaCursor.getOrDefault(areaId, 0))))
  vm.defineNative(200'u16, "GetObjectByTag", @[nkString, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      result = vmObject(ObjInvalidRaw2)
      if int(args[1].intVal) >= 0 and ctx.tags.hasKey(args[0].strVal):
        var seen = 0
        for id in ctx.tags[args[0].strVal]:
          if ctx.objects.hasKey(id) and ctx.objects[id].kind != okModule:
            if seen == int(args[1].intVal): return vmObject(id)
            inc seen)

  # Global engine queries: GetGameDifficulty(513), NWNXGetIsAvailable(1151).
  # Difficulty defaults to NORMAL; NWNX plugins never load under newnw.
  vm.defineNative(513'u16, "GetGameDifficulty", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(ctx.gameDifficulty))
  vm.defineNative(1151'u16, "NWNXGetIsAvailable", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue = vmInt(0))

  # Distance conversions: FeetToMeters(218).
  vm.defineNative(218'u16, "FeetToMeters", @[nkFloat], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmFloat(args[0].floatVal * 0.3048'f32))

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
