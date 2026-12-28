import std/[options, strutils, streams, tables, unittest]

import neverwinter/[gff, twoda]
import neverwinter/nwscript/nwasm
import newnw/[ncs, nwvm, natives, rules, combat, items, world]

proc mk2da(cols: openArray[string], rows: openArray[seq[string]]): string =
  result = "2DA V2.0\n\n" & cols.join(" ") & "\n"
  for i, row in rows:
    result.add $i
    for j in 0 ..< cols.len:
      let v = if j < row.len and row[j].len > 0: row[j] else: "****"
      result.add " " & v
    result.add "\n"

proc itemRules(): Rules

proc itemWorld(): World =
  let w = newWorld(proc (name: string): Option[string] = none(string),
                   rules = itemRules())
  w

const BaseCols = ["NumDice", "DieToRoll", "CritThreat", "CritHitMult",
                  "WeaponType", "RangedWeapon", "BaseAC", "BaseCost",
                  "Stacking", "TenthLBS", "EquipableSlots"]

proc itemRules(): Rules =
  var base = newSeq[seq[string]](25)
  # 0 shortsword
  base[0] = @["1", "6", "2", "2", "1", "", "0", "10", "1", "30", "0x1C030"]
  # 1 longsword
  base[1] = @["1", "8", "2", "2", "3", "", "0", "15", "1", "40", "0x1C030"]
  # 8 longbow
  base[8] = @["1", "8", "2", "3", "1", "1", "0", "75", "1", "30", "0x1C030"]
  # 14 small shield
  base[14] = @["", "", "", "", "", "", "1", "12", "1", "50", "0x20"]
  # 16 armor
  base[16] = @["", "", "", "", "", "", "4", "100", "1", "250", "0x2"]
  # 17 helmet
  base[17] = @["", "", "", "", "", "", "0", "10", "1", "10", "0x1"]
  # 19 amulet
  base[19] = @["", "", "", "", "", "", "0", "50", "1", "10", "0x200"]
  # 21 belt
  base[21] = @["", "", "", "", "", "", "0", "2", "1", "10", "0x400"]
  # 24 misc small (stackable)
  base[24] = @["", "", "", "", "", "", "0", "1", "20", "5", "0"]
  var tables = initTable[string, string]()
  tables["baseitems"] = mk2da(BaseCols, base)
  var skills: seq[seq[string]] = @[]
  for i in 0 .. 16: skills.add @[]
  skills[5] = @["Hide", "DEX", "1", "1"]
  tables["skills"] = mk2da(["Label", "KeyAbility", "Untrained",
    "AllClassesCanUse"], skills)
  newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))

proc addHero(w: World, hp: int32 = 20): uint32 =
  let ctx = w.host.ctx
  result = ctx.addObject(okCreature, "hero", "Hero", "hero", isPC = true)
  ctx.chars[result] = Character(race: 6,
    baseAbilities: [14'i32, 12, 12, 10, 10, 10],
    baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](),
    feats: @[], classes: @[], maxHp: hp, currentHp: hp,
    sizeCategory: SizeMedium)

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

proc ipHandle(w: World, id: uint16, args: varargs[VmValue]): uint32 =
  let v = call(w, id, args)
  check v.kind == vkItemProperty
  v.ipVal

proc mkItem(w: World, hero: uint32, baseItem: int32, tag = "",
            name = ""): uint32 =
  let ctx = w.host.ctx
  let id = newItem(ctx, baseItem, tag = tag, name = name)
  check ctx.addItemToInventory(id, hero)
  id

proc addProp(w: World, itemId: uint32, handle: uint32,
             durationType: int32 = IpPermanent, sec: float32 = 0.0'f32) =
  discard call(w, 609'u16, vmInt(durationType), vmItemProperty(handle),
               vmObject(itemId), vmFloat(sec))

proc buildUti(): string =
  let root = newGffRoot("UTI ")
  root["TemplateResRef", GffResRef] = GffResRef("stackitem")
  root["Tag", GffCExoString] = "pile"
  let loc = newCExoLocString()
  loc.entries[0] = "Pile of Stones"
  root["LocalizedName", GffCExoLocString] = loc
  root["BaseItem", GffDword] = 24'u32
  root["Charges", GffWord] = 4'u16
  root["Identified", GffByte] = 0'u8
  root["Droppable", GffByte] = 1'u8
  root["StackSize", GffWord] = 2'u16
  var props = newGffList()
  let p1 = newGffStruct()
  p1["PropertyName", GffWord] = 1'u16        # AC_BONUS
  p1["Subtype", GffWord] = 0'u16
  p1["CostTable", GffByte] = 0'u8
  p1["CostTableValue", GffWord] = 3'u16
  p1["Param1", GffByte] = 0'u8
  p1["Param1Value", GffByte] = 0'u8
  props.add p1
  let p2 = newGffStruct()
  p2["PropertyName", GffWord] = 0'u16        # ABILITY_BONUS
  p2["Subtype", GffWord] = 0'u16             # STR
  p2["CostTableValue", GffWord] = 2'u16
  props.add p2
  root["PropertiesList", GffList] = props
  var s = newStringStream()
  write(s, root)
  s.data

proc u16be(v: uint16): string =
  result = newString(2)
  result[0] = char(v shr 8)
  result[1] = char(v and 0xff)

proc i32be(v: int32): string =
  let u = cast[uint32](v)
  u16be(uint16(u shr 16)) & u16be(uint16(u and 0xffff))

type Asm = object
  bytes: string

proc emit(a: var Asm, op: Opcode, aux: Auxcode = Auxcode.NONE,
          extra = ""): int =
  result = a.bytes.len
  a.bytes.add chr(ord(op)) & chr(ord(aux)) & extra

proc cI(a: var Asm, v: int32): int =
  a.emit(CONSTANT, TYPE_INTEGER, i32be(v))

proc act(a: var Asm, cmd: uint16, argc: uint8): int =
  a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc ret(a: var Asm) = discard a.emit(RET)

proc runAsm(w: World, a: Asm) =
  let prog = loadNcs(a.bytes)
  w.dispatch(EventArgs(kind: evModuleLoad, selfId: w.host.ctx.moduleId),
             proc () = discard execute(w.host.vm, newScript(w.host.vm, prog),
                                       ScriptState()))

suite "items/inventory core (M2.5)":

  test "item creation, inventory iteration and DestroyObject cleanup":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let a = mkItem(w, hero, 0, tag = "blade", name = "Blade")
    let b = mkItem(w, hero, 21, tag = "belt", name = "Belt")

    check call(w, 29'u16, vmObject(a), vmInt(0)).objVal == hero
    check call(w, 30'u16, vmObject(hero), vmString("belt")).objVal == b
    check call(w, 570'u16, vmObject(hero)).intVal == 1
    check call(w, 570'u16, vmObject(a)).intVal == 1
    check call(w, 397'u16, vmObject(a)).intVal == 0

    var seen: seq[uint32] = @[]
    var it = call(w, 339'u16, vmObject(hero)).objVal
    while it != ObjInvalidRaw2 and it != 0'u32:
      seen.add it
      it = call(w, 340'u16, vmObject(hero)).objVal
    check seen == @[a, b]

    # Destroying an equipped item removes it from inventory and recomputes.
    let armor = mkItem(w, hero, 16)
    check equipItem(ctx, armor, InvSlotChest, w.rules)
    check armorClass(ctx, w.rules, hero) == 15
    discard ctx.destroyObject(a)
    check ctx.objects.hasKey(hero)
    check ctx.inventory[hero] == @[b, armor]
    discard ctx.destroyObject(armor)
    check ctx.inventory[hero] == @[b]
    check armorClass(ctx, w.rules, hero) == 11   # 10 + DEX 1, armor gone

  test "CreateItemOnObject parses a .uti template with properties":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let data = buildUti()
    w.resources = proc (resref, ext: string): Option[string] =
      if resref == "stackitem" and ext == "uti": some(data)
      else: none(string)

    let flat = call(w, 31'u16, vmString("stackitem"), vmObject(hero),
                    vmInt(3), vmString("")).objVal
    check flat != ObjInvalidRaw2
    let sheet = ctx.items[flat]
    check sheet.baseItem == 24
    check sheet.stackSize == 2          # template StackSize overrides 3
    check sheet.charges == 4
    check sheet.identified == false
    check ctx.objects[flat].name == "Pile of Stones"
    check call(w, 605'u16, vmObject(flat)).intVal == 2
    check call(w, 475'u16, vmObject(flat)).intVal == 2
    check call(w, 607'u16, vmObject(flat)).intVal == 4
    check call(w, 332'u16, vmObject(flat)).intVal == 0
    check call(w, 311'u16, vmObject(flat)).intVal == 2   # cost 1 * stack 2

    let p1 = call(w, 612'u16, vmObject(flat))
    check p1.kind == vkItemProperty
    check p1.ipVal != 0
    check call(w, 614'u16, p1).intVal == ItemPropAcBonus
    check call(w, 770'u16, p1).intVal == 3
    check call(w, 615'u16, p1).intVal == IpPermanent
    let p2 = call(w, 613'u16, vmObject(flat))
    check call(w, 614'u16, p2).intVal == ItemPropAbilityBonus
    check call(w, 770'u16, p2).intVal == 2
    check call(w, 613'u16, vmObject(flat)).ipVal == 0

    discard call(w, 606'u16, vmObject(flat), vmInt(99))
    check call(w, 605'u16, vmObject(flat)).intVal == 20
    discard call(w, 606'u16, vmObject(flat), vmInt(-5))
    check call(w, 605'u16, vmObject(flat)).intVal == 1

    # Charges dropping to 0 destroy the item (NWN semantics).
    discard call(w, 608'u16, vmObject(flat), vmInt(0))
    check not ctx.objects.hasKey(flat)
    check call(w, 31'u16, vmString("nope"), vmObject(hero), vmInt(1),
               vmString("")).objVal == ObjInvalidRaw2

  test "equipment validation, slots and base stats":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let sword = mkItem(w, hero, 0)
    let helmet = mkItem(w, hero, 17)
    let armor = mkItem(w, hero, 16)
    let shield = mkItem(w, hero, 14)

    check armorClass(ctx, w.rules, hero) == 11
    check attackBonus(ctx, w.rules, hero) == 2   # BAB 0 + STR 2
    check not equipItem(ctx, helmet, InvSlotRightHand, w.rules)
    check equipItem(ctx, helmet, InvSlotHead, w.rules)
    check call(w, 155'u16, vmInt(InvSlotHead), vmObject(hero)).objVal == helmet

    check equipItem(ctx, sword, InvSlotRightHand, w.rules)
    let wp = ctx.effectiveWeapon(hero)
    check wp.diceCount == 1 and wp.dieSides == 6
    check wp.damageType == DamageTypePiercing
    check attackBonus(ctx, w.rules, hero) == 2

    check equipItem(ctx, armor, InvSlotChest, w.rules)
    check armorClass(ctx, w.rules, hero) == 15   # 10 + DEX 1 + armor 4
    check equipItem(ctx, shield, InvSlotLeftHand, w.rules)
    check armorClass(ctx, w.rules, hero) == 16   # + shield 1

    # Equipping another weapon in the same slot unequips the previous one.
    let sword2 = mkItem(w, hero, 1)
    check equipItem(ctx, sword2, InvSlotRightHand, w.rules)
    check ctx.items[sword].equippedSlot == -1
    check ctx.items[sword2].equippedSlot == InvSlotRightHand
    check ctx.effectiveWeapon(hero).dieSides == 8
    check call(w, 727'u16).objVal == sword2
    check call(w, 728'u16).objVal == hero
    check call(w, 729'u16).objVal == sword
    check call(w, 730'u16).objVal == hero

    # ActionEquipItem/ActionUnequipItem execute on OBJECT_SELF.
    ctx.events.selfId = hero
    discard call(w, 32'u16, vmObject(sword), vmInt(InvSlotRightHand))
    check ctx.items[sword].equippedSlot == InvSlotRightHand
    discard call(w, 33'u16, vmObject(sword))
    check ctx.items[sword].equippedSlot == -1

  test "item property constructors and queries":
    let w = itemWorld()
    let hero = addHero(w)
    let item = mkItem(w, hero, 0)

    let ab = ipHandle(w, 616'u16, vmInt(0), vmInt(2))
    check call(w, 614'u16, vmItemProperty(ab)).intVal == ItemPropAbilityBonus
    check call(w, 734'u16, vmItemProperty(ab)).intVal == 0
    check call(w, 770'u16, vmItemProperty(ab)).intVal == 2
    check call(w, 615'u16, vmItemProperty(ab)).intVal == -1  # template

    let dmg = ipHandle(w, 631'u16, vmInt(DamageTypeFire), vmInt(3))
    check call(w, 614'u16, vmItemProperty(dmg)).intVal == ItemPropDamageBonus
    check call(w, 734'u16, vmItemProperty(dmg)).intVal == DamageTypeFire
    check call(w, 770'u16, vmItemProperty(dmg)).intVal == 3

    let onhit = ipHandle(w, 658'u16, vmInt(5), vmInt(18), vmInt(7))
    check call(w, 734'u16, vmItemProperty(onhit)).intVal == 5
    check call(w, 771'u16, vmItemProperty(onhit)).intVal == 18
    check call(w, 772'u16, vmItemProperty(onhit)).intVal == 7

    check call(w, 614'u16, vmItemProperty(ipHandle(w, 654'u16))).intVal ==
      ItemPropKeen
    check call(w, 614'u16, vmItemProperty(ipHandle(w, 647'u16))).intVal ==
      ItemPropHaste

    # Attach; the unattached template handle is bound in place.
    addProp(w, item, ab)
    check call(w, 611'u16, vmItemProperty(ab)).intVal == 1
    check call(w, 398'u16, vmObject(item), vmInt(ItemPropAbilityBonus)).intVal == 1
    check call(w, 398'u16, vmObject(item), vmInt(ItemPropAcBonus)).intVal == 0
    discard call(w, 855'u16, vmItemProperty(ab), vmString("str"))
    check call(w, 854'u16, vmItemProperty(ab)).strVal == "str"

    # Applying an already-attached handle copies it to a new handle.
    let item2 = mkItem(w, hero, 21)
    addProp(w, item2, ab)
    let copy = call(w, 612'u16, vmObject(item2))
    check copy.kind == vkItemProperty
    check copy.ipVal != 0 and copy.ipVal != ab
    check call(w, 614'u16, copy).intVal == ItemPropAbilityBonus
    check call(w, 854'u16, copy).strVal == "str"

    discard call(w, 610'u16, vmObject(item2), vmItemProperty(copy.ipVal))
    check call(w, 611'u16, copy).intVal == 0
    check call(w, 611'u16, vmItemProperty(ab)).intVal == 1
    check call(w, 612'u16, vmObject(item2)).ipVal == 0

  test "equipment stat aggregates: abilities, skills, saves, weapon":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let sword = mkItem(w, hero, 0)
    let belt = mkItem(w, hero, 21)
    let amulet = mkItem(w, hero, 19)

    # Sword: +2 enhancement, +1 attack bonus, +1d6 fire (avg 3), keen.
    let enh = ipHandle(w, 622'u16, vmInt(2))
    let atk = ipHandle(w, 666'u16, vmInt(1))
    let fire = ipHandle(w, 631'u16, vmInt(DamageTypeFire), vmInt(7))
    let keen = ipHandle(w, 654'u16)
    for h in [enh, atk, fire, keen]: addProp(w, sword, h)
    check equipItem(ctx, sword, InvSlotRightHand, w.rules)
    let wp = ctx.effectiveWeapon(hero)
    check wp.attackBonus == 2
    check wp.enhancement == 2
    check wp.critRange == 2
    check ctx.stateOf(hero).equipDamage == 2 + 3
    check attackBonus(ctx, w.rules, hero) == 2 + 2 + 1

    # Belt: +2 STR -> STR 16 (+3): attack bonus rises by 1.
    let str = ipHandle(w, 616'u16, vmInt(0), vmInt(2))
    addProp(w, belt, str)
    check equipItem(ctx, belt, InvSlotBelt, w.rules)
    check ctx.chars[hero].abilityScore(0) == 16
    check attackBonus(ctx, w.rules, hero) == 2 + 2 + 1 + 1

    # Amulet: +2 Fortitude, +3 Reflex, +2 Hide, +1 bonus feat 42.
    let fort0 = savingThrowTotal(ctx, w.rules, hero, stFort)
    let ref0 = savingThrowTotal(ctx, w.rules, hero, stReflex)
    check w.rules.skillRank(ctx.chars[hero], 5) == 1   # DEX 1, no ranks
    addProp(w, amulet, ipHandle(w, 653'u16, vmInt(SaveBaseFortitude), vmInt(2)))
    addProp(w, amulet, ipHandle(w, 653'u16, vmInt(SaveBaseReflex), vmInt(3)))
    addProp(w, amulet, ipHandle(w, 662'u16, vmInt(5), vmInt(2)))
    addProp(w, amulet, ipHandle(w, 628'u16, vmInt(42)))
    check equipItem(ctx, amulet, InvSlotNeck, w.rules)
    check savingThrowTotal(ctx, w.rules, hero, stFort) == fort0 + 2
    check savingThrowTotal(ctx, w.rules, hero, stReflex) == ref0 + 3
    check w.rules.skillRank(ctx.chars[hero], 5) == 1 + 2
    check call(w, 285'u16, vmInt(42), vmObject(hero), vmInt(0)).intVal == 1
    check call(w, 285'u16, vmInt(41), vmObject(hero), vmInt(0)).intVal == 0

    # Unequipping reverts every derived item bonus.
    check unequipItem(ctx, amulet)
    check savingThrowTotal(ctx, w.rules, hero, stFort) == fort0
    check w.rules.skillRank(ctx.chars[hero], 5) == 1
    check call(w, 285'u16, vmInt(42), vmObject(hero), vmInt(0)).intVal == 0

  test "equipment defensive properties and damage mitigation":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w, 100)
    let armor = mkItem(w, hero, 16)
    addProp(w, armor, ipHandle(w, 638'u16, vmInt(DamageTypeFire), vmInt(5)))
    addProp(w, armor, ipHandle(w, 635'u16, vmInt(DamageTypeCold), vmInt(50)))
    addProp(w, armor, ipHandle(w, 637'u16, vmInt(1), vmInt(3)))  # DR 3/1
    addProp(w, armor, ipHandle(w, 649'u16, vmInt(5)))           # fear immunity
    addProp(w, armor, ipHandle(w, 617'u16, vmInt(2)))
    check equipItem(ctx, armor, InvSlotChest, w.rules)
    check armorClass(ctx, w.rules, hero) == 10 + 1 + 4 + 2
    check call(w, 401'u16, vmObject(armor)).intVal == 4 + 2

    var r = ctx.applyDamage(hero, 10, DamageTypeFire)
    check r.applied == 5 and r.resisted == 5
    r = ctx.applyDamage(hero, 10, DamageTypeCold)
    check r.applied == 5
    r = ctx.applyDamage(hero, 10, DamageTypeSlashing, 0)
    check r.applied == 7          # DR 3/1 applies
    r = ctx.applyDamage(hero, 10, DamageTypeSlashing, 1)
    check r.applied == 10         # power 1 bypasses DR 3/1
    check call(w, 274'u16, vmObject(hero), vmInt(ImmunityTypeFear),
               vmObject(0)).intVal == 1
    check call(w, 274'u16, vmObject(hero), vmInt(ImmunityTypePoison),
               vmObject(0)).intVal == 0

  test "temporary item properties expire on the world event loop":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let armor = mkItem(w, hero, 16)
    let ac = ipHandle(w, 617'u16, vmInt(3))
    addProp(w, armor, ac, IpTemporary, 2.0'f32)
    check equipItem(ctx, armor, InvSlotChest, w.rules)
    check armorClass(ctx, w.rules, hero) == 10 + 1 + 4 + 3
    check call(w, 615'u16, vmItemProperty(ac)).intVal == IpTemporary

    w.advance(1000)
    check armorClass(ctx, w.rules, hero) == 10 + 1 + 4 + 3
    w.advance(1000)
    check armorClass(ctx, w.rules, hero) == 10 + 1 + 4
    check call(w, 611'u16, vmItemProperty(ac)).intVal == 0
    check ctx.items[armor].properties.len == 0

  test "gold, weight, value and store trading":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let sword = mkItem(w, hero, 0)
    check call(w, 311'u16, vmObject(sword)).intVal == 10
    check call(w, 706'u16, vmObject(sword)).intVal == 3     # 30 tenths
    check call(w, 706'u16, vmObject(hero)).intVal == 3
    discard call(w, 606'u16, vmObject(sword), vmInt(1))
    check call(w, 333'u16, vmObject(sword), vmInt(0)).intVal == 0
    check call(w, 332'u16, vmObject(sword)).intVal == 0
    check call(w, 744'u16, vmObject(sword)).intVal == 0
    discard call(w, 745'u16, vmObject(sword), vmInt(1))
    check call(w, 744'u16, vmObject(sword)).intVal == 1
    discard call(w, 705'u16, vmObject(sword), vmInt(0))
    check call(w, 586'u16, vmObject(sword)).intVal == 0
    discard call(w, 787'u16, vmObject(sword), vmInt(0))
    check call(w, 786'u16, vmObject(sword)).intVal == 0

    check call(w, 418'u16, vmObject(hero)).intVal == 0
    discard call(w, 322'u16, vmObject(hero), vmInt(100))
    check call(w, 418'u16, vmObject(hero)).intVal == 100
    discard call(w, 444'u16, vmInt(150), vmObject(hero), vmInt(0))
    check call(w, 418'u16, vmObject(hero)).intVal == 100
    discard call(w, 444'u16, vmInt(150), vmObject(hero), vmInt(1))
    check call(w, 418'u16, vmObject(hero)).intVal == 0

    let store = ctx.addObject(okPlaceable, "merchant", "Merchant", "merchant")
    check call(w, 759'u16, vmObject(store)).intVal == -2   # no store yet
    discard call(w, 760'u16, vmObject(store), vmInt(1000))
    check call(w, 759'u16, vmObject(store)).intVal == 1000
    discard call(w, 378'u16, vmObject(store), vmObject(hero), vmInt(10),
                 vmInt(20))
    let stock = newItem(ctx, 0)
    check ctx.addItemToInventory(stock, store)

    # Buy price = 10 * (100+10)/100 = 11; sell price = 10 * (100-20)/100 = 8.
    check buyPrice(ctx, w.rules, store, stock) == 11
    check sellPrice(ctx, w.rules, store, stock) == 8
    discard call(w, 322'u16, vmObject(hero), vmInt(100))
    check buyFromStore(ctx, w.rules, store, hero, stock)
    check getGold(ctx, hero) == 89
    check call(w, 759'u16, vmObject(store)).intVal == 1011
    check possessor(ctx, stock) == hero

    # maxBuyPrice limits what the store pays; gold -1 refuses to buy.
    discard call(w, 762'u16, vmObject(store), vmInt(5))
    check not sellToStore(ctx, w.rules, store, hero, stock)
    discard call(w, 762'u16, vmObject(store), vmInt(-1))
    check sellToStore(ctx, w.rules, store, hero, stock)
    check getGold(ctx, hero) == 97
    check call(w, 759'u16, vmObject(store)).intVal == 1003
    check possessor(ctx, stock) == store

    discard call(w, 760'u16, vmObject(store), vmInt(-1))
    check call(w, 759'u16, vmObject(store)).intVal == -1
    check not sellToStore(ctx, w.rules, store, hero, stock)

  test "store template and combat weapon natives":
    let w = itemWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let store = ctx.addObject(okPlaceable, "merchant", "Merchant", "merchant")
    let root = newGffRoot("UTM ")
    root["Gold", GffDword] = 500'u32
    root["MaxBuyPrice", GffDword] = 250'u32
    root["IdentifyPrice", GffDword] = 50'u32
    root["MarkUp", GffWord] = 15'u16
    root["MarkDown", GffWord] = 10'u16
    var s = newStringStream()
    write(s, root)
    check loadStoreTemplate(ctx, store, s.data)

    let item = newItem(ctx, 0)
    check ctx.addItemToInventory(item, store)
    check buyPrice(ctx, w.rules, store, item) == 11   # 10 * 115/100
    check sellPrice(ctx, w.rules, store, item) == 9   # 10 * 90/100

    let bow = mkItem(w, hero, 8)
    let sword = mkItem(w, hero, 0)
    check call(w, 511'u16, vmObject(hero)).intVal == 0
    check equipItem(ctx, bow, InvSlotRightHand, w.rules)
    check call(w, 511'u16, vmObject(hero)).intVal == 1
    check ctx.effectiveWeapon(hero).ranged
    check equipItem(ctx, sword, InvSlotRightHand, w.rules)
    check call(w, 511'u16, vmObject(hero)).intVal == 0

    # ActionEquipMostDamagingMelee picks the higher-average weapon.
    let dagger = newItem(ctx, 0)
    check ctx.addItemToInventory(dagger, hero)
    let greatsword = newItem(ctx, 1)
    check ctx.addItemToInventory(greatsword, hero)
    ctx.events.selfId = hero
    discard call(w, 399'u16, vmObject(0), vmInt(0))
    check ctx.items[greatsword].equippedSlot == InvSlotRightHand

  test "VM passes itemproperty values between natives (bytecode)":
    let w = itemWorld()
    # ItemPropertyAbilityBonus(0, 2) -> GetItemPropertyCostTableValue ->
    # PrintInteger
    var a: Asm
    discard a.cI(2)
    discard a.cI(0)
    discard a.act(616, 2)
    discard a.act(770, 1)
    discard a.act(4, 1)
    a.ret
    runAsm(w, a)
    check w.host.ctx.logs == @["2"]

    # RUNSTACK_ADD TYPE_ENGST4 yields an invalid itemproperty handle 0.
    var b: Asm
    discard b.emit(RUNSTACK_ADD, TYPE_ENGST4)
    discard b.act(611, 1)
    discard b.act(4, 1)
    b.ret
    runAsm(w, b)
    check w.host.ctx.logs[^1] == "0"
