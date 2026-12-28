## Items, inventory, equipment, item properties, stores and gold (M2.5).
## Item data follows the NWN model: base items come from `baseitems.2da`,
## templates are `.uti` GFF objects, and itemproperties are the six-field
## NWScript property struct (type/subtype/costTable/costTableValue/param1/
## param1Value). newnw-defined semantics are documented in `formats/items.md`.
##
## Script-visible values (`itemproperty`, ENGINE_STRUCTURE_4) are uint32
## handles into `EngineCtx.itemProps`. Items and properties are plain value
## data (no closures) so M2.6 save/load can serialize them directly.

import std/[algorithm, options, strutils, streams, tables]

import neverwinter/[gff, twoda]
import newnw/[natives, nwvm, rules, combat]

const
  # DURATION_TYPE_* (shared with effects; repeated to avoid a cycle).
  IpInstant* = 0
  IpTemporary* = 1
  IpPermanent* = 2

  # ITEM_PROPERTY_* ids implemented by the item-property constructors and
  # consumed by the equipment stat aggregate.
  ItemPropAbilityBonus* = 0
  ItemPropAcBonus* = 1
  ItemPropAcBonusVsAlign* = 2
  ItemPropAcBonusVsDmgType* = 3
  ItemPropAcBonusVsRace* = 4
  ItemPropAcBonusVsSAlign* = 5
  ItemPropEnhancementBonus* = 6
  ItemPropEnhancementBonusVsAlign* = 7
  ItemPropEnhancementBonusVsRace* = 8
  ItemPropEnhancementBonusVsSAlign* = 9
  ItemPropEnhancementPenalty* = 10
  ItemPropWeightReduction* = 11
  ItemPropBonusFeat* = 12
  ItemPropBonusSpellSlot* = 13
  ItemPropCastSpell* = 15
  ItemPropDamageBonus* = 16
  ItemPropDamageBonusVsAlign* = 17
  ItemPropDamageBonusVsRace* = 18
  ItemPropDamageBonusVsSAlign* = 19
  ItemPropDamageImmunity* = 20
  ItemPropDamagePenalty* = 21
  ItemPropDamageReduction* = 22
  ItemPropDamageResistance* = 23
  ItemPropDamageVulnerability* = 24
  ItemPropDarkvision* = 26
  ItemPropDecreaseAbility* = 27
  ItemPropDecreaseAc* = 28
  ItemPropDecreaseSkill* = 29
  ItemPropContainerReducedWeight* = 32
  ItemPropExtraMeleeDamageType* = 33
  ItemPropExtraRangedDamageType* = 34
  ItemPropHaste* = 35
  ItemPropHolyAvenger* = 36
  ItemPropImmunityMisc* = 37
  ItemPropImprovedEvasion* = 38
  ItemPropSpellResistance* = 39
  ItemPropSavingThrowBonus* = 40
  ItemPropSavingThrowBonusSpecific* = 41
  ItemPropKeen* = 43
  ItemPropLight* = 44
  ItemPropMighty* = 45
  ItemPropMindBlank* = 46
  ItemPropNoDamage* = 47
  ItemPropOnHitProperties* = 48
  ItemPropDecreasedSavingThrows* = 49
  ItemPropDecreasedSavingThrowsSpecific* = 50
  ItemPropRegeneration* = 51
  ItemPropSkillBonus* = 52
  ItemPropImmunitySpecificSpell* = 53
  ItemPropImmunitySpellSchool* = 54
  ItemPropThievesTools* = 55
  ItemPropAttackBonus* = 56
  ItemPropAttackBonusVsAlign* = 57
  ItemPropAttackBonusVsRace* = 58
  ItemPropAttackBonusVsSAlign* = 59
  ItemPropAttackPenalty* = 60
  ItemPropUnlimitedAmmunition* = 61
  ItemPropLimitUseByAlign* = 62
  ItemPropLimitUseByClass* = 63
  ItemPropLimitUseByRace* = 64
  ItemPropLimitUseBySAlign* = 65
  ItemPropVampiricRegeneration* = 67
  ItemPropTrap* = 70
  ItemPropTrueSeeing* = 71
  ItemPropOnMonsterHit* = 72
  ItemPropTurnResistance* = 73
  ItemPropMassiveCritical* = 74
  ItemPropFreedomOfMovement* = 75
  ItemPropMonsterDamage* = 77
  ItemPropImmunitySpellsByLevel* = 78
  ItemPropSpecialWalk* = 79
  ItemPropHealersKit* = 80
  ItemPropWeightIncrease* = 81
  ItemPropOnHitCastSpell* = 82
  ItemPropVisualEffect* = 83
  ItemPropArcaneSpellFailure* = 84
  ItemPropCustom* = 87

  # IP_CONST_SAVEBASETYPE_* (subtype of saving-throw properties).
  SaveBaseFortitude* = 1
  SaveBaseWill* = 2
  SaveBaseReflex* = 3

  # IP_CONST_DAMAGETYPE_*: item-property constants use the same bit values
  # as DAMAGE_TYPE_* (1 bludgeoning, 2 piercing, 4 slashing, 8 magical...).

  # IP_CONST_IMMUNITYMISC_* -> engine IMMUNITY_TYPE_* bits.
  MiscBackstab = 0
  MiscLevelAbilityDrain = 1
  MiscMindSpells = 2
  MiscPoison = 3
  MiscDisease = 4
  MiscFear = 5
  MiscKnockdown = 6
  MiscParalysis = 7
  MiscCriticalHits = 8
  MiscDeathMagic = 9

type
  ResourceLookup* = proc (resref, ext: string): Option[string]

# ---- baseitems.2da helpers ----

proc parseCell(s: string, default: int32): int32 =
  let v = s.strip
  if v.len == 0 or v.contains('*'): return default
  try: int32(parseInt(v))
  except ValueError: default

proc parseHexCell(s: string): int32 =
  let v = s.strip
  if v.len == 0 or v.contains('*'): return 0
  try: int32(parseHexInt(v))
  except ValueError: 0

proc baseRow(rules: Rules, baseItem: int32): Option[(TwoDA, int)] =
  if rules == nil or baseItem < 0: return none((TwoDA, int))
  let tOpt = rules.sheet("baseitems")
  if tOpt.isNone or int(baseItem) >= tOpt.get().len:
    return none((TwoDA, int))
  some((tOpt.get(), int(baseItem)))

proc baseItemAc*(rules: Rules, baseItem: int32): int32 =
  let row = baseRow(rules, baseItem)
  if row.isNone: return 0
  let (t, r) = row.get()
  max(0'i32, parseCell(t[r, "BaseAC", ""], 0))

proc baseItemCost*(rules: Rules, baseItem: int32): int32 =
  let row = baseRow(rules, baseItem)
  if row.isNone: return 0
  let (t, r) = row.get()
  max(0'i32, parseCell(t[r, "BaseCost", ""], 0))

proc baseItemWeightTenths*(rules: Rules, baseItem: int32): int32 =
  let row = baseRow(rules, baseItem)
  if row.isNone: return 0
  let (t, r) = row.get()
  max(0'i32, parseCell(t[r, "TenthLBS", ""], 0))

proc baseItemMaxStack*(rules: Rules, baseItem: int32): int32 =
  let row = baseRow(rules, baseItem)
  if row.isNone: return 1
  let (t, r) = row.get()
  let stacking = parseCell(t[r, "Stacking", ""], 1)
  max(1'i32, stacking)

proc baseItemEquipMask*(rules: Rules, baseItem: int32): int32 =
  ## `EquipableSlots` bitmask: bit N = INVENTORY_SLOT_N equipable. -1 when
  ## the table has no such cell (equipment validation then allows any slot).
  let row = baseRow(rules, baseItem)
  if row.isNone: return 0
  let (t, r) = row.get()
  let cell = t[r, "EquipableSlots", ""].strip
  if cell.len == 0 or cell.contains('*'): return -1
  parseHexCell(cell)

proc baseItemHasAcSlot(rules: Rules, baseItem: int32, slot: int): bool =
  ## Armour/shield base AC only applies in chest or hand slots.
  slot in [InvSlotChest, InvSlotLeftHand, InvSlotRightHand] and
    baseItemAc(rules, baseItem) > 0

# ---- item objects ----

proc ensureSheet(ctx: EngineCtx, itemId: uint32): ItemSheet =
  if ctx.items.hasKey(itemId): return ctx.items[itemId]
  let o = ctx.getObj(itemId)
  result = ItemSheet(resref: o.resref, baseItem: -1, identified: true,
                     stackSize: 1, charges: 0, droppable: true,
                     pickpocketable: true, cursed: false, possessor: 0,
                     equippedSlot: -1, cost: 0, appearance: 0,
                     properties: @[])

proc itemSheet*(ctx: EngineCtx, itemId: uint32): Option[ItemSheet] =
  if ctx.objects.hasKey(itemId) and ctx.objects[itemId].kind == okItem:
    some(ensureSheet(ctx, itemId))
  else:
    none(ItemSheet)

proc writeSheet(ctx: EngineCtx, itemId: uint32, sheet: ItemSheet) =
  ctx.items[itemId] = sheet

proc newItem*(ctx: EngineCtx, baseItem: int32, resref = "", tag = "",
              name = "", stackSize: int32 = 1,
              identified = true): uint32 =
  ## Creates an item object with an item sheet (no possessor). Stack size is
  ## clamped to at least 1; callers clamp to the base item maximum.
  let id = ctx.addObject(okItem, tag, name, resref)
  ctx.items[id] = ItemSheet(resref: resref, baseItem: baseItem,
                            identified: identified,
                            stackSize: max(1'i32, stackSize), charges: 0,
                            droppable: true, pickpocketable: true,
                            cursed: false, possessor: 0, equippedSlot: -1,
                            cost: 0, appearance: 0, properties: @[])
  id

proc nextItemPropId(ctx: EngineCtx): uint32 =
  result = ctx.nextItemPropId
  inc ctx.nextItemPropId

proc createProperty*(ctx: EngineCtx, propType: int32,
                     subtype: int32 = 0, costTable: int32 = 0,
                     costTableValue: int32 = 0, param1: int32 = 0,
                     param1Value: int32 = 0): uint32 =
  ## Creates an unattached itemproperty template handle.
  let h = ctx.nextItemPropId
  inc ctx.nextItemPropId
  ctx.itemProps[h] = ItemProperty(id: h, propType: propType, subtype: subtype,
                                  costTable: costTable,
                                  costTableValue: costTableValue,
                                  param1: param1, param1Value: param1Value,
                                  durationType: -1, durationMs: 0,
                                  expireMs: high(int64), attachedItem: 0,
                                  tag: "")
  h

proc addItemProperty*(ctx: EngineCtx, itemId, handle: uint32,
                      durationType: int32, durationMs: int64 = 0,
                      nowMs: int64 = 0): uint32 =
  ## Attaches an itemproperty to an item. An unattached handle is bound in
  ## place; an already-attached handle is copied to a fresh handle (so one
  ## template can be applied to many items). Instant properties are stored
  ## with no expiry. Returns the attached handle or 0 on failure.
  if not ctx.items.hasKey(itemId) or not ctx.itemProps.hasKey(handle):
    return 0
  if ctx.objects.getOrDefault(itemId).kind != okItem: return 0
  let tpl = ctx.itemProps[handle]
  var p: ItemProperty
  if tpl.attachedItem == 0:
    p = tpl
  else:
    p = tpl
    p.id = ctx.nextItemPropId
    inc ctx.nextItemPropId
  p.attachedItem = itemId
  p.durationType = durationType
  p.durationMs = max(0'i64, durationMs)
  if durationType == IpTemporary and durationMs > 0:
    p.expireMs = nowMs + durationMs
  else:
    p.expireMs = high(int64)
  ctx.itemProps[p.id] = p
  var sheet = ensureSheet(ctx, itemId)
  sheet.properties.add p.id
  writeSheet(ctx, itemId, sheet)
  if sheet.possessor != 0 and not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, sheet.possessor)
  p.id

proc removeItemProperty*(ctx: EngineCtx, itemId, handle: uint32): bool =
  ## Detaches and deletes a property from an item. False when the handle sits
  ## on a different item or is not attached to this item.
  if not ctx.items.hasKey(itemId) or not ctx.itemProps.hasKey(handle):
    return false
  if ctx.itemProps[handle].attachedItem != itemId: return false
  var sheet = ctx.items[itemId]
  let idx = sheet.properties.find(handle)
  if idx < 0: return false
  sheet.properties.delete(idx)
  ctx.itemProps.del handle
  ctx.itemProps.del(handle) # no-op guard for repeated delete
  writeSheet(ctx, itemId, sheet)
  if sheet.possessor != 0 and not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, sheet.possessor)
  true

# ---- inventory and equipment ----

proc propertyDamageValue*(v: int32): int32 =
  ## Deterministic flat equivalent for IP_CONST_DAMAGEBONUS_* values: 1..5
  ## and 16..20 are flat bonuses; 6..15 are dice (mapped to their floor
  ## average: 1d4=2, 1d6=3, 1d8=4, 1d10=5, 2d6=7, 2d8=9, 2d4=5, 2d10=11,
  ## 1d12=6, 2d12=13).
  case v
  of 1..5: v
  of 6: 2
  of 7: 3
  of 8: 4
  of 9: 5
  of 10: 7
  of 11: 9
  of 12: 5
  of 13: 11
  of 14: 6
  of 15: 13
  of 16..20: v - 10
  else: 0

proc recomputeEquipment*(ctx: EngineCtx, targetId: uint32,
                         rules: Rules = nil) =
  ## Rebuilds all equipment-derived stat bonuses on a creature from the
  ## items it has equipped (idempotent; called after any equip/unequip,
  ## property change or item destruction).
  if not ctx.objects.hasKey(targetId): return
  var st = ctx.stateFor(targetId)
  st.equipAc = 0
  st.equipAttack = 0
  st.equipDamage = 0
  st.equipFort = 0
  st.equipReflex = 0
  st.equipWill = 0
  st.equipImmunityMask = 0'u64
  st.equipDamageReduction = 0
  st.equipDamageReductionPower = 0
  st.equipDamageImmunity = initTable[int32, int32]()
  st.equipResistance = initTable[int32, int32]()
  st.equipWeapon = WeaponProfile()
  st.equipHasWeapon = false
  var itemAbility: array[6, int32]
  var itemSkills = initTable[int32, int32]()
  var itemFeats: seq[int32] = @[]
  let equipped = ctx.inventory.getOrDefault(targetId, @[])
  for slot in 0 ..< NumInventorySlots:
    var itemId = 0'u32
    for cand in equipped:
      if ctx.items.hasKey(cand) and ctx.items[cand].possessor == targetId and
         ctx.items[cand].equippedSlot == slot and
         ctx.objects.hasKey(cand) and ctx.objects[cand].kind == okItem:
        itemId = cand
        break
    if itemId == 0: continue
    let sheet = ensureSheet(ctx, itemId)
    var weapon: WeaponProfile
    var isWeapon = false
    if rules != nil:
      let acBase = baseItemAc(rules, sheet.baseItem)
      if acBase > 0 and slot in [InvSlotChest, InvSlotLeftHand,
                                 InvSlotRightHand]:
        st.equipAc += acBase
      if slot in [InvSlotRightHand, InvSlotLeftHand]:
        let wOpt = weaponFromBaseItem(rules, sheet.baseItem)
        if wOpt.isSome:
          if (not isWeapon) or slot == InvSlotRightHand:
            weapon = wOpt.get()
            isWeapon = true
    let weaponSlot = slot in [InvSlotRightHand, InvSlotLeftHand] and isWeapon
    for h in sheet.properties:
      if not ctx.itemProps.hasKey(h): continue
      let p = ctx.itemProps[h]
      let v = p.costTableValue
      case p.propType
      of ItemPropAbilityBonus:
        if p.subtype >= 0 and p.subtype < 6: itemAbility[p.subtype] += v
      of ItemPropDecreaseAbility:
        if p.subtype >= 0 and p.subtype < 6: itemAbility[p.subtype] -= v
      of ItemPropAcBonus:
        st.equipAc += v
      of ItemPropDecreaseAc:
        st.equipAc -= v
      of ItemPropEnhancementBonus:
        if weaponSlot:
          weapon.attackBonus += v
          weapon.enhancement = max(weapon.enhancement, v)
          st.equipDamage += v
        else:
          st.equipAc += v
      of ItemPropEnhancementPenalty:
        if weaponSlot:
          weapon.attackBonus -= v
          weapon.enhancement = max(0'i32, weapon.enhancement - v)
          st.equipDamage -= v
        else:
          st.equipAc -= v
      of ItemPropAttackBonus:
        st.equipAttack += v
      of ItemPropAttackPenalty:
        st.equipAttack -= v
      of ItemPropDamageBonus:
        st.equipDamage += propertyDamageValue(v)
      of ItemPropDamagePenalty:
        st.equipDamage -= v
      of ItemPropSkillBonus:
        itemSkills[p.subtype] = itemSkills.getOrDefault(p.subtype, 0) + v
      of ItemPropDecreaseSkill:
        itemSkills[p.subtype] = itemSkills.getOrDefault(p.subtype, 0) - v
      of ItemPropSavingThrowBonus, ItemPropSavingThrowBonusSpecific:
        case p.subtype
        of SaveBaseFortitude: st.equipFort += v
        of SaveBaseWill: st.equipWill += v
        of SaveBaseReflex: st.equipReflex += v
        else: discard
      of ItemPropDecreasedSavingThrows,
         ItemPropDecreasedSavingThrowsSpecific:
        case p.subtype
        of SaveBaseFortitude: st.equipFort -= v
        of SaveBaseWill: st.equipWill -= v
        of SaveBaseReflex: st.equipReflex -= v
        else: discard
      of ItemPropDamageResistance:
        st.equipResistance[p.subtype] =
          max(st.equipResistance.getOrDefault(p.subtype, 0), v)
      of ItemPropDamageImmunity:
        let pct = clamp(st.equipDamageImmunity.getOrDefault(p.subtype, 0) + v,
                        0, 100)
        if pct > 0: st.equipDamageImmunity[p.subtype] = pct
      of ItemPropDamageReduction:
        # subtype = enhancement (power), costTableValue = soak amount.
        if v > st.equipDamageReduction or
           (v == st.equipDamageReduction and
            p.subtype > st.equipDamageReductionPower):
          st.equipDamageReduction = v
          st.equipDamageReductionPower = p.subtype
      of ItemPropBonusFeat:
        itemFeats.add v
      of ItemPropHaste:
        if weaponSlot:
          weapon.attackBonus += 1
          st.equipAc += 1
      of ItemPropKeen:
        if weaponSlot:
          weapon.critRange = max(weapon.critRange, 2)
      of ItemPropImmunityMisc:
        let bit = case p.subtype
          of MiscMindSpells: ImmunityTypeMindSpells
          of MiscPoison: ImmunityTypePoison
          of MiscDisease: ImmunityTypeDisease
          of MiscFear: ImmunityTypeFear
          of MiscParalysis: ImmunityTypeParalysis
          of MiscCriticalHits: ImmunityTypeCriticalHit
          of MiscDeathMagic: ImmunityTypeDeath
          else: -1
        if bit > 0:
          st.equipImmunityMask = st.equipImmunityMask or (1'u64 shl bit)
      else:
        discard
    if isWeapon and weaponSlot and slot == InvSlotRightHand:
      st.equipWeapon = weapon
      st.equipHasWeapon = true
    elif isWeapon and weaponSlot and slot == InvSlotLeftHand and
         not st.equipHasWeapon:
      st.equipWeapon = weapon
      st.equipHasWeapon = true
  ctx.combat[targetId] = st
  if ctx.chars.hasKey(targetId):
    var ch = ctx.chars[targetId]
    ch.itemAbility = itemAbility
    ch.itemSkills = itemSkills
    ch.itemFeats = itemFeats
    ctx.chars[targetId] = ch

proc getItemInSlot*(ctx: EngineCtx, creatureId: uint32, slot: int): uint32 =
  if slot < 0 or slot >= NumInventorySlots: return 0
  if not ctx.inventory.hasKey(creatureId): return 0
  for itemId in ctx.inventory[creatureId]:
    if ctx.items.hasKey(itemId) and ctx.items[itemId].possessor == creatureId and
       ctx.items[itemId].equippedSlot == slot and ctx.objects.hasKey(itemId):
      return itemId
  0

proc addItemToInventory*(ctx: EngineCtx, itemId, targetId: uint32): bool =
  ## Moves an item into a target's inventory (detaching it from any previous
  ## possessor and unequipping it). The target must accept inventory
  ## (creature, placeable or item container).
  if not ctx.objects.hasKey(itemId) or
     ctx.objects[itemId].kind != okItem: return false
  if not ctx.objects.hasKey(targetId): return false
  if ctx.objects[targetId].kind notin [okCreature, okPlaceable, okItem]:
    return false
  var sheet = ensureSheet(ctx, itemId)
  let old = sheet.possessor
  if old != 0 and ctx.inventory.hasKey(old):
    let idx = ctx.inventory[old].find(itemId)
    if idx >= 0: ctx.inventory[old].delete(idx)
  sheet.possessor = targetId
  sheet.equippedSlot = -1
  writeSheet(ctx, itemId, sheet)
  ctx.inventory.mgetOrPut(targetId, @[]).add itemId
  if old != 0 and old != targetId and ctx.objects.hasKey(old) and
     not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, old)
  if ctx.objects[targetId].kind == okCreature and
     not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, targetId)
  true

proc removeItemFromInventory*(ctx: EngineCtx, itemId: uint32): bool =
  if not ctx.items.hasKey(itemId): return false
  var sheet = ctx.items[itemId]
  let old = sheet.possessor
  if old == 0: return false
  if ctx.inventory.hasKey(old):
    let idx = ctx.inventory[old].find(itemId)
    if idx >= 0: ctx.inventory[old].delete(idx)
  sheet.possessor = 0
  sheet.equippedSlot = -1
  writeSheet(ctx, itemId, sheet)
  if ctx.objects.hasKey(old) and not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, old)
  true

proc equipItem*(ctx: EngineCtx, itemId: uint32, slot: int,
                rules: Rules = nil): bool =
  ## Equips an item already in the possessor's inventory into `slot`. A
  ## previous occupant of the slot is unequipped. Validates the slot range
  ## and the base item's `EquipableSlots` mask when baseitems data supplies
  ## one.
  if not ctx.items.hasKey(itemId): return false
  if slot < 0 or slot >= NumInventorySlots: return false
  var sheet = ctx.items[itemId]
  let owner = sheet.possessor
  if owner == 0 or not ctx.objects.hasKey(owner): return false
  if ctx.objects[owner].kind notin [okCreature, okPlaceable]: return false
  if rules != nil:
    let mask = baseItemEquipMask(rules, sheet.baseItem)
    if mask >= 0 and (mask and (1 shl slot)) == 0: return false
  let prev = getItemInSlot(ctx, owner, slot)
  if prev != 0 and prev != itemId:
    var ps = ctx.items[prev]
    ps.equippedSlot = -1
    writeSheet(ctx, prev, ps)
    ctx.lastUnequipped = prev
    ctx.lastUnequippedBy = owner
  sheet.equippedSlot = int32(slot)
  writeSheet(ctx, itemId, sheet)
  ctx.lastEquipped = itemId
  ctx.lastEquippedBy = owner
  if not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, owner)
  true

proc unequipItem*(ctx: EngineCtx, itemId: uint32): bool =
  if not ctx.items.hasKey(itemId): return false
  var sheet = ctx.items[itemId]
  if sheet.equippedSlot < 0: return false
  let owner = sheet.possessor
  sheet.equippedSlot = -1
  writeSheet(ctx, itemId, sheet)
  ctx.lastUnequipped = itemId
  ctx.lastUnequippedBy = owner
  if owner != 0 and ctx.objects.hasKey(owner) and
     not ctx.onEquipmentChanged.isNil:
    ctx.onEquipmentChanged(ctx, owner)
  true

proc possessor*(ctx: EngineCtx, itemId: uint32): uint32 =
  if ctx.items.hasKey(itemId): ctx.items[itemId].possessor else: 0

# ---- weights, values, gold ----

proc itemWeightTenths*(ctx: EngineCtx, rules: Rules, itemId: uint32): int32 =
  if not ctx.items.hasKey(itemId): return 0
  let sheet = ctx.items[itemId]
  let unit = baseItemWeightTenths(rules, sheet.baseItem)
  max(0'i32, unit * max(1'i32, sheet.stackSize))

proc itemValue*(ctx: EngineCtx, rules: Rules, itemId: uint32): int32 =
  if not ctx.items.hasKey(itemId): return 0
  let sheet = ctx.items[itemId]
  if sheet.cost > 0: return sheet.cost
  max(0'i32, baseItemCost(rules, sheet.baseItem) *
            max(1'i32, sheet.stackSize))

proc inventoryWeightTenths*(ctx: EngineCtx, rules: Rules,
                            targetId: uint32): int32 =
  if ctx.items.hasKey(targetId):
    return itemWeightTenths(ctx, rules, targetId)
  if ctx.inventory.hasKey(targetId):
    for itemId in ctx.inventory[targetId]:
      if ctx.items.hasKey(itemId):
        result += itemWeightTenths(ctx, rules, itemId)

proc getGold*(ctx: EngineCtx, id: uint32): int32 =
  if ctx.gold.hasKey(id): ctx.gold[id] else: 0

proc setGold*(ctx: EngineCtx, id: uint32, amount: int32) =
  if ctx.objects.hasKey(id):
    ctx.gold[id] = max(0'i32, amount)

proc giveGold*(ctx: EngineCtx, id: uint32, amount: int32) =
  if ctx.objects.hasKey(id):
    ctx.gold[id] = max(0'i32, getGold(ctx, id) + amount)

proc takeGold*(ctx: EngineCtx, id: uint32, amount: int32,
               destroyItem = false): bool =
  ## Takes gold from an object. Returns false when it does not have enough
  ## unless `destroyItem` allows clamping (NWN TakeGoldFromCreature with
  ## bDestroy: take what is there).
  let have = getGold(ctx, id)
  let amt = max(0'i32, amount)
  if amt > have and not destroyItem: return false
  ctx.gold[id] = max(0'i32, have - amt)
  true

# ---- stores ----

proc openStore*(ctx: EngineCtx, storeId, pcId: uint32,
                bonusMarkup: int32 = 0, bonusMarkdown: int32 = 0) =
  if not ctx.objects.hasKey(storeId): return
  if ctx.objects[storeId].kind notin [okPlaceable, okCreature]: return
  var st = ctx.stores.getOrDefault(storeId,
    ItemStore(gold: -1, maxBuyPrice: -1, identifyCost: 100),
  )
  st.markup += bonusMarkup
  st.markdown += bonusMarkdown
  st.openFor = pcId
  ctx.stores[storeId] = st

proc ensureStore(ctx: EngineCtx, storeId: uint32): bool =
  if not ctx.objects.hasKey(storeId): return false
  if ctx.objects[storeId].kind notin [okPlaceable, okCreature]: return false
  if not ctx.stores.hasKey(storeId):
    ctx.stores[storeId] = ItemStore(gold: -1, maxBuyPrice: -1,
                                     identifyCost: 100)
  true

proc buyPrice*(ctx: EngineCtx, rules: Rules, storeId, itemId: uint32): int32 =
  ## What a store charges the player: item value plus its markup percent.
  let base = itemValue(ctx, rules, itemId)
  let markup = if ctx.stores.hasKey(storeId): ctx.stores[storeId].markup
               else: 0
  max(0'i32, base * (100 + markup) div 100)

proc sellPrice*(ctx: EngineCtx, rules: Rules, storeId, itemId: uint32): int32 =
  ## What a store pays the player: item value minus its markdown percent.
  let base = itemValue(ctx, rules, itemId)
  let markdown = if ctx.stores.hasKey(storeId): ctx.stores[storeId].markdown
                 else: 0
  max(0'i32, base * max(0, 100 - markdown) div 100)

proc buyFromStore*(ctx: EngineCtx, rules: Rules, storeId, pcId,
                   itemId: uint32): bool =
  ## Player buys `itemId` (held by the store) from `storeId`: checks store
  ## max buy price (unused here; it limits what the store pays), transfer,
  ## and gold. The store must not be set to no-gold? Selling to a player is
  ## always allowed when the player has the coins.
  if ctx.objects.getOrDefault(itemId).kind != okItem: return false
  if possessor(ctx, itemId) != storeId: return false
  let price = buyPrice(ctx, rules, storeId, itemId)
  if getGold(ctx, pcId) < price: return false
  giveGold(ctx, pcId, -price)
  if ctx.stores.hasKey(storeId) and ctx.stores[storeId].gold >= 0:
    var st = ctx.stores[storeId]
    st.gold += price
    ctx.stores[storeId] = st
  discard addItemToInventory(ctx, itemId, pcId)
  true

proc sellToStore*(ctx: EngineCtx, rules: Rules, storeId, pcId,
                  itemId: uint32): bool =
  ## Player sells `itemId` to `storeId` for its sell price. Respects the
  ## store's gold (gold < 0 means the store does not buy) and max buy price
  ## (-1 unlimited).
  if ctx.objects.getOrDefault(itemId).kind != okItem: return false
  if possessor(ctx, itemId) != pcId: return false
  if not ctx.stores.hasKey(storeId): return false
  let st = ctx.stores[storeId]
  if st.gold < 0: return false
  let price = sellPrice(ctx, rules, storeId, itemId)
  if st.maxBuyPrice >= 0 and price > st.maxBuyPrice: return false
  if st.gold < price: return false
  var paid = st
  paid.gold -= price
  ctx.stores[storeId] = paid
  giveGold(ctx, pcId, price)
  discard addItemToInventory(ctx, itemId, storeId)
  true

# ---- templates (.uti GFF) ----

proc locText(s: GffCExoLocString): string =
  if s.isNil or s.entries.isNil: "" else: s.entries.getOrDefault(0, "")

proc gffAnyInt(s: GffStruct, label: string, default: int32 = 0): int32 =
  if s.hasField(label, GffDword): return int32(s[label, GffDword])
  if s.hasField(label, GffWord): return int32(s[label, GffWord])
  if s.hasField(label, GffByte): return int32(s[label, GffByte])
  if s.hasField(label, GffInt): return s[label, GffInt]
  if s.hasField(label, GffShort): return int32(s[label, GffShort])
  default

proc gffAnyBool(s: GffStruct, label: string, default: bool = false): bool =
  if s.hasField(label, GffByte): return s[label, GffByte] != 0
  if s.hasField(label, GffWord): return s[label, GffWord] != 0
  if s.hasField(label, GffDword): return s[label, GffDword] != 0
  if s.hasField(label, GffInt): return s[label, GffInt] != 0
  default

proc createItemFromUti*(ctx: EngineCtx, data: string, tagOverride = "",
                        stackSize: int32 = 1): uint32 =
  ## Parses a `.uti` GFF template into a new item object (no possessor).
  ## Returns 0 when the data is not a readable item root.
  var root: GffRoot
  try:
    root = readGffRoot(newStringStream(data), lazyLoad = false)
  except CatchableError:
    return 0
  if root.isNil: return 0
  let resref = $root.getOrDefault("TemplateResRef", GffResRef(""))
  let tagIn = root.getOrDefault("Tag", "")
  let tag = if tagOverride.len > 0: tagOverride else: tagIn
  let name = locText(root.getOrDefault("LocalizedName", newCExoLocString()))
  let baseItem = gffAnyInt(root, "BaseItem", -1)
  let id = newItem(ctx, baseItem, resref, tag, name,
                   max(1'i32, stackSize), gffAnyBool(root, "Identified", true))
  var sheet = ctx.items[id]
  sheet.charges = max(0'i32, gffAnyInt(root, "Charges", 0))
  if root.hasField("StackSize", GffWord):
    sheet.stackSize = max(1'i32, int32(root["StackSize", GffWord]))
  elif root.hasField("StackSize", GffDword):
    sheet.stackSize = max(1'i32, int32(root["StackSize", GffDword]))
  sheet.droppable = gffAnyBool(root, "Droppable", true)
  sheet.pickpocketable = gffAnyBool(root, "Pickpocketable", true)
  sheet.cursed = gffAnyBool(root, "ItemCursed", false)
  sheet.cost = max(0'i32, gffAnyInt(root, "Cost", 0))
  sheet.appearance = gffAnyInt(root, "Appearance", 0)
  ctx.items[id] = sheet
  let props = root.getOrDefault("PropertiesList", newGffList())
  for ps in props:
    let propType = gffAnyInt(ps, "PropertyName", -1)
    if propType < 0: continue
    let h = createProperty(ctx, propType,
                           subtype = gffAnyInt(ps, "Subtype", 0),
                           costTable = gffAnyInt(ps, "CostTable", 0),
                           costTableValue = gffAnyInt(ps, "CostTableValue", 0),
                           param1 = gffAnyInt(ps, "Param1", 0),
                           param1Value = gffAnyInt(ps, "Param1Value", 0))
    discard addItemProperty(ctx, id, h, IpPermanent)
  id

proc createItemOnObject*(ctx: EngineCtx, rules: Rules, lookup: ResourceLookup,
                         templateResref: string, targetId: uint32,
                         stackSize: int32 = 1, newTag = ""): uint32 =
  ## CreateItemOnObject: resolves `<templateResref>.uti` through `lookup`,
  ## creates it in the target's inventory. Returns 0 (OBJECT_INVALID) when
  ## the template or target is missing.
  if lookup.isNil: return 0
  if not ctx.objects.hasKey(targetId): return 0
  if ctx.objects[targetId].kind notin [okCreature, okPlaceable, okItem]:
    return 0
  let data = lookup(templateResref.toLowerAscii, "uti")
  if data.isNone: return 0
  let id = createItemFromUti(ctx, data.get(), newTag, stackSize)
  if id == 0: return 0
  var sheet = ctx.items[id]
  let mx = baseItemMaxStack(rules, sheet.baseItem)
  sheet.stackSize = clamp(sheet.stackSize, 1, mx)
  ctx.items[id] = sheet
  if not addItemToInventory(ctx, id, targetId):
    discard destroyObject(ctx, id)
    return 0
  id

proc loadStoreTemplate*(ctx: EngineCtx, storeId: uint32,
                        data: string): bool =
  ## Loads a `.utm` store template's gold/pricing settings onto a store
  ## object (StoreList items are not imported yet).
  if not ctx.objects.hasKey(storeId): return false
  var root: GffRoot
  try:
    root = readGffRoot(newStringStream(data), lazyLoad = false)
  except CatchableError:
    return false
  if root.isNil: return false
  var st = ctx.stores.getOrDefault(storeId,
    ItemStore(gold: -1, maxBuyPrice: -1, identifyCost: 100))
  st.gold = gffAnyInt(root, "Gold", st.gold)
  st.maxBuyPrice = gffAnyInt(root, "MaxBuyPrice", st.maxBuyPrice)
  st.identifyCost = gffAnyInt(root, "IdentifyPrice", st.identifyCost)
  st.markup = gffAnyInt(root, "MarkUp", st.markup)
  st.markdown = gffAnyInt(root, "MarkDown", st.markdown)
  ctx.stores[storeId] = st
  true

# ---- property durations and the event loop ----

proc itemPropNextEventMs*(ctx: EngineCtx): int64 =
  ## Earliest temporary item-property expiry, or high(int64) when none.
  result = high(int64)
  for h, p in ctx.itemProps:
    if p.attachedItem != 0 and p.durationType == IpTemporary and
       p.expireMs < result:
      result = p.expireMs

proc processItemPropEvents*(ctx: EngineCtx, simMs: int64) =
  ## Expires temporary item properties due at or before `simMs` (handle
  ## order), recomputing equipment on affected possessors.
  var expired: seq[uint32] = @[]
  for h, p in ctx.itemProps:
    if p.attachedItem != 0 and p.durationType == IpTemporary and
       p.expireMs <= simMs:
      expired.add h
  expired.sort()
  var owners: seq[uint32] = @[]
  for h in expired:
    if not ctx.itemProps.hasKey(h): continue
    let itemId = ctx.itemProps[h].attachedItem
    if ctx.items.hasKey(itemId):
      var sheet = ctx.items[itemId]
      let idx = sheet.properties.find(h)
      if idx >= 0: sheet.properties.delete(idx)
      ctx.items[itemId] = sheet
      if sheet.possessor != 0:
        owners.add sheet.possessor
    ctx.itemProps.del h
  for owner in owners:
    if owner != 0 and ctx.objects.hasKey(owner) and
       not ctx.onEquipmentChanged.isNil:
      ctx.onEquipmentChanged(ctx, owner)

# ---- equipment helpers used by natives ----

proc itemAcValue*(ctx: EngineCtx, rules: Rules, itemId: uint32): int32 =
  ## GetItemACValue: base armour AC plus ACBonus/EnhancementBonus on the
  ## item itself (whether or not it is currently equipped).
  if not ctx.items.hasKey(itemId): return 0
  let sheet = ctx.items[itemId]
  result = baseItemAc(rules, sheet.baseItem)
  for h in sheet.properties:
    if not ctx.itemProps.hasKey(h): continue
    let p = ctx.itemProps[h]
    case p.propType
    of ItemPropAcBonus, ItemPropEnhancementBonus:
      result += p.costTableValue
    of ItemPropDecreaseAc, ItemPropEnhancementPenalty:
      result -= p.costTableValue
    else: discard

proc inventoryOf*(ctx: EngineCtx, targetId: uint32): seq[uint32] =
  if ctx.inventory.hasKey(targetId): ctx.inventory[targetId] else: @[]

proc hasInventory(ctx: EngineCtx, id: uint32): bool =
  ctx.objects.hasKey(id) and
    ctx.objects[id].kind in [okCreature, okPlaceable, okItem]

proc isMeleeWeapon(rules: Rules, baseItem: int32): bool =
  let wOpt = weaponFromBaseItem(rules, baseItem)
  wOpt.isSome and not wOpt.get().ranged

proc isRangedWeapon(rules: Rules, baseItem: int32): bool =
  let wOpt = weaponFromBaseItem(rules, baseItem)
  wOpt.isSome and wOpt.get().ranged

proc weaponScore(rules: Rules, baseItem: int32): int32 =
  let wOpt = weaponFromBaseItem(rules, baseItem)
  if wOpt.isNone: return 0
  let w = wOpt.get()
  w.diceCount * (w.dieSides + 1) div 2 * w.critMultiplier

# ---- natives ----

proc installItemNatives*(vm: Vm, ctx: EngineCtx, rules: Rules,
                         lookup: ResourceLookup) =
  ## Item, inventory, property and store natives (M2.5). IDs/arg counts
  ## from the mined EE frequency table / nwscript.nss.
  ctx.onEquipmentChanged = proc (c: EngineCtx, targetId: uint32) =
    recomputeEquipment(c, targetId, rules)

  proc itemIdAt(raw: uint32): uint32 =
    let id = resolveObj(ctx, raw)
    if ctx.objects.hasKey(id) and ctx.objects[id].kind == okItem: id else: 0

  proc recalc(itemId: uint32) =
    if ctx.items.hasKey(itemId):
      let owner = ctx.items[itemId].possessor
      if owner != 0 and ctx.objects.hasKey(owner):
        recomputeEquipment(ctx, owner, rules)

  vm.defineNative(155'u16, "GetItemInSlot", @[nkInt, nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let owner = resolveObj(ctx, args[1].objVal)
      let itemId = getItemInSlot(ctx, owner, int(args[0].intVal))
      if itemId == 0: vmObject(ObjInvalidRaw2) else: vmObject(itemId))
  vm.defineNative(339'u16, "GetFirstItemInInventory", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let owner = resolveObj(ctx, args[0].objVal)
      ctx.invCursor[owner] = 0
      let list = inventoryOf(ctx, owner)
      var i = 0
      while i < list.len:
        let id = list[i]
        inc i
        if ctx.objects.hasKey(id):
          ctx.invCursor[owner] = i
          return vmObject(id)
      vmObject(ObjInvalidRaw2))
  vm.defineNative(340'u16, "GetNextItemInInventory", @[nkObject], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let owner = resolveObj(ctx, args[0].objVal)
      let list = inventoryOf(ctx, owner)
      var i = ctx.invCursor.getOrDefault(owner, 0)
      while i < list.len:
        let id = list[i]
        inc i
        if ctx.objects.hasKey(id):
          ctx.invCursor[owner] = i
          return vmObject(id)
      ctx.invCursor[owner] = i
      vmObject(ObjInvalidRaw2))
  vm.defineNative(29'u16, "GetItemPossessor", @[nkObject, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      let owner = possessor(ctx, id)
      if owner == 0 or not ctx.objects.hasKey(owner):
        vmObject(ObjInvalidRaw2)
      else: vmObject(owner))
  vm.defineNative(30'u16, "GetItemPossessedBy",
    @[nkObject, nkString], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let owner = resolveObj(ctx, args[0].objVal)
      let tag = args[1].strVal
      for itemId in inventoryOf(ctx, owner):
        if ctx.objects.hasKey(itemId) and ctx.objects[itemId].tag == tag:
          return vmObject(itemId)
      vmObject(ObjInvalidRaw2))
  vm.defineNative(31'u16, "CreateItemOnObject",
    @[nkString, nkObject, nkInt, nkString], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let target = resolveObj(ctx, args[1].objVal)
      let stack = if args[2].intVal > 0: args[2].intVal else: 1'i32
      let id = createItemOnObject(ctx, rules, lookup, args[0].strVal, target,
                                  stack, args[3].strVal)
      if id == 0: vmObject(ObjInvalidRaw2) else: vmObject(id))

  # Inventory actions execute immediately on OBJECT_SELF.
  vm.defineNative(32'u16, "ActionEquipItem", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      let itemId = itemIdAt(args[0].objVal)
      if itemId != 0 and possessor(ctx, itemId) == selfId:
        discard equipItem(ctx, itemId, int(args[1].intVal), rules)
      vmInt(0))
  vm.defineNative(33'u16, "ActionUnequipItem", @[nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let itemId = itemIdAt(args[0].objVal)
      if itemId != 0 and possessor(ctx, itemId) ==
         resolveObj(ctx, ObjSelfRaw):
        discard unequipItem(ctx, itemId)
      vmInt(0))
  vm.defineNative(35'u16, "ActionPutDownItem", @[nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let itemId = itemIdAt(args[0].objVal)
      if itemId != 0 and possessor(ctx, itemId) ==
         resolveObj(ctx, ObjSelfRaw):
        discard removeItemFromInventory(ctx, itemId)
      vmInt(0))
  vm.defineNative(136'u16, "ActionTakeItem", @[nkObject, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      let itemId = itemIdAt(args[0].objVal)
      let fromId = resolveObj(ctx, args[1].objVal)
      if itemId != 0 and possessor(ctx, itemId) == fromId and
         ctx.objects.hasKey(selfId):
        discard addItemToInventory(ctx, itemId, selfId)
      vmInt(0))
  vm.defineNative(404'u16, "ActionEquipMostEffectiveArmor", @[], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      var best = 0'u32
      var bestAc = 0'i32
      for itemId in inventoryOf(ctx, selfId):
        if not ctx.items.hasKey(itemId): continue
        let ac = itemAcValue(ctx, rules, itemId)
        if ac > bestAc:
          bestAc = ac
          best = itemId
      if best != 0:
        discard equipItem(ctx, best, InvSlotChest, rules)
      vmInt(0))
  vm.defineNative(399'u16, "ActionEquipMostDamagingMelee",
    @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      var best = 0'u32
      var bestScore = 0'i32
      for itemId in inventoryOf(ctx, selfId):
        if not ctx.items.hasKey(itemId): continue
        let bi = ctx.items[itemId].baseItem
        if isMeleeWeapon(rules, bi):
          let sc = weaponScore(rules, bi)
          if sc > bestScore:
            bestScore = sc
            best = itemId
      if best != 0:
        let slot = if args[1].intVal != 0: InvSlotLeftHand
                   else: InvSlotRightHand
        discard equipItem(ctx, best, slot, rules)
      vmInt(0))
  vm.defineNative(400'u16, "ActionEquipMostDamagingRanged",
    @[nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let selfId = resolveObj(ctx, ObjSelfRaw)
      var best = 0'u32
      var bestScore = 0'i32
      for itemId in inventoryOf(ctx, selfId):
        if not ctx.items.hasKey(itemId): continue
        let bi = ctx.items[itemId].baseItem
        if isRangedWeapon(rules, bi):
          let sc = weaponScore(rules, bi)
          if sc > bestScore:
            bestScore = sc
            best = itemId
      if best != 0:
        discard equipItem(ctx, best, InvSlotRightHand, rules)
      vmInt(0))

  vm.defineNative(397'u16, "GetBaseItemType", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id == 0: return vmInt(255)   # BASE_ITEM_INVALID
      vmInt(ctx.items[id].baseItem))
  vm.defineNative(398'u16, "GetItemHasItemProperty",
    @[nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id == 0: return vmInt(0)
      for h in ctx.items[id].properties:
        if ctx.itemProps.hasKey(h) and
           ctx.itemProps[h].propType == args[1].intVal:
          return vmInt(1)
      vmInt(0))
  vm.defineNative(401'u16, "GetItemACValue", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(itemAcValue(ctx, rules, id)))
  vm.defineNative(605'u16, "GetItemStackSize", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 else: ctx.items[id].stackSize))
  vm.defineNative(606'u16, "SetItemStackSize", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id != 0:
        var sheet = ctx.items[id]
        let mx = baseItemMaxStack(rules, sheet.baseItem)
        sheet.stackSize = clamp(args[1].intVal, 1, mx)
        ctx.items[id] = sheet
      vmInt(0))
  vm.defineNative(607'u16, "GetItemCharges", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 else: ctx.items[id].charges))
  vm.defineNative(608'u16, "SetItemCharges", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id != 0:
        let n = max(0'i32, args[1].intVal)
        if n == 0:
          discard destroyObject(ctx, id)
        else:
          var sheet = ctx.items[id]
          sheet.charges = n
          ctx.items[id] = sheet
      vmInt(0))
  vm.defineNative(311'u16, "GetGoldPieceValue", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(itemValue(ctx, rules, id)))
  vm.defineNative(332'u16, "GetIdentified", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id != 0 and ctx.items[id].identified: 1 else: 0))
  vm.defineNative(333'u16, "SetIdentified", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id != 0:
        var sheet = ctx.items[id]
        sheet.identified = args[1].intVal != 0
        ctx.items[id] = sheet
      vmInt(0))
  vm.defineNative(418'u16, "GetGold", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      vmInt(getGold(ctx, id)))
  vm.defineNative(322'u16, "GiveGoldToCreature",
    @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if ctx.objects.hasKey(id):
        giveGold(ctx, id, args[1].intVal)
      vmInt(0))
  vm.defineNative(444'u16, "TakeGoldFromCreature",
    @[nkInt, nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[1].objVal)
      if ctx.objects.hasKey(id):
        discard takeGold(ctx, id, args[0].intVal, args[2].intVal != 0)
      vmInt(0))
  vm.defineNative(705'u16, "SetDroppableFlag", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id != 0:
        var sheet = ctx.items[id]
        sheet.droppable = args[1].intVal != 0
        ctx.items[id] = sheet
      vmInt(0))
  vm.defineNative(586'u16, "GetDroppableFlag", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 elif ctx.items[id].droppable: 1 else: 0))
  vm.defineNative(787'u16, "SetPickpocketableFlag",
    @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id != 0:
        var sheet = ctx.items[id]
        sheet.pickpocketable = args[1].intVal != 0
        ctx.items[id] = sheet
      vmInt(0))
  vm.defineNative(786'u16, "GetPickpocketableFlag", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 elif ctx.items[id].pickpocketable: 1 else: 0))
  vm.defineNative(745'u16, "SetItemCursedFlag", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      if id != 0:
        var sheet = ctx.items[id]
        sheet.cursed = args[1].intVal != 0
        ctx.items[id] = sheet
      vmInt(0))
  vm.defineNative(744'u16, "GetItemCursedFlag", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 elif ctx.items[id].cursed: 1 else: 0))
  vm.defineNative(732'u16, "GetItemAppearance",
    @[nkObject, nkInt, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 else: ctx.items[id].appearance))
  vm.defineNative(706'u16, "GetWeight", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.objects.hasKey(id): return vmInt(0)
      vmInt(inventoryWeightTenths(ctx, rules, id) div 10))
  vm.defineNative(570'u16, "GetHasInventory", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if hasInventory(ctx, resolveObj(ctx, args[0].objVal)): 1 else: 0))
  vm.defineNative(475'u16, "GetNumStackedItems", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = itemIdAt(args[0].objVal)
      vmInt(if id == 0: 0 else: ctx.items[id].stackSize))

  # Item properties.
  vm.defineNative(609'u16, "AddItemProperty",
    @[nkInt, nkItemProperty, nkObject, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let itemId = itemIdAt(args[2].objVal)
      if itemId != 0:
        let durMs = int64(args[3].floatVal * 1000.0'f32)
        discard addItemProperty(ctx, itemId, args[1].ipVal, args[0].intVal,
                                durMs, ctx.now())
      vmInt(0))
  vm.defineNative(610'u16, "RemoveItemProperty",
    @[nkObject, nkItemProperty], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let itemId = itemIdAt(args[0].objVal)
      if itemId != 0:
        discard removeItemProperty(ctx, itemId, args[1].ipVal)
      vmInt(0))
  vm.defineNative(611'u16, "GetIsItemPropertyValid",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].ipVal
      let ok = h != 0 and ctx.itemProps.hasKey(h) and
        (ctx.itemProps[h].attachedItem == 0 or
         ctx.objects.hasKey(ctx.itemProps[h].attachedItem))
      vmInt(if ok: 1 else: 0))
  vm.defineNative(612'u16, "GetFirstItemProperty", @[nkObject], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let itemId = itemIdAt(args[0].objVal)
      if itemId == 0: return vmItemProperty(0)
      let props = ctx.items[itemId].properties
      ctx.itemPropCursor[itemId] = 0
      var i = 0
      while i < props.len:
        let h = props[i]
        inc i
        if ctx.itemProps.hasKey(h):
          ctx.itemPropCursor[itemId] = i
          return vmItemProperty(h)
      vmItemProperty(0))
  vm.defineNative(613'u16, "GetNextItemProperty", @[nkObject], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let itemId = itemIdAt(args[0].objVal)
      if itemId == 0: return vmItemProperty(0)
      let props = ctx.items[itemId].properties
      var i = ctx.itemPropCursor.getOrDefault(itemId, 0)
      while i < props.len:
        let h = props[i]
        inc i
        if ctx.itemProps.hasKey(h):
          ctx.itemPropCursor[itemId] = i
          return vmItemProperty(h)
      ctx.itemPropCursor[itemId] = i
      vmItemProperty(0))
  proc propAt(raw: uint32): Option[ItemProperty] =
    if raw != 0 and ctx.itemProps.hasKey(raw): some(ctx.itemProps[raw])
    else: none(ItemProperty)
  vm.defineNative(614'u16, "GetItemPropertyType",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().propType else: -1))
  vm.defineNative(734'u16, "GetItemPropertySubType",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().subtype else: -1))
  vm.defineNative(615'u16, "GetItemPropertyDurationType",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().durationType else: -1))
  vm.defineNative(769'u16, "GetItemPropertyCostTable",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().costTable else: -1))
  vm.defineNative(770'u16, "GetItemPropertyCostTableValue",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().costTableValue else: -1))
  vm.defineNative(771'u16, "GetItemPropertyParam1",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().param1 else: -1))
  vm.defineNative(772'u16, "GetItemPropertyParam1Value",
    @[nkItemProperty], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmInt(if p.isSome: p.get().param1Value else: -1))
  vm.defineNative(854'u16, "GetItemPropertyTag",
    @[nkItemProperty], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let p = propAt(args[0].ipVal)
      vmString(if p.isSome: p.get().tag else: ""))
  vm.defineNative(855'u16, "TagItemProperty",
    @[nkItemProperty, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].ipVal
      if h != 0 and ctx.itemProps.hasKey(h):
        var p = ctx.itemProps[h]
        p.tag = args[1].strVal
        ctx.itemProps[h] = p
        if p.attachedItem != 0: recalc(p.attachedItem)
      vmInt(0))

  # Item property constructors: (type, subtype, costTableValue, param1...).
  # Helper wrappers for the common 0-, 1-, 2- and 3-argument layouts.
  template ctor0(id: uint16, name: string, ptype: int32) =
    vm.defineNative(id, name, @[], nrItemProperty,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmItemProperty(createProperty(ctx, ptype)))
  template ctor1(id: uint16, name: string, ptype: int32) =
    vm.defineNative(id, name, @[nkInt], nrItemProperty,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmItemProperty(createProperty(ctx, ptype, 0, 0, args[0].intVal)))
  template ctor2(id: uint16, name: string, ptype: int32) =
    vm.defineNative(id, name, @[nkInt, nkInt], nrItemProperty,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmItemProperty(createProperty(ctx, ptype, args[0].intVal, 0,
                                      args[1].intVal)))
  template ctor3(id: uint16, name: string, ptype: int32) =
    vm.defineNative(id, name, @[nkInt, nkInt, nkInt], nrItemProperty,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmItemProperty(createProperty(ctx, ptype, args[0].intVal, 0,
                                      args[2].intVal, args[1].intVal)))

  ctor2(616'u16, "ItemPropertyAbilityBonus", ItemPropAbilityBonus)
  ctor1(617'u16, "ItemPropertyACBonus", ItemPropAcBonus)
  ctor2(618'u16, "ItemPropertyACBonusVsAlign", ItemPropAcBonusVsAlign)
  ctor2(619'u16, "ItemPropertyACBonusVsDmgType", ItemPropAcBonusVsDmgType)
  ctor2(620'u16, "ItemPropertyACBonusVsRace", ItemPropAcBonusVsRace)
  ctor2(621'u16, "ItemPropertyACBonusVsSAlign", ItemPropAcBonusVsSAlign)
  ctor1(622'u16, "ItemPropertyEnhancementBonus", ItemPropEnhancementBonus)
  ctor2(623'u16, "ItemPropertyEnhancementBonusVsAlign",
        ItemPropEnhancementBonusVsAlign)
  ctor2(624'u16, "ItemPropertyEnhancementBonusVsRace",
        ItemPropEnhancementBonusVsRace)
  ctor2(625'u16, "ItemPropertyEnhancementBonusVsSAlign",
        ItemPropEnhancementBonusVsSAlign)
  ctor1(626'u16, "ItemPropertyEnhancementPenalty",
        ItemPropEnhancementPenalty)
  ctor1(627'u16, "ItemPropertyWeightReduction", ItemPropWeightReduction)
  ctor1(628'u16, "ItemPropertyBonusFeat", ItemPropBonusFeat)
  ctor2(629'u16, "ItemPropertyBonusLevelSpell", ItemPropBonusSpellSlot)
  ctor2(630'u16, "ItemPropertyCastSpell", ItemPropCastSpell)
  ctor2(631'u16, "ItemPropertyDamageBonus", ItemPropDamageBonus)
  ctor3(632'u16, "ItemPropertyDamageBonusVsAlign",
        ItemPropDamageBonusVsAlign)
  ctor3(633'u16, "ItemPropertyDamageBonusVsRace", ItemPropDamageBonusVsRace)
  ctor3(634'u16, "ItemPropertyDamageBonusVsSAlign",
        ItemPropDamageBonusVsSAlign)
  ctor2(635'u16, "ItemPropertyDamageImmunity", ItemPropDamageImmunity)
  ctor1(636'u16, "ItemPropertyDamagePenalty", ItemPropDamagePenalty)
  ctor2(637'u16, "ItemPropertyDamageReduction", ItemPropDamageReduction)
  ctor2(638'u16, "ItemPropertyDamageResistance", ItemPropDamageResistance)
  ctor2(639'u16, "ItemPropertyDamageVulnerability",
        ItemPropDamageVulnerability)
  ctor0(640'u16, "ItemPropertyDarkvision", ItemPropDarkvision)
  ctor2(641'u16, "ItemPropertyDecreaseAbility", ItemPropDecreaseAbility)
  ctor2(642'u16, "ItemPropertyDecreaseAC", ItemPropDecreaseAc)
  ctor2(643'u16, "ItemPropertyDecreaseSkill", ItemPropDecreaseSkill)
  ctor1(644'u16, "ItemPropertyContainerReducedWeight",
        ItemPropContainerReducedWeight)
  vm.defineNative(645'u16, "ItemPropertyExtraMeleeDamageType",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropExtraMeleeDamageType,
                                    args[0].intVal)))
  vm.defineNative(646'u16, "ItemPropertyExtraRangeDamageType",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropExtraRangedDamageType,
                                    args[0].intVal)))
  ctor0(647'u16, "ItemPropertyHaste", ItemPropHaste)
  ctor0(648'u16, "ItemPropertyHolyAvenger", ItemPropHolyAvenger)
  vm.defineNative(649'u16, "ItemPropertyImmunityMisc",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropImmunityMisc,
                                    args[0].intVal)))
  ctor0(650'u16, "ItemPropertyImprovedEvasion", ItemPropImprovedEvasion)
  ctor1(651'u16, "ItemPropertyBonusSpellResistance",
        ItemPropSpellResistance)
  ctor2(652'u16, "ItemPropertyBonusSavingThrowVsX",
        ItemPropSavingThrowBonusSpecific)
  ctor2(653'u16, "ItemPropertyBonusSavingThrow", ItemPropSavingThrowBonus)
  ctor0(654'u16, "ItemPropertyKeen", ItemPropKeen)
  ctor2(655'u16, "ItemPropertyLight", ItemPropLight)
  ctor1(656'u16, "ItemPropertyMaxRangeStrengthMod", ItemPropMighty)
  ctor0(657'u16, "ItemPropertyNoDamage", ItemPropNoDamage)
  vm.defineNative(658'u16, "ItemPropertyOnHitProps",
    @[nkInt, nkInt, nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropOnHitProperties,
                                    args[0].intVal, 0, 0,
                                    args[1].intVal, args[2].intVal)))
  ctor2(659'u16, "ItemPropertyReducedSavingThrowVsX",
        ItemPropDecreasedSavingThrowsSpecific)
  ctor2(660'u16, "ItemPropertyReducedSavingThrow",
        ItemPropDecreasedSavingThrows)
  ctor1(661'u16, "ItemPropertyRegeneration", ItemPropRegeneration)
  ctor2(662'u16, "ItemPropertySkillBonus", ItemPropSkillBonus)
  vm.defineNative(663'u16, "ItemPropertySpellImmunitySpecific",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropImmunitySpecificSpell,
                                    args[0].intVal)))
  vm.defineNative(664'u16, "ItemPropertySpellImmunitySchool",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropImmunitySpellSchool,
                                    args[0].intVal)))
  ctor1(665'u16, "ItemPropertyThievesTools", ItemPropThievesTools)
  ctor1(666'u16, "ItemPropertyAttackBonus", ItemPropAttackBonus)
  ctor2(667'u16, "ItemPropertyAttackBonusVsAlign",
        ItemPropAttackBonusVsAlign)
  ctor2(668'u16, "ItemPropertyAttackBonusVsRace", ItemPropAttackBonusVsRace)
  ctor2(669'u16, "ItemPropertyAttackBonusVsSAlign",
        ItemPropAttackBonusVsSAlign)
  ctor1(670'u16, "ItemPropertyAttackPenalty", ItemPropAttackPenalty)
  ctor1(671'u16, "ItemPropertyUnlimitedAmmo", ItemPropUnlimitedAmmunition)
  vm.defineNative(672'u16, "ItemPropertyLimitUseByAlign",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropLimitUseByAlign,
                                    args[0].intVal)))
  vm.defineNative(673'u16, "ItemPropertyLimitUseByClass",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropLimitUseByClass,
                                    args[0].intVal)))
  vm.defineNative(674'u16, "ItemPropertyLimitUseByRace",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropLimitUseByRace,
                                    args[0].intVal)))
  vm.defineNative(675'u16, "ItemPropertyLimitUseBySAlign",
    @[nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropLimitUseBySAlign,
                                    args[0].intVal)))
  ctor1(677'u16, "ItemPropertyVampiricRegeneration",
        ItemPropVampiricRegeneration)
  vm.defineNative(678'u16, "ItemPropertyTrap",
    @[nkInt, nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, ItemPropTrap, args[1].intVal, 0,
                                    args[0].intVal)))
  ctor0(679'u16, "ItemPropertyTrueSeeing", ItemPropTrueSeeing)
  ctor2(680'u16, "ItemPropertyOnMonsterHitProperties", ItemPropOnMonsterHit)
  ctor1(681'u16, "ItemPropertyTurnResistance", ItemPropTurnResistance)
  ctor1(682'u16, "ItemPropertyMassiveCritical", ItemPropMassiveCritical)
  ctor0(683'u16, "ItemPropertyFreeAction", ItemPropFreedomOfMovement)
  ctor1(684'u16, "ItemPropertyMonsterDamage", ItemPropMonsterDamage)
  ctor1(685'u16, "ItemPropertyImmunityToSpellLevel",
        ItemPropImmunitySpellsByLevel)
  ctor1(686'u16, "ItemPropertySpecialWalk", ItemPropSpecialWalk)
  ctor1(687'u16, "ItemPropertyHealersKit", ItemPropHealersKit)
  ctor1(688'u16, "ItemPropertyWeightIncrease", ItemPropWeightIncrease)
  ctor2(733'u16, "ItemPropertyOnHitCastSpell", ItemPropOnHitCastSpell)
  ctor1(739'u16, "ItemPropertyVisualEffect", ItemPropVisualEffect)
  ctor1(758'u16, "ItemPropertyArcaneSpellFailure",
        ItemPropArcaneSpellFailure)
  ctor1(845'u16, "ItemPropertyMaterial", ItemPropCustom)
  ctor1(846'u16, "ItemPropertyQuality", ItemPropCustom)
  ctor1(847'u16, "ItemPropertyAdditional", ItemPropCustom)
  vm.defineNative(954'u16, "ItemPropertyCustom",
    @[nkInt, nkInt, nkInt, nkInt], nrItemProperty,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmItemProperty(createProperty(ctx, args[0].intVal, args[1].intVal, 0,
                                    args[2].intVal, 0, args[3].intVal)))

  # Last equipped/unequipped bookkeeping (PC item events).
  vm.defineNative(727'u16, "GetPCItemLastEquipped", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      if ctx.lastEquipped == 0 or not ctx.objects.hasKey(ctx.lastEquipped):
        vmObject(ObjInvalidRaw2)
      else: vmObject(ctx.lastEquipped))
  vm.defineNative(728'u16, "GetPCItemLastEquippedBy", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      if ctx.lastEquippedBy == 0 or
         not ctx.objects.hasKey(ctx.lastEquippedBy):
        vmObject(ObjInvalidRaw2)
      else: vmObject(ctx.lastEquippedBy))
  vm.defineNative(729'u16, "GetPCItemLastUnequipped", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      if ctx.lastUnequipped == 0 or
         not ctx.objects.hasKey(ctx.lastUnequipped):
        vmObject(ObjInvalidRaw2)
      else: vmObject(ctx.lastUnequipped))
  vm.defineNative(730'u16, "GetPCItemLastUnequippedBy", @[], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      if ctx.lastUnequippedBy == 0 or
         not ctx.objects.hasKey(ctx.lastUnequippedBy):
        vmObject(ObjInvalidRaw2)
      else: vmObject(ctx.lastUnequippedBy))

  # Stores.
  vm.defineNative(378'u16, "OpenStore",
    @[nkObject, nkObject, nkInt, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let storeId = resolveObj(ctx, args[0].objVal)
      let pcId = resolveObj(ctx, args[1].objVal)
      openStore(ctx, storeId, pcId, args[2].intVal, args[3].intVal)
      vmInt(0))
  vm.defineNative(759'u16, "GetStoreGold", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if not ctx.stores.hasKey(id): return vmInt(-2)
      vmInt(ctx.stores[id].gold))
  vm.defineNative(760'u16, "SetStoreGold", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if ensureStore(ctx, id):
        var st = ctx.stores[id]
        st.gold = args[1].intVal
        ctx.stores[id] = st
      vmInt(0))
  vm.defineNative(762'u16, "SetStoreMaxBuyPrice",
    @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if ensureStore(ctx, id):
        var st = ctx.stores[id]
        st.maxBuyPrice = args[1].intVal
        ctx.stores[id] = st
      vmInt(0))

# EngineCtx.onEquipmentChanged is installed by installItemNatives so item
# destruction in natives.destroyObject refreshes the former possessor.
