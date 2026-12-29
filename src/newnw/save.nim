## Save/load and BIC import (M2.6).
## Save format: a versioned JSON document ("newnw-save", version 1) holding
## the world/object model, clock, locals, character sheets, combat state,
## effects, items/properties/stores, inventory/gold, locations and (for
## in-memory stores) campaign variables. Plain value data only: transient
## runtime structures (delayed actions, action queues, VM programs, cursor
## positions, visual events) are intentionally not persisted.
## BIC import reads NWN 1 / EE `.bic` GFF character files into the same
## runtime model so an imported character can be saved with `saveWorld`.

import std/[algorithm, json, options, sequtils, streams, strutils, tables]

import neverwinter/gff

import newnw/[nwvm, natives, world, rules, items, campaign, interact, combat,
              effects, space]

const
  SaveFormat* = "newnw-save"
  SaveVersion* = 1

# ---- generic JSON helpers ----

proc js(v: SomeInteger): JsonNode = %BiggestInt(v)
proc js(v: uint64): JsonNode = %cast[int64](v)
proc js(v: float32): JsonNode = %float64(v)
proc js(v: bool): JsonNode = %v
proc js(v: string): JsonNode = %v

proc getI(n: JsonNode, key: string, def = 0'i64): int64 =
  if n.isNil or not n.hasKey(key) or n[key].kind == JNull: def
  else: n[key].getBiggestInt()

proc getI32(n: JsonNode, key: string, def = 0'i32): int32 =
  int32(getI(n, key, int64(def)))
proc getU32(n: JsonNode, key: string, def = 0'u32): uint32 =
  uint32(getI(n, key, int64(def)))
proc getU64(n: JsonNode, key: string, def = 0'u64): uint64 =
  cast[uint64](getI(n, key, cast[int64](def)))
proc getF(n: JsonNode, key: string, def = 0.0'f32): float32 =
  if n.isNil or not n.hasKey(key) or n[key].kind == JNull: def
  else: float32(n[key].getFloat())
proc getB(n: JsonNode, key: string, def = false): bool =
  if n.isNil or not n.hasKey(key) or n[key].kind == JNull: def
  else: n[key].getBool()
proc getS(n: JsonNode, key: string, def = ""): string =
  if n.isNil or not n.hasKey(key) or n[key].kind == JNull: def
  else: n[key].getStr()

proc jObj(n: JsonNode, key: string): JsonNode =
  if not n.isNil and n.hasKey(key) and n[key].kind == JObject: n[key]
  else: newJObject()
proc jArr(n: JsonNode, key: string): JsonNode =
  if not n.isNil and n.hasKey(key) and n[key].kind == JArray: n[key]
  else: newJArray()

proc jIntArr(s: seq[int32]): JsonNode =
  result = newJArray()
  for v in s: result.add js(v)
proc jU32Arr(s: seq[uint32]): JsonNode =
  result = newJArray()
  for v in s: result.add js(v)
proc jStrArr(s: seq[string]): JsonNode =
  result = newJArray()
  for v in s: result.add js(v)
proc jF32Arr(s: seq[float32]): JsonNode =
  result = newJArray()
  for v in s: result.add js(v)

proc jIntMap(t: Table[int32, int32]): JsonNode =
  result = newJArray()
  for k, v in t:
    result.add %*{"k": js(k), "v": js(v)}
proc jIntMapStr(t: Table[int32, int32]): JsonNode =
  result = newJArray()
  for k, v in t:
    result.add %*{"k": js(k), "v": js(v)}

proc toIntMap(n: JsonNode): Table[int32, int32] =
  result = initTable[int32, int32]()
  if n.isNil or n.kind != JArray: return
  for e in n:
    result[getI32(e, "k")] = getI32(e, "v")

proc jLocalValue(v: VmValue): JsonNode =
  result = newJObject()
  result["kind"] = js(($v.kind)[2 .. ^1].toLowerAscii)
  case v.kind
  of vkInt: result["v"] = js(v.intVal)
  of vkFloat: result["v"] = js(v.floatVal)
  of vkString: result["v"] = js(v.strVal)
  of vkObject: result["v"] = js(v.objVal)
  of vkLocation: result["v"] = js(v.locVal)
  of vkVector:
    result["v"] = %*[js(v.vecVal[0]), js(v.vecVal[1]), js(v.vecVal[2])]
  of vkAction:
    result["kind"] = js("int")
    result["v"] = js(0)          # actions are not persisted
  of vkEffect: result["v"] = js(v.effectVal)
  of vkItemProperty: result["v"] = js(v.ipVal)

proc fromLocalValue(n: JsonNode): VmValue =
  let kind = getS(n, "kind")
  case kind
  of "int": return vmInt(getI32(n, "v", 0))
  of "float": return vmFloat(getF(n, "v", 0))
  of "string": return vmString(getS(n, "v"))
  of "object": return vmObject(getU32(n, "v"))
  of "location": return vmLocation(getU32(n, "v"))
  of "vector":
    let a = n["v"]
    if a.len >= 3:
      return vmVector(float32(a[0].getFloat()), float32(a[1].getFloat()),
                      float32(a[2].getFloat()))
    return vmVector(0, 0, 0)
  of "effect": return vmEffect(getU32(n, "v"))
  of "itemproperty": return vmItemProperty(getU32(n, "v"))
  else: vmInt(0)

# ---- value serializers ----

proc jWeapon(w: WeaponProfile): JsonNode =
  %*{"diceCount": js(w.diceCount), "dieSides": js(w.dieSides),
     "flatDamage": js(w.flatDamage), "damageType": js(w.damageType),
     "critRange": js(w.critRange), "critMultiplier": js(w.critMultiplier),
     "attackBonus": js(w.attackBonus), "enhancement": js(w.enhancement),
     "ranged": js(w.ranged)}

proc fromWeapon(n: JsonNode): WeaponProfile =
  WeaponProfile(
    diceCount: getI32(n, "diceCount"), dieSides: getI32(n, "dieSides"),
    flatDamage: getI32(n, "flatDamage"), damageType: getI32(n, "damageType"),
    critRange: getI32(n, "critRange"),
    critMultiplier: getI32(n, "critMultiplier"),
    attackBonus: getI32(n, "attackBonus"),
    enhancement: getI32(n, "enhancement"), ranged: getB(n, "ranged"))

proc jAc(a: AcModifiers): JsonNode =
  %*{"armor": js(a.armor), "shield": js(a.shield),
     "natural": js(a.natural), "deflection": js(a.deflection),
     "dodge": js(a.dodge), "misc": js(a.misc), "maxDex": js(a.maxDex)}

proc fromAc(n: JsonNode): AcModifiers =
  AcModifiers(armor: getI32(n, "armor"), shield: getI32(n, "shield"),
    natural: getI32(n, "natural"), deflection: getI32(n, "deflection"),
    dodge: getI32(n, "dodge"), misc: getI32(n, "misc"),
    maxDex: getI32(n, "maxDex", -1))

proc jObject(o: WorldObject): JsonNode =
  var poly = newJArray()
  for p in o.triggerPoly:
    poly.add %*[js(p[0]), js(p[1])]
  result = %*{"id": js(o.id), "kind": js($o.kind), "tag": js(o.tag),
    "name": js(o.name), "resref": js(o.resref), "areaId": js(o.areaId),
    "isPC": js(o.isPC), "commandable": js(o.commandable),
    "onHeartbeat": js(o.onHeartbeat), "onAttacked": js(o.onAttacked),
    "onDamaged": js(o.onDamaged), "onDeath": js(o.onDeath),
    "onUserDefined": js(o.onUserDefined),
    "onOpen": js(o.onOpen), "onClosed": js(o.onClosed),
    "onUsed": js(o.onUsed), "onFailToOpen": js(o.onFailToOpen),
    "onEnter": js(o.onEnter), "onExit": js(o.onExit),
    "onConversation": js(o.onConversation), "onSpawn": js(o.onSpawn),
    "onClick": js(o.onClick),
    "doorOpen": js(o.doorOpen), "locked": js(o.locked),
    "keyRequired": js(o.keyRequired), "keyTag": js(o.keyTag),
    "useable": js(o.useable), "transitionFlags": js(o.transitionFlags),
    "transitionTo": js(o.transitionTo),
    "transitionTarget": js(o.transitionTarget),
    "triggerType": js(o.triggerType), "triggerPoly": poly,
    "placeableType": js(o.placeableType), "appearance": js(o.appearance),
    "plot": js(o.plot), "masterId": js(o.masterId),
    "associateType": js(o.associateType),
    "actionModes": js(o.actionModes),
    "posX": js(o.posX), "posY": js(o.posY), "posZ": js(o.posZ),
    "facing": js(o.facing), "nextHeartbeatMs": js(o.nextHeartbeatMs)}
  var es = newJObject()
  for k, v in o.eventScripts: es[$k] = js(v)
  result["eventScripts"] = es

proc parseKind(s: string): ObjKind =
  for k in ObjKind:
    if $k == s: return k
  okInvalid

proc fromObject(n: JsonNode): WorldObject =
  result = WorldObject(id: getU32(n, "id"), kind: parseKind(getS(n, "kind")),
    tag: getS(n, "tag"), name: getS(n, "name"), resref: getS(n, "resref"),
    areaId: getU32(n, "areaId"), isPC: getB(n, "isPC"),
    commandable: getB(n, "commandable", true),
    onHeartbeat: getS(n, "onHeartbeat"),
    onAttacked: getS(n, "onAttacked"),
    onDamaged: getS(n, "onDamaged"), onDeath: getS(n, "onDeath"),
    onUserDefined: getS(n, "onUserDefined"),
    onOpen: getS(n, "onOpen"), onClosed: getS(n, "onClosed"),
    onUsed: getS(n, "onUsed"), onFailToOpen: getS(n, "onFailToOpen"),
    onEnter: getS(n, "onEnter"), onExit: getS(n, "onExit"),
    onConversation: getS(n, "onConversation"), onSpawn: getS(n, "onSpawn"),
    onClick: getS(n, "onClick"),
    doorOpen: getB(n, "doorOpen"), locked: getB(n, "locked"),
    keyRequired: getB(n, "keyRequired"), keyTag: getS(n, "keyTag"),
    useable: getB(n, "useable"),
    transitionFlags: getI32(n, "transitionFlags"),
    transitionTo: getS(n, "transitionTo"),
    transitionTarget: getU32(n, "transitionTarget"),
    triggerType: getI32(n, "triggerType"),
    placeableType: getI32(n, "placeableType"),
    appearance: getI32(n, "appearance"),
    plot: getB(n, "plot"), masterId: getU32(n, "masterId"),
    associateType: getI32(n, "associateType"),
    actionModes: getI32(n, "actionModes"),
    posX: getF(n, "posX"), posY: getF(n, "posY"), posZ: getF(n, "posZ"),
    facing: getF(n, "facing"),
    nextHeartbeatMs: getI(n, "nextHeartbeatMs", high(int64)),
    eventScripts: initTable[int32, string]())
  if n.hasKey("eventScripts") and n["eventScripts"].kind == JObject:
    for k, v in n["eventScripts"].pairs:
      try: result.eventScripts[int32(parseInt(k))] = v.getStr()
      except ValueError: discard
  if n.hasKey("triggerPoly") and n["triggerPoly"].kind == JArray:
    for p in n["triggerPoly"]:
      if p.kind == JArray and p.len >= 2:
        result.triggerPoly.add [float32(p[0].getFloat()),
                                float32(p[1].getFloat())]

proc jChar(c: Character): JsonNode =
  result = %*{"race": js(c.race), "subRace": js(c.subRace),
    "gender": js(c.gender),
    "alignment": %*[js(c.alignment[0]), js(c.alignment[1])],
    "baseAbilities": jIntArr(@(c.baseAbilities)),
    "abilityBonuses": jIntArr(@(c.abilityBonuses)),
    "xp": js(c.xp), "currentHp": js(c.currentHp), "maxHp": js(c.maxHp),
    "baseSkills": jIntMap(c.baseSkills), "feats": jIntArr(c.feats),
    "sizeCategory": js(c.sizeCategory),
    "effectAbility": jIntArr(@(c.effectAbility)),
    "effectSkills": jIntMap(c.effectSkills),
    "itemAbility": jIntArr(@(c.itemAbility)),
    "itemSkills": jIntMap(c.itemSkills), "itemFeats": jIntArr(c.itemFeats)}
  var cl = newJArray()
  for c2 in c.classes:
    cl.add %*{"classId": js(c2.classId), "level": js(c2.level)}
  result["classes"] = cl

proc fromIntArr(n: JsonNode, dst: var array[6, int32]) =
  if n.isNil or n.kind != JArray: return
  for i in 0 ..< min(6, n.len): dst[i] = int32(n[i].getBiggestInt())
proc fromIntArr2(n: JsonNode, dst: var array[2, int32]) =
  if n.isNil or n.kind != JArray: return
  for i in 0 ..< min(2, n.len): dst[i] = int32(n[i].getBiggestInt())
proc fromIntSeq(n: JsonNode): seq[int32] =
  if n.isNil or n.kind != JArray: return @[]
  for e in n: result.add int32(e.getBiggestInt())

proc fromChar(n: JsonNode): Character =
  result = Character(race: getI32(n, "race"), subRace: getS(n, "subRace"),
    gender: getI32(n, "gender"), xp: getI32(n, "xp"),
    currentHp: getI32(n, "currentHp"), maxHp: getI32(n, "maxHp"),
    baseSkills: toIntMap(n["baseSkills"]), feats: fromIntSeq(n["feats"]),
    sizeCategory: getI32(n, "sizeCategory", 3),
    effectSkills: toIntMap(n["effectSkills"]),
    itemSkills: toIntMap(n["itemSkills"]),
    itemFeats: fromIntSeq(n["itemFeats"]), classes: @[])
  fromIntArr2(n["alignment"], result.alignment)
  fromIntArr(n["baseAbilities"], result.baseAbilities)
  fromIntArr(n["abilityBonuses"], result.abilityBonuses)
  fromIntArr(n["effectAbility"], result.effectAbility)
  fromIntArr(n["itemAbility"], result.itemAbility)
  if n.hasKey("classes") and n["classes"].kind == JArray:
    for e in n["classes"]:
      result.classes.add ClassLevel(classId: getI32(e, "classId"),
                                    level: getI32(e, "level"))

proc jCombat(c: CombatState): JsonNode =
  %*{"ac": jAc(c.ac), "attackBonus": js(c.attackBonus),
     "damageBonus": js(c.damageBonus), "fortBonus": js(c.fortBonus),
     "reflexBonus": js(c.reflexBonus), "willBonus": js(c.willBonus),
     "babOverride": js(c.babOverride), "inCombat": js(c.inCombat),
     "attackTarget": js(c.attackTarget),
     "attemptedTarget": js(c.attemptedTarget),
     "lastAttacker": js(c.lastAttacker), "lastDamager": js(c.lastDamager),
     "initiative": js(c.initiative), "nextAttackMs": js(c.nextAttackMs),
     "hp": js(c.hp), "maxHp": js(c.maxHp), "dead": js(c.dead),
     "destroyable": js(c.destroyable), "raiseable": js(c.raiseable),
     "selectableWhenDead": js(c.selectableWhenDead),
     "weapon": jWeapon(c.weapon), "immunityMask": js(c.immunityMask),
     "damageResistance": jIntMap(c.damageResistance),
     "damageImmunity": jIntMap(c.damageImmunity),
     "damageTaken": jIntMap(c.damageTaken),
     "totalDamageTaken": js(c.totalDamageTaken),
     "damageReduction": js(c.damageReduction),
     "damageReductionPower": js(c.damageReductionPower),
     "effectAc": js(c.effectAc), "effectAttack": js(c.effectAttack),
     "effectDamage": js(c.effectDamage), "effectFort": js(c.effectFort),
     "effectReflex": js(c.effectReflex), "effectWill": js(c.effectWill),
     "effectImmunityMask": js(c.effectImmunityMask),
     "effectDamageImmunity": jIntMap(c.effectDamageImmunity),
     "effectResistance": jIntMap(c.effectResistance),
     "effectDamageReduction": js(c.effectDamageReduction),
     "effectDamageReductionPower": js(c.effectDamageReductionPower),
     "tempHp": js(c.tempHp), "equipAc": js(c.equipAc),
     "equipAttack": js(c.equipAttack), "equipDamage": js(c.equipDamage),
     "equipFort": js(c.equipFort), "equipReflex": js(c.equipReflex),
     "equipWill": js(c.equipWill),
     "equipImmunityMask": js(c.equipImmunityMask),
     "equipDamageImmunity": jIntMap(c.equipDamageImmunity),
     "equipResistance": jIntMap(c.equipResistance),
     "equipDamageReduction": js(c.equipDamageReduction),
     "equipDamageReductionPower": js(c.equipDamageReductionPower),
     "equipWeapon": jWeapon(c.equipWeapon),
     "equipHasWeapon": js(c.equipHasWeapon)}

proc fromIntMap(n: JsonNode): Table[int32, int32] = toIntMap(n)

proc fromCombat(n: JsonNode): CombatState =
  result = CombatState(
    ac: fromAc(n["ac"]), attackBonus: getI32(n, "attackBonus"),
    damageBonus: getI32(n, "damageBonus"), fortBonus: getI32(n, "fortBonus"),
    reflexBonus: getI32(n, "reflexBonus"), willBonus: getI32(n, "willBonus"),
    babOverride: getI32(n, "babOverride", -1),
    inCombat: getB(n, "inCombat"),
    attackTarget: getU32(n, "attackTarget"),
    attemptedTarget: getU32(n, "attemptedTarget"),
    lastAttacker: getU32(n, "lastAttacker"),
    lastDamager: getU32(n, "lastDamager"),
    initiative: getI32(n, "initiative"),
    nextAttackMs: getI(n, "nextAttackMs", high(int64)),
    hp: getI32(n, "hp"), maxHp: getI32(n, "maxHp"), dead: getB(n, "dead"),
    destroyable: getB(n, "destroyable"),
    raiseable: getB(n, "raiseable"),
    selectableWhenDead: getB(n, "selectableWhenDead"),
    weapon: fromWeapon(n["weapon"]),
    immunityMask: getU64(n, "immunityMask"),
    damageResistance: fromIntMap(n["damageResistance"]),
    damageImmunity: fromIntMap(n["damageImmunity"]),
    damageTaken: fromIntMap(n["damageTaken"]),
    totalDamageTaken: getI32(n, "totalDamageTaken"),
    damageReduction: getI32(n, "damageReduction"),
    damageReductionPower: getI32(n, "damageReductionPower"),
    effectAc: getI32(n, "effectAc"), effectAttack: getI32(n, "effectAttack"),
    effectDamage: getI32(n, "effectDamage"),
    effectFort: getI32(n, "effectFort"),
    effectReflex: getI32(n, "effectReflex"),
    effectWill: getI32(n, "effectWill"),
    effectImmunityMask: getU64(n, "effectImmunityMask"),
    effectDamageImmunity: fromIntMap(n["effectDamageImmunity"]),
    effectResistance: fromIntMap(n["effectResistance"]),
    effectDamageReduction: getI32(n, "effectDamageReduction"),
    effectDamageReductionPower: getI32(n, "effectDamageReductionPower"),
    tempHp: getI32(n, "tempHp"),
    equipAc: getI32(n, "equipAc"), equipAttack: getI32(n, "equipAttack"),
    equipDamage: getI32(n, "equipDamage"), equipFort: getI32(n, "equipFort"),
    equipReflex: getI32(n, "equipReflex"), equipWill: getI32(n, "equipWill"),
    equipImmunityMask: getU64(n, "equipImmunityMask"),
    equipDamageImmunity: fromIntMap(n["equipDamageImmunity"]),
    equipResistance: fromIntMap(n["equipResistance"]),
    equipDamageReduction: getI32(n, "equipDamageReduction"),
    equipDamageReductionPower: getI32(n, "equipDamageReductionPower"),
    equipWeapon: fromWeapon(n["equipWeapon"]),
    equipHasWeapon: getB(n, "equipHasWeapon"))

proc jEffect(e: Effect): JsonNode =
  %*{"id": js(e.id), "effectType": js(e.effectType),
     "subtype": js(e.subtype), "durationType": js(e.durationType),
     "durationMs": js(e.durationMs), "creator": js(e.creator),
     "spellId": js(e.spellId), "tag": js(e.tag),
     "ints": jIntArr(e.ints), "floats": jF32Arr(e.floats),
     "strings": jStrArr(e.strings), "objects": jU32Arr(e.objects),
     "iconId": js(e.iconId), "hideIcon": js(e.hideIcon),
     "vsRace": js(e.vsRace), "vsLawChaos": js(e.vsLawChaos),
     "vsGoodEvil": js(e.vsGoodEvil), "vsTrap": js(e.vsTrap),
     "links": jU32Arr(e.links), "children": jU32Arr(e.children),
     "parent": js(e.parent), "applied": js(e.applied),
     "appliedTo": js(e.appliedTo), "expireMs": js(e.expireMs),
     "nextTickMs": js(e.nextTickMs), "tickIntervalMs": js(e.tickIntervalMs),
     "tickAmount": js(e.tickAmount), "linkId": js(e.linkId),
     "seq": js(e.seq)}

proc fromF32Arr(n: JsonNode): seq[float32] =
  if n.isNil or n.kind != JArray: return @[]
  for e in n: result.add float32(e.getFloat())

proc fromEffect(n: JsonNode): Effect =
  result = Effect(id: getU32(n, "id"), effectType: getI32(n, "effectType"),
    subtype: getI32(n, "subtype"), durationType: getI32(n, "durationType"),
    durationMs: getI(n, "durationMs"), creator: getU32(n, "creator"),
    spellId: getI32(n, "spellId"), tag: getS(n, "tag"),
    ints: fromIntSeq(n["ints"]), floats: fromF32Arr(n["floats"]),
    iconId: getI32(n, "iconId"), hideIcon: getB(n, "hideIcon"),
    vsRace: getI32(n, "vsRace", -1), vsLawChaos: getI32(n, "vsLawChaos", -1),
    vsGoodEvil: getI32(n, "vsGoodEvil", -1), vsTrap: getB(n, "vsTrap"),
    parent: getU32(n, "parent"),
    applied: getB(n, "applied"), appliedTo: getU32(n, "appliedTo"),
    expireMs: getI(n, "expireMs", high(int64)),
    nextTickMs: getI(n, "nextTickMs", high(int64)),
    tickIntervalMs: getI(n, "tickIntervalMs"),
    tickAmount: getI32(n, "tickAmount"), linkId: getS(n, "linkId"),
    seq: getI(n, "seq"))
  if n.hasKey("strings") and n["strings"].kind == JArray:
    for e in n["strings"]:
      if e.kind == JString: result.strings.add e.getStr()
  if n.hasKey("objects") and n["objects"].kind == JArray:
    for e in n["objects"]:
      if e.kind == JInt: result.objects.add uint32(e.getBiggestInt())
  if n.hasKey("links") and n["links"].kind == JArray:
    for e in n["links"]:
      if e.kind == JInt: result.links.add uint32(e.getBiggestInt())
  if n.hasKey("children") and n["children"].kind == JArray:
    for e in n["children"]:
      if e.kind == JInt: result.children.add uint32(e.getBiggestInt())

proc jItemProp(p: ItemProperty): JsonNode =
  %*{"id": js(p.id), "propType": js(p.propType),
     "subtype": js(p.subtype), "costTable": js(p.costTable),
     "costTableValue": js(p.costTableValue), "param1": js(p.param1),
     "param1Value": js(p.param1Value),
     "durationType": js(p.durationType), "durationMs": js(p.durationMs),
     "expireMs": js(p.expireMs), "attachedItem": js(p.attachedItem),
     "tag": js(p.tag)}

proc fromItemProp(n: JsonNode): ItemProperty =
  ItemProperty(id: getU32(n, "id"), propType: getI32(n, "propType"),
    subtype: getI32(n, "subtype"), costTable: getI32(n, "costTable"),
    costTableValue: getI32(n, "costTableValue"),
    param1: getI32(n, "param1"), param1Value: getI32(n, "param1Value"),
    durationType: getI32(n, "durationType", -1),
    durationMs: getI(n, "durationMs"),
    expireMs: getI(n, "expireMs", high(int64)),
    attachedItem: getU32(n, "attachedItem"), tag: getS(n, "tag"))

proc jItem(s: ItemSheet): JsonNode =
  %*{"resref": js(s.resref), "baseItem": js(s.baseItem),
     "identified": js(s.identified), "stackSize": js(s.stackSize),
     "charges": js(s.charges), "droppable": js(s.droppable),
     "pickpocketable": js(s.pickpocketable), "cursed": js(s.cursed),
     "possessor": js(s.possessor), "equippedSlot": js(s.equippedSlot),
     "cost": js(s.cost), "appearance": js(s.appearance),
     "properties": jU32Arr(s.properties)}

proc fromItem(n: JsonNode): ItemSheet =
  result = ItemSheet(resref: getS(n, "resref"),
    baseItem: getI32(n, "baseItem"), identified: getB(n, "identified", true),
    stackSize: getI32(n, "stackSize", 1), charges: getI32(n, "charges"),
    droppable: getB(n, "droppable", true),
    pickpocketable: getB(n, "pickpocketable", true),
    cursed: getB(n, "cursed"), possessor: getU32(n, "possessor"),
    equippedSlot: getI32(n, "equippedSlot", -1), cost: getI32(n, "cost"),
    appearance: getI32(n, "appearance"), properties: @[])
  for e in jArr(n, "properties"):
    if e.kind == JInt: result.properties.add uint32(e.getBiggestInt())

proc jStore(s: ItemStore): JsonNode =
  %*{"gold": js(s.gold), "maxBuyPrice": js(s.maxBuyPrice),
     "identifyCost": js(s.identifyCost), "markup": js(s.markup),
     "markdown": js(s.markdown), "openFor": js(s.openFor)}

proc fromStore(n: JsonNode): ItemStore =
  ItemStore(gold: getI32(n, "gold", -1),
    maxBuyPrice: getI32(n, "maxBuyPrice", -1),
    identifyCost: getI32(n, "identifyCost", 100),
    markup: getI32(n, "markup"), markdown: getI32(n, "markdown"),
    openFor: getU32(n, "openFor"))

proc jLocation(l: Location): JsonNode =
  %*{"areaId": js(l.areaId), "x": js(l.x), "y": js(l.y), "z": js(l.z),
     "facing": js(l.facing)}

proc fromLocation(n: JsonNode): Location =
  Location(areaId: getU32(n, "areaId"), x: getF(n, "x"), y: getF(n, "y"),
           z: getF(n, "z"), facing: getF(n, "facing"))

proc jClock(c: GameClock): JsonNode =
  %*{"hoursPerDay": js(c.hoursPerDay), "daysPerMonth": js(c.daysPerMonth),
     "monthsPerYear": js(c.monthsPerYear), "dawnHour": js(c.dawnHour),
     "duskHour": js(c.duskHour), "minPerHour": js(c.minPerHour),
     "gameMs": js(c.gameMs), "simMs": js(c.simMs),
     "baseSimMs": js(c.baseSimMs), "baseGameMs": js(c.baseGameMs)}

proc fromClock(n: JsonNode): GameClock =
  GameClock(hoursPerDay: getI32(n, "hoursPerDay", 24),
    daysPerMonth: getI32(n, "daysPerMonth", 28),
    monthsPerYear: getI32(n, "monthsPerYear", 12),
    dawnHour: getI32(n, "dawnHour", 5), duskHour: getI32(n, "duskHour", 18),
    minPerHour: getI32(n, "minPerHour", 2), gameMs: getI(n, "gameMs"),
    simMs: getI(n, "simMs"), baseSimMs: getI(n, "baseSimMs"),
    baseGameMs: getI(n, "baseGameMs"))

proc jCampaign(c: CampaignStore): JsonNode =
  result = newJObject()
  var dbs = newJArray()
  if c.memory:
    for db in c.campaignDatabases:
      var rowsNode = newJArray()
      for r in c.campaignRows(db):
        rowsNode.add %*{"database": js(r.database), "name": js(r.name),
          "vtype": js(r.vtype), "intVal": js(r.intVal),
          "floatVal": js(r.floatVal), "strVal": js(r.strVal),
          "locArea": js(r.locArea), "locX": js(r.locX), "locY": js(r.locY),
          "locZ": js(r.locZ), "locFacing": js(r.locFacing)}
      dbs.add rowsNode
  result["databases"] = dbs

proc restoreCampaign(c: CampaignStore, n: JsonNode) =
  if n.isNil or not n.hasKey("databases"): return
  for rowsNode in n["databases"]:
    for r in rowsNode:
      c.campaignPutRow(CampaignRow(database: getS(r, "database"),
        name: getS(r, "name"), vtype: getI32(r, "vtype"),
        intVal: getI(r, "intVal"), floatVal: float64(getF(r, "floatVal")),
        strVal: getS(r, "strVal"),
        locArea: getU32(r, "locArea"), locX: getF(r, "locX"),
        locY: getF(r, "locY"), locZ: getF(r, "locZ"),
        locFacing: getF(r, "locFacing")))

# ---- world save/load ----

proc saveWorld*(w: World): string =
  ## Serializes the world to the newnw-save JSON document.
  let ctx = w.host.ctx
  var root = %*{"format": js(SaveFormat), "version": js(SaveVersion),
    "simMs": js(w.simMs), "round": js(w.round),
    "maxBurst": js(w.maxBurst), "rng": js(w.rng.state),
    "clock": jClock(w.clock), "nextId": js(ctx.nextId),
    "moduleId": js(ctx.moduleId), "areaId": js(ctx.areaId),
    "nextEffectId": js(ctx.nextEffectId),
    "nextEffectSeq": js(ctx.nextEffectSeq),
    "nextItemPropId": js(ctx.nextItemPropId),
    "nextLocId": js(ctx.nextLocId),
    "startLocation": jLocation(ctx.startLocation)}

  var objs = newJArray()
  for id in ctx.objects.keys.toSeq.sorted: objs.add jObject(ctx.objects[id])
  root["objects"] = objs

  var locals = newJObject()
  for id, tbl in ctx.locals:
    var m = newJObject()
    for name, v in tbl: m[name] = jLocalValue(v)
    locals[$id] = m
  root["locals"] = locals

  var chars = newJObject()
  for id, c in ctx.chars: chars[$id] = jChar(c)
  root["chars"] = chars
  var combat = newJObject()
  for id, c in ctx.combat: combat[$id] = jCombat(c)
  root["combat"] = combat
  var effects = newJObject()
  for id, e in ctx.effects: effects[$id] = jEffect(e)
  root["effects"] = effects

  var applied = newJArray()
  for target, hs in ctx.appliedEffects:
    applied.add %*{"target": js(target), "handles": jU32Arr(hs)}
  root["appliedEffects"] = applied

  var items = newJObject()
  for id, s in ctx.items: items[$id] = jItem(s)
  root["items"] = items
  var props = newJObject()
  for id, p in ctx.itemProps: props[$id] = jItemProp(p)
  root["itemProps"] = props
  var inv = newJObject()
  for id, list in ctx.inventory: inv[$id] = jU32Arr(list)
  root["inventory"] = inv
  var gold = newJObject()
  for id, g in ctx.gold: gold[$id] = js(g)
  root["gold"] = gold
  var stores = newJObject()
  for id, s in ctx.stores: stores[$id] = jStore(s)
  root["stores"] = stores
  var locs = newJObject()
  for id, l in ctx.locations: locs[$id] = jLocation(l)
  root["locations"] = locs

  # M2.8 interaction state: journal/quest states, associate limits and
  # module player-event script slots (active conversations and rests are
  # transient).
  var qlogs = newJObject()
  for id, log in w.questLogs:
    var states = newJObject()
    for plot, state in log.states: states[plot] = js(state)
    var awarded = newJArray()
    for plot in log.xpAwarded: awarded.add js(plot)
    qlogs[$id] = %*{"states": states, "xpAwarded": awarded}
  root["questLogs"] = qlogs
  root["maxHenchmen"] = js(w.maxHenchmen)
  root["moduleEvents"] = %*{
    "death": js(w.modOnPlrDeath), "dying": js(w.modOnPlrDying),
    "rest": js(w.modOnPlrRest), "respawn": js(w.modOnPlrRespawn)}

  if not w.campaignDb.isNil:
    root["campaign"] = jCampaign(w.campaignDb)
  else:
    root["campaign"] = %*{"databases": []}
  result = $root

proc loadWorld*(resolver: proc (name: string): Option[string],
                data: string, rules: Rules = nil,
                moduleTag = "module", moduleName = "Module",
                campaignPath = ""): World =
  ## Rebuilds a World from a newnw-save JSON document. Raises ValueError on
  ## malformed JSON or an unsupported format/version.
  var root: JsonNode
  try:
    root = parseJson(data)
  except CatchableError as e:
    raise newException(ValueError, "save JSON parse failed: " & e.msg)
  if getS(root, "format") != SaveFormat:
    raise newException(ValueError, "not a newnw-save document")
  if getI32(root, "version") != SaveVersion:
    raise newException(ValueError, "unsupported save version " &
      $getI32(root, "version"))
  let w = newWorld(resolver, moduleTag, moduleName, rules, campaignPath)
  let ctx = w.host.ctx
  # Clear the fresh context; keep hooks (`now`) installed by newWorld.
  ctx.objects = initTable[uint32, WorldObject]()
  ctx.locals = initTable[uint32, Table[string, VmValue]]()
  ctx.chars = initTable[uint32, Character]()
  ctx.combat = initTable[uint32, CombatState]()
  ctx.effects = initTable[uint32, Effect]()
  ctx.appliedEffects = initTable[uint32, seq[uint32]]()
  ctx.items = initTable[uint32, ItemSheet]()
  ctx.itemProps = initTable[uint32, ItemProperty]()
  ctx.inventory = initTable[uint32, seq[uint32]]()
  ctx.gold = initTable[uint32, int32]()
  ctx.stores = initTable[uint32, ItemStore]()
  ctx.locations = initTable[uint32, Location]()
  ctx.residents = initTable[uint32, seq[uint32]]()
  ctx.tags = initTable[string, seq[uint32]]()
  ctx.pcs = @[]

  for n in jArr(root, "objects"):
    let o = fromObject(n)
    if o.id != 0: ctx.objects[o.id] = o
  ctx.nextId = getU32(root, "nextId", ObjIdBase)
  ctx.moduleId = getU32(root, "moduleId")
  ctx.areaId = getU32(root, "areaId")
  ctx.nextEffectId = getU32(root, "nextEffectId", 1)
  ctx.nextEffectSeq = getI(root, "nextEffectSeq")
  ctx.nextItemPropId = getU32(root, "nextItemPropId", 1)
  ctx.nextLocId = getU32(root, "nextLocId", 1)
  if root.hasKey("startLocation") and root["startLocation"].kind == JObject:
    ctx.startLocation = fromLocation(root["startLocation"])
  ctx.areas = @[]

  # Rebuild derived indexes in creation (id) order.
  let ids = ctx.objects.keys.toSeq.sorted
  for id in ids:
    let o = ctx.objects[id]
    if o.kind == okArea: ctx.areas.add id
    if o.kind == okCreature and o.isPC: ctx.pcs.add id
    if o.areaId != 0: ctx.residents.mgetOrPut(o.areaId, @[]).add id
    if o.tag.len > 0: ctx.tags.mgetOrPut(o.tag, @[]).add id

  for key, m in jObj(root, "locals").pairs:
    var id: uint32
    try: id = uint32(parseInt(key))
    except ValueError: continue
    var tbl = initTable[string, VmValue]()
    for name, v in m.pairs: tbl[name] = fromLocalValue(v)
    ctx.locals[id] = tbl
  for key, n in jObj(root, "chars").pairs:
    try: ctx.chars[uint32(parseInt(key))] = fromChar(n)
    except CatchableError: discard
  for key, n in jObj(root, "combat").pairs:
    try: ctx.combat[uint32(parseInt(key))] = fromCombat(n)
    except ValueError: discard
  for key, n in jObj(root, "effects").pairs:
    try: ctx.effects[uint32(parseInt(key))] = fromEffect(n)
    except ValueError: discard
  for n in jArr(root, "appliedEffects"):
    var hs: seq[uint32] = @[]
    for h in jArr(n, "handles"):
      if h.kind == JInt: hs.add uint32(h.getBiggestInt())
    ctx.appliedEffects[getU32(n, "target")] = hs
  for key, n in jObj(root, "items").pairs:
    try: ctx.items[uint32(parseInt(key))] = fromItem(n)
    except ValueError: discard
  for key, n in jObj(root, "itemProps").pairs:
    try: ctx.itemProps[uint32(parseInt(key))] = fromItemProp(n)
    except ValueError: discard
  for key, n in jObj(root, "inventory").pairs:
    try:
      var list: seq[uint32] = @[]
      for e in n:
        if e.kind == JInt: list.add uint32(e.getBiggestInt())
      ctx.inventory[uint32(parseInt(key))] = list
    except ValueError: discard
  for key, n in jObj(root, "gold").pairs:
    try: ctx.gold[uint32(parseInt(key))] = int32(n.getBiggestInt())
    except ValueError: discard
  for key, n in jObj(root, "stores").pairs:
    try: ctx.stores[uint32(parseInt(key))] = fromStore(n)
    except ValueError: discard
  for key, n in jObj(root, "locations").pairs:
    try: ctx.locations[uint32(parseInt(key))] = fromLocation(n)
    except ValueError: discard

  w.clock = fromClock(root["clock"])
  w.simMs = getI(root, "simMs")
  w.round = getI(root, "round", w.simMs div RoundMs)
  w.maxBurst = int(getI(root, "maxBurst", 10_000))
  w.rng.state = getU64(root, "rng")
  w.delayed = @[]
  w.burstAt = -1
  w.haltedAt = -1
  w.burstLeft = 0
  w.hbIds = @[]
  var nextHb = high(int64)
  for id in ids:
    let o = ctx.objects[id]
    if o.onHeartbeat.len > 0:
      w.hbIds.add id
      nextHb = min(nextHb, o.nextHeartbeatMs)
  w.nextHbMs = nextHb
  if root.hasKey("questLogs") and root["questLogs"].kind == JObject:
    for key, n in root["questLogs"].pairs:
      var id: uint32
      try: id = uint32(parseInt(key))
      except ValueError: continue
      var log = QuestLog(states: initTable[string, int32](), xpAwarded: @[])
      if n.hasKey("states") and n["states"].kind == JObject:
        for plot, st in n["states"].pairs:
          if st.kind == JInt: log.states[plot] = int32(st.getBiggestInt())
      if n.hasKey("xpAwarded") and n["xpAwarded"].kind == JArray:
        for e in n["xpAwarded"]:
          if e.kind == JString: log.xpAwarded.add e.getStr()
      w.questLogs[id] = log
  w.maxHenchmen = getI32(root, "maxHenchmen", 1)
  if root.hasKey("moduleEvents") and root["moduleEvents"].kind == JObject:
    let me = root["moduleEvents"]
    w.modOnPlrDeath = getS(me, "death")
    w.modOnPlrDying = getS(me, "dying")
    w.modOnPlrRest = getS(me, "rest")
    w.modOnPlrRespawn = getS(me, "respawn")
  if not root.hasKey("campaign") or root["campaign"].isNil: return
  if campaignPath.len == 0:
    restoreCampaign(w.campaign, root["campaign"])
  result = w

# ---- character vault documents (M3.2) ----

const
  CharacterFormat* = "newnw-character"
  CharacterVersion* = 1

proc collectCharacterItemIds(w: World, pcId: uint32): seq[uint32] =
  let ctx = w.host.ctx
  var seen = initTable[uint32, bool]()
  var stack = ctx.inventory.getOrDefault(pcId, @[])
  while stack.len > 0:
    let id = stack.pop()
    if id == 0 or seen.hasKey(id) or not ctx.items.hasKey(id): continue
    seen[id] = true
    result.add id
    for child in ctx.inventory.getOrDefault(id, @[]):
      stack.add child
  result.sort()

proc jQuestLog(log: QuestLog): JsonNode =
  var states = newJObject()
  for plot, state in log.states: states[plot] = js(state)
  var awarded = newJArray()
  for plot in log.xpAwarded: awarded.add js(plot)
  %*{"states": states, "xpAwarded": awarded}

proc jLocalMap(tbl: Table[string, VmValue]): JsonNode =
  result = newJObject()
  for name, v in tbl: result[name] = jLocalValue(v)

proc saveCharacter*(w: World, pcId: uint32): string =
  ## Serializes one PC (sheet, effects, inventory/items, gold, locals, quest
  ## log, position) as a versioned `newnw-character` JSON vault document.
  let ctx = w.host.ctx
  if not ctx.objects.hasKey(pcId) or ctx.objects[pcId].kind != okCreature:
    raise newException(ValueError, "no such creature: " & $pcId)
  let pcObj = ctx.objects[pcId]
  let itemIds = collectCharacterItemIds(w, pcId)
  var areaResref = ""
  if pcObj.areaId != 0 and ctx.objects.hasKey(pcObj.areaId):
    areaResref = ctx.objects[pcObj.areaId].resref
  var root = %*{"format": js(CharacterFormat),
    "version": js(CharacterVersion), "pcId": js(pcId),
    "areaResref": js(areaResref)}
  var objs = newJArray()
  objs.add jObject(pcObj)
  for iid in itemIds:
    if ctx.objects.hasKey(iid): objs.add jObject(ctx.objects[iid])
  root["objects"] = objs
  var chars = newJObject()
  if ctx.chars.hasKey(pcId): chars[$pcId] = jChar(ctx.chars[pcId])
  root["chars"] = chars
  var combat = newJObject()
  if ctx.combat.hasKey(pcId): combat[$pcId] = jCombat(ctx.combat[pcId])
  root["combat"] = combat
  let effIds = ctx.appliedEffects.getOrDefault(pcId, @[])
  var effs = newJObject()
  for eid in effIds:
    if ctx.effects.hasKey(eid): effs[$eid] = jEffect(ctx.effects[eid])
  root["effects"] = effs
  root["appliedEffects"] = %*[{"target": js(pcId), "handles": jU32Arr(effIds)}]
  var items = newJObject()
  var props = newJObject()
  var inv = newJObject()
  var gold = newJObject()
  for iid in itemIds:
    if not ctx.items.hasKey(iid): continue
    let sh = ctx.items[iid]
    items[$iid] = jItem(sh)
    for pid in sh.properties:
      if ctx.itemProps.hasKey(pid): props[$pid] = jItemProp(ctx.itemProps[pid])
    if ctx.inventory.hasKey(iid): inv[$iid] = jU32Arr(ctx.inventory[iid])
    if ctx.gold.hasKey(iid): gold[$iid] = js(ctx.gold[iid])
  inv[$pcId] = jU32Arr(ctx.inventory.getOrDefault(pcId, @[]))
  if ctx.gold.hasKey(pcId): gold[$pcId] = js(ctx.gold[pcId])
  root["items"] = items
  root["itemProps"] = props
  root["inventory"] = inv
  root["gold"] = gold
  var locals = newJObject()
  for id in (@[pcId] & itemIds):
    if ctx.locals.hasKey(id): locals[$id] = jLocalMap(ctx.locals[id])
  root["locals"] = locals
  var locs = newJObject()
  for id in (@[pcId] & itemIds):
    if not ctx.locals.hasKey(id): continue
    for name, v in ctx.locals[id]:
      if v.kind == vkLocation and ctx.locations.hasKey(v.locVal):
        locs[$v.locVal] = jLocation(ctx.locations[v.locVal])
  root["locations"] = locs
  var qlogs = newJObject()
  if w.questLogs.hasKey(pcId): qlogs[$pcId] = jQuestLog(w.questLogs[pcId])
  root["questLogs"] = qlogs
  result = $root

proc remapLocalValue(v: VmValue; idMap: Table[uint32, uint32];
                     locMap: Table[uint32, uint32];
                     effMap: Table[uint32, uint32];
                     propMap: Table[uint32, uint32]): VmValue =
  result = v
  case v.kind
  of vkObject:
    result = vmObject(idMap.getOrDefault(v.objVal, 0'u32))
  of vkLocation:
    let nl = locMap.getOrDefault(v.locVal, 0'u32)
    result = if nl != 0: vmLocation(nl) else: vmInt(0)
  of vkEffect:
    let ne = effMap.getOrDefault(v.effectVal, 0'u32)
    result = if ne != 0: vmEffect(ne) else: vmInt(0)
  of vkItemProperty:
    let np = propMap.getOrDefault(v.ipVal, 0'u32)
    result = if np != 0: vmItemProperty(np) else: vmInt(0)
  else: discard

proc importCharacter*(w: World, data: string,
                      fallbackArea: uint32 = 0): uint32 =
  ## Spawns a PC from a `newnw-character` vault document into `w`. The PC
  ## goes to the saved area when its resref still exists in the world,
  ## otherwise to `fallbackArea` (or the module start location) at the entry
  ## point. Item/effect/location handles are remapped to fresh ids in `w`.
  ## Raises ValueError on unreadable or unsupported documents.
  var root: JsonNode
  try:
    root = parseJson(data)
  except CatchableError as e:
    raise newException(ValueError, "character JSON parse failed: " & e.msg)
  if root.kind != JObject or getS(root, "format") != CharacterFormat:
    raise newException(ValueError, "not a newnw-character document")
  if getI32(root, "version") != CharacterVersion:
    raise newException(ValueError, "unsupported character version " &
      $getI32(root, "version"))
  let ctx = w.host.ctx
  let oldPc = getU32(root, "pcId")
  var pcJson: JsonNode = nil
  for n in jArr(root, "objects"):
    if getU32(n, "id") == oldPc and parseKind(getS(n, "kind")) == okCreature:
      pcJson = n
      break
  if pcJson.isNil:
    for n in jArr(root, "objects"):
      if parseKind(getS(n, "kind")) == okCreature:
        pcJson = n
        break
  if pcJson.isNil:
    raise newException(ValueError, "character document has no creature")
  let saved = fromObject(pcJson)
  let savedOldPc = saved.id
  let savedAreaResref = getS(root, "areaResref").toLowerAscii
  var destArea = 0'u32
  var useSavedPos = false
  if savedAreaResref.len > 0:
    for aid in ctx.areas:
      if aid != 0 and ctx.objects.hasKey(aid) and
         ctx.objects[aid].resref.toLowerAscii == savedAreaResref:
        destArea = aid
        useSavedPos = true
        break
  if destArea == 0:
    if fallbackArea != 0 and ctx.objects.hasKey(fallbackArea) and
       ctx.objects[fallbackArea].kind == okArea:
      destArea = fallbackArea
    elif ctx.startLocation.areaId != 0 and
         ctx.objects.hasKey(ctx.startLocation.areaId) and
         ctx.objects[ctx.startLocation.areaId].kind == okArea:
      destArea = ctx.startLocation.areaId
    elif ctx.areas.len > 0:
      destArea = ctx.areas[0]
  if destArea == 0:
    raise newException(ValueError, "world has no area to place the character")
  var posX = saved.posX
  var posY = saved.posY
  var posZ = saved.posZ
  var facing = saved.facing
  if not useSavedPos and ctx.startLocation.areaId == destArea:
    posX = ctx.startLocation.x
    posY = ctx.startLocation.y
    posZ = ctx.startLocation.z
    facing = ctx.startLocation.facing
  let sp = w.spaces.getOrDefault(destArea)
  if sp != nil and sp.faces.len > 0:
    let snap = nearestWalkablePoint(sp, posX, posY)
    posX = snap[0]
    posY = snap[1]
    posZ = snap[2]
  let newId = ctx.addObject(okCreature, saved.tag, saved.name, saved.resref,
                            areaId = destArea, isPC = true)
  var o = saved
  o.id = newId
  o.areaId = destArea
  o.isPC = true
  o.commandable = true
  o.masterId = 0
  o.transitionTarget = 0
  o.queue = @[]
  o.posX = posX
  o.posY = posY
  o.posZ = posZ
  o.facing = facing
  o.nextHeartbeatMs = ctx.now() + RoundMs
  ctx.objects[newId] = o

  var idMap = initTable[uint32, uint32]()
  idMap[savedOldPc] = newId
  let itemDocs = jObj(root, "items")
  var itemJsonById = initTable[uint32, JsonNode]()
  for n in jArr(root, "objects"):
    let oid = getU32(n, "id")
    if oid != savedOldPc and parseKind(getS(n, "kind")) == okItem:
      itemJsonById[oid] = n
  var oldItemIds: seq[uint32] = @[]
  for key, _ in itemDocs.pairs:
    try:
      let oid = uint32(parseInt(key))
      if oid != 0 and oid notin oldItemIds: oldItemIds.add oid
    except ValueError: discard
  for oid in itemJsonById.keys:
    if oid notin oldItemIds: oldItemIds.add oid
  oldItemIds.sort()
  for oid in oldItemIds:
    var base = WorldObject(id: oid, kind: okItem)
    if itemJsonById.hasKey(oid): base = fromObject(itemJsonById[oid])
    let shOpt = if itemDocs.hasKey($oid) and itemDocs[$oid].kind == JObject:
                  some(fromItem(itemDocs[$oid])) else: none(ItemSheet)
    let resref = if shOpt.isSome: shOpt.get().resref else: base.resref
    let iid = ctx.addObject(okItem, base.tag, base.name, resref, areaId = 0)
    var io = base
    io.id = iid
    io.areaId = 0
    io.masterId = 0
    io.queue = @[]
    io.nextHeartbeatMs = ctx.now() + RoundMs
    ctx.objects[iid] = io
    idMap[oid] = iid
    if shOpt.isSome: ctx.items[iid] = shOpt.get()

  let propDocs = jObj(root, "itemProps")
  var propMap = initTable[uint32, uint32]()
  for key, _ in itemDocs.pairs:
    var oid: uint32
    try: oid = uint32(parseInt(key))
    except ValueError: continue
    if not idMap.hasKey(oid) or not ctx.items.hasKey(idMap[oid]): continue
    let newItem = idMap[oid]
    var sh = ctx.items[newItem]
    sh.possessor = if sh.possessor != 0:
                     idMap.getOrDefault(sh.possessor, 0'u32) else: 0'u32
    var newProps: seq[uint32] = @[]
    for ph in sh.properties:
      if not propDocs.hasKey($ph) or propDocs[$ph].kind != JObject: continue
      var p = fromItemProp(propDocs[$ph])
      let newPh = ctx.nextItemPropId
      inc ctx.nextItemPropId
      p.id = newPh
      p.attachedItem = newItem
      if p.expireMs != high(int64) and p.expireMs < ctx.now():
        p.expireMs = ctx.now()
      ctx.itemProps[newPh] = p
      propMap[ph] = newPh
      newProps.add newPh
    sh.properties = newProps
    ctx.items[newItem] = sh

  let invDocs = jObj(root, "inventory")
  var pcInv: seq[uint32] = @[]
  for e in jArr(invDocs, $savedOldPc):
    if e.kind == JInt:
      let old = uint32(e.getBiggestInt())
      if idMap.hasKey(old): pcInv.add idMap[old]
  ctx.inventory[newId] = pcInv
  for key, arr in invDocs.pairs:
    var oid: uint32
    try: oid = uint32(parseInt(key))
    except ValueError: continue
    if oid == savedOldPc or not idMap.hasKey(oid): continue
    var list: seq[uint32] = @[]
    for e in arr:
      if e.kind == JInt:
        let old = uint32(e.getBiggestInt())
        if idMap.hasKey(old): list.add idMap[old]
    ctx.inventory[idMap[oid]] = list

  let goldDocs = jObj(root, "gold")
  if goldDocs.hasKey($savedOldPc) and goldDocs[$savedOldPc].kind == JInt:
    ctx.gold[newId] = int32(goldDocs[$savedOldPc].getBiggestInt())
  for key, g in goldDocs.pairs:
    var oid: uint32
    try: oid = uint32(parseInt(key))
    except ValueError: continue
    if oid != savedOldPc and idMap.hasKey(oid) and g.kind == JInt:
      ctx.gold[idMap[oid]] = int32(g.getBiggestInt())

  let charDocs = jObj(root, "chars")
  if charDocs.hasKey($savedOldPc) and charDocs[$savedOldPc].kind == JObject:
    ctx.chars[newId] = fromChar(charDocs[$savedOldPc])
  else:
    ctx.chars[newId] = Character(race: 0, sizeCategory: 3,
      baseSkills: initTable[int32, int32](),
      effectSkills: initTable[int32, int32](),
      itemSkills: initTable[int32, int32](), maxHp: 10, currentHp: 10)
  let ch = ctx.chars[newId]
  let combatDocs = jObj(root, "combat")
  if combatDocs.hasKey($savedOldPc) and combatDocs[$savedOldPc].kind == JObject:
    var st = fromCombat(combatDocs[$savedOldPc])
    st.inCombat = false
    st.attackTarget = 0
    st.attemptedTarget = 0
    st.lastAttacker = 0
    st.lastDamager = 0
    st.nextAttackMs = high(int64)
    st.hp = ch.currentHp
    st.maxHp = ch.maxHp
    st.dead = ch.currentHp <= 0
    ctx.combat[newId] = st
  else:
    ctx.stateFor(newId).hp = ch.currentHp
    ctx.stateFor(newId).maxHp = ch.maxHp
    ctx.stateFor(newId).dead = ch.currentHp <= 0

  let effDocs = jObj(root, "effects")
  var effMap = initTable[uint32, uint32]()
  var newEffIds: seq[uint32] = @[]
  var appliedOld: seq[uint32] = @[]
  for ae in jArr(root, "appliedEffects"):
    if getU32(ae, "target") == savedOldPc:
      for h in jArr(ae, "handles"):
        if h.kind == JInt: appliedOld.add uint32(h.getBiggestInt())
  for oldEid in appliedOld:
    if not effDocs.hasKey($oldEid) or effDocs[$oldEid].kind != JObject: continue
    var eff = fromEffect(effDocs[$oldEid])
    let newEid = ctx.nextEffectId
    inc ctx.nextEffectId
    eff.id = newEid
    eff.creator = if eff.creator == savedOldPc: newId
                  else: idMap.getOrDefault(eff.creator, 0'u32)
    eff.appliedTo = if eff.appliedTo == savedOldPc: newId
                    else: idMap.getOrDefault(eff.appliedTo, 0'u32)
    effMap[oldEid] = newEid
    newEffIds.add newEid
    ctx.effects[newEid] = eff
  for oldEid, newEid in effMap.pairs:
    var eff = ctx.effects[newEid]
    if eff.parent != 0: eff.parent = effMap.getOrDefault(eff.parent, 0'u32)
    var nl: seq[uint32] = @[]
    for x in eff.links:
      if effMap.hasKey(x): nl.add effMap[x]
    eff.links = nl
    var nc: seq[uint32] = @[]
    for x in eff.children:
      if effMap.hasKey(x): nc.add effMap[x]
    eff.children = nc
    var no: seq[uint32] = @[]
    for x in eff.objects:
      let m = idMap.getOrDefault(x, 0'u32)
      if m != 0: no.add m
    eff.objects = no
    ctx.effects[newEid] = eff
  if newEffIds.len > 0: ctx.appliedEffects[newId] = newEffIds

  var locMap = initTable[uint32, uint32]()
  let locDocs = jObj(root, "locations")
  for key, n in locDocs.pairs:
    var oldL: uint32
    try: oldL = uint32(parseInt(key))
    except ValueError: continue
    if n.kind != JObject: continue
    var loc = fromLocation(n)
    if loc.areaId == 0 or not ctx.objects.hasKey(loc.areaId) or
       ctx.objects[loc.areaId].kind != okArea:
      loc.areaId = destArea
    locMap[oldL] = ctx.newLocationHandle(loc)
  let localDocs = jObj(root, "locals")
  for key, m in localDocs.pairs:
    var oldOid: uint32
    try: oldOid = uint32(parseInt(key))
    except ValueError: continue
    if not idMap.hasKey(oldOid) or m.kind != JObject: continue
    var tbl = initTable[string, VmValue]()
    for name, v in m.pairs:
      let lv = remapLocalValue(fromLocalValue(v), idMap, locMap, effMap, propMap)
      tbl[name] = lv
    ctx.locals[idMap[oldOid]] = tbl

  let qlogs = jObj(root, "questLogs")
  if qlogs.hasKey($savedOldPc) and qlogs[$savedOldPc].kind == JObject:
    let n = qlogs[$savedOldPc]
    var log = QuestLog(states: initTable[string, int32](), xpAwarded: @[])
    if n.hasKey("states") and n["states"].kind == JObject:
      for plot, st in n["states"].pairs:
        if st.kind == JInt: log.states[plot] = int32(st.getBiggestInt())
    if n.hasKey("xpAwarded") and n["xpAwarded"].kind == JArray:
      for e in n["xpAwarded"]:
        if e.kind == JString: log.xpAwarded.add e.getStr()
    w.questLogs[newId] = log

  recomputeEquipment(ctx, newId, w.rules)
  recomputeEffects(ctx, newId)
  result = newId

# ---- BIC import ----

proc locText(s: GffCExoLocString): string =
  if s.isNil or s.entries.isNil: "" else: s.entries.getOrDefault(0, "")

proc gffAnyInt(s: GffStruct, label: string, default: int32 = 0): int32 =
  if s.hasField(label, GffDword): return int32(s[label, GffDword])
  if s.hasField(label, GffWord): return int32(s[label, GffWord])
  if s.hasField(label, GffByte): return int32(s[label, GffByte])
  if s.hasField(label, GffInt): return s[label, GffInt]
  if s.hasField(label, GffShort): return int32(s[label, GffShort])
  default

proc gffAnyBool(s: GffStruct, label: string, default = false): bool =
  if s.hasField(label, GffByte): return s[label, GffByte] != 0
  if s.hasField(label, GffWord): return s[label, GffWord] != 0
  if s.hasField(label, GffDword): return s[label, GffDword] != 0
  if s.hasField(label, GffInt): return s[label, GffInt] != 0
  default

proc bicItemFromStruct(w: World, s: GffStruct, ownerId: uint32,
                       slot: int32 = -1): uint32 =
  let ctx = w.host.ctx
  let baseItem = gffAnyInt(s, "BaseItem", -1)
  let resref = $s.getOrDefault("TemplateResRef", GffResRef(""))
  let tag = s.getOrDefault("Tag", "")
  let name = locText(s.getOrDefault("LocalizedName", newCExoLocString()))
  let stackSize = max(1'i32, gffAnyInt(s, "StackSize", 1))
  let id = newItem(ctx, baseItem, resref, tag, name, stackSize,
                   gffAnyBool(s, "Identified", true))
  var sheet = ctx.items[id]
  sheet.charges = max(0'i32, gffAnyInt(s, "Charges", 0))
  sheet.droppable = gffAnyBool(s, "Dropable", true)
  sheet.pickpocketable = gffAnyBool(s, "Pickpocketable", true)
  sheet.cursed = if s.hasField("Cursed", GffByte):
                   s["Cursed", GffByte] != 0
                 else: gffAnyBool(s, "ItemCursed", false)
  sheet.cost = max(0'i32, gffAnyInt(s, "Cost", 0))
  ctx.items[id] = sheet
  if s.hasField("PropertiesList", GffList):
    for ps in s["PropertiesList", GffList]:
      let propType = gffAnyInt(ps, "PropertyName", -1)
      if propType < 0: continue
      let h = createProperty(ctx, propType,
        subtype = gffAnyInt(ps, "Subtype", 0),
        costTable = gffAnyInt(ps, "CostTable", 0),
        costTableValue = gffAnyInt(ps, "CostTableValue", 0),
        param1 = gffAnyInt(ps, "Param1", 0),
        param1Value = gffAnyInt(ps, "Param1Value", 0))
      discard addItemProperty(ctx, id, h, 2)
  if not addItemToInventory(ctx, id, ownerId):
    discard destroyObject(ctx, id)
    return 0
  if slot >= 0:
    discard equipItem(ctx, id, int(slot), w.rules)
    # Equipped items are always in inventory even if slot validation fails.
    if ctx.items[id].equippedSlot < 0:
      discard equipItem(ctx, id, int(slot), nil)
  id

proc importBic*(w: World, data: string, areaId: uint32 = 0): uint32 =
  ## Imports a `.bic` GFF character into `w` as a PC creature object with a
  ## character sheet, feats/skills, scripts, gold and items (inventory +
  ## equipped slots). Returns the new object id, or 0 on unreadable data.
  var root: GffRoot
  try:
    root = readGffRoot(newStringStream(data), lazyLoad = false)
  except CatchableError:
    return 0
  if root.isNil: return 0
  let ctx = w.host.ctx
  let first = locText(root.getOrDefault("FirstName", newCExoLocString()))
  let last = locText(root.getOrDefault("LastName", newCExoLocString()))
  var name = (first & " " & last).strip
  if name.len == 0: name = root.getOrDefault("Tag", "")
  let resref = $root.getOrDefault("TemplateResRef", GffResRef(""))
  let tag = root.getOrDefault("Tag", "")
  let id = ctx.addObject(okCreature, tag, name, resref, areaId = areaId,
                         isPC = gffAnyInt(root, "IsPC", 1) != 0)
  if id == 0: return 0
  var o = ctx.objects[id]
  o.isPC = true
  o.onHeartbeat = $root.getOrDefault("ScriptHeartbeat", GffResRef(""))
  o.onAttacked = $root.getOrDefault("ScriptAttacked", GffResRef(""))
  o.onDamaged = $root.getOrDefault("ScriptDamaged", GffResRef(""))
  o.onDeath = $root.getOrDefault("ScriptDeath", GffResRef(""))
  o.onUserDefined = $root.getOrDefault("ScriptUserDefine", GffResRef(""))
  o.posX = root.getOrDefault("XPosition", GffFloat(0.0))
  o.posY = root.getOrDefault("YPosition", GffFloat(0.0))
  o.posZ = root.getOrDefault("ZPosition", GffFloat(0.0))
  o.facing = root.getOrDefault("XOrientation", GffFloat(0.0))
  ctx.objects[id] = o

  var c = Character(race: gffAnyInt(root, "Race", 0),
    subRace: root.getOrDefault("Subrace", ""),
    gender: gffAnyInt(root, "Gender", 0),
    xp: gffAnyInt(root, "Experience", 0),
    currentHp: gffAnyInt(root, "CurrentHitPoints", 0),
    maxHp: gffAnyInt(root, "MaxHitPoints", 0),
    baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](),
    itemSkills: initTable[int32, int32](),
    feats: @[], classes: @[],
    sizeCategory: gffAnyInt(root, "CreatureSize", 3))
  c.alignment = [gffAnyInt(root, "GoodEvil", 50),
                 gffAnyInt(root, "LawfulChaotic", 50)]
  c.baseAbilities = [gffAnyInt(root, "Str", 10), gffAnyInt(root, "Dex", 10),
                     gffAnyInt(root, "Con", 10), gffAnyInt(root, "Int", 10),
                     gffAnyInt(root, "Wis", 10), gffAnyInt(root, "Cha", 10)]
  if root.hasField("ClassList", GffList):
    for cs in root["ClassList", GffList]:
      c.classes.add ClassLevel(classId: gffAnyInt(cs, "Class", 0),
                               level: gffAnyInt(cs, "ClassLevel", 1))
  if root.hasField("FeatList", GffList):
    for fs in root["FeatList", GffList]:
      c.feats.add gffAnyInt(fs, "Feat", 0)
  if root.hasField("SkillList", GffList):
    var idx = 0'i32
    for ss in root["SkillList", GffList]:
      let rank = gffAnyInt(ss, "Rank", 0)
      if rank > 0: c.baseSkills[idx] = rank
      inc idx
  ctx.chars[id] = c
  ctx.gold[id] = max(0'i32, gffAnyInt(root, "Gold", 0))

  if root.hasField("ItemList", GffList):
    for its in root["ItemList", GffList]:
      discard bicItemFromStruct(w, its, id)
  if root.hasField("Equip_ItemList", GffList):
    for its in root["Equip_ItemList", GffList]:
      discard bicItemFromStruct(w, its, id, its.id)
  result = id

proc importBicInto*(w: World, data: string, areaId: uint32 = 0): uint32 =
  ## Alias kept for callers that read "importBicInto".
  importBic(w, data, areaId)
