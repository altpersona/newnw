import std/[json, options, os, streams, tables, unittest]

import neverwinter/gff
import newnw/[nwvm, natives, world, items, campaign, save]

proc noneResolver(): proc (name: string): Option[string] =
  proc (name: string): Option[string] = none(string)

proc gffBytes(root: GffRoot): string =
  let io = newStringStream("")
  write(io, root)
  io.data

proc sampleWorld(): World =
  let w = newWorld(noneResolver())
  let ctx = w.host.ctx
  let modId = ctx.moduleId
  let area = ctx.addObject(okArea, "area1", "Area One", "area1")
  let hero = ctx.addObject(okCreature, "hero", "Hero", "hero",
                           areaId = area, isPC = true)
  let npc = ctx.addObject(okCreature, "npc", "NPC", "npc", areaId = area)
  let chest = ctx.addObject(okPlaceable, "chest", "Chest", "chest",
                            areaId = area)
  ctx.objects[hero].onHeartbeat = "hero_hb"
  ctx.objects[hero].posX = 1.5'f32
  ctx.objects[hero].posY = 2.5'f32
  ctx.objects[hero].posZ = 0.0'f32
  ctx.objects[hero].facing = 0.75'f32
  ctx.objects[npc].onUserDefined = "npc_ud"
  ctx.objects[npc].eventScripts[1001] = "npc_ev"
  w.setHeartbeat(hero, "hero_hb")

  var c = Character(race: 6, subRace: "Human", gender: 1,
    alignment: [60'i32, 40'i32],
    baseAbilities: [14'i32, 12, 13, 10, 11, 9],
    abilityBonuses: [1'i32, 0, 0, 0, 0, 0],
    baseSkills: {5'i32: 4'i32, 7'i32: 2'i32}.toTable,
    feats: @[1'i32, 5'i32, 9'i32], classes: @[ClassLevel(classId: 0, level: 3)],
    xp: 6000, currentHp: 21, maxHp: 24, sizeCategory: 3,
    effectSkills: {5'i32: 1'i32}.toTable,
    itemSkills: {7'i32: 1'i32}.toTable, itemFeats: @[48'i32],
    effectAbility: [1'i32, 0, 0, 0, 0, 0],
    itemAbility: [0'i32, 1, 0, 0, 0, 0])
  ctx.chars[hero] = c
  ctx.chars[npc] = Character(race: 2, gender: 0, currentHp: 8, maxHp: 8)
  ctx.combat[hero] = CombatState(attackBonus: 2, damageBonus: 1,
    inCombat: false, attackTarget: 0, initiative: 15, nextAttackMs: high(int64),
    hp: 21, maxHp: 24, immunityMask: 0x12'u64,
    damageResistance: {1'i32: 5'i32}.toTable,
    damageTaken: {2'i32: 7'i32}.toTable, totalDamageTaken: 7,
    weapon: WeaponProfile(diceCount: 1, dieSides: 8, critRange: 2,
                          critMultiplier: 2, attackBonus: 1, enhancement: 1))
  ctx.gold[hero] = 123
  ctx.gold[npc] = 9
  ctx.stores[chest] = ItemStore(gold: 500, maxBuyPrice: 100,
    identifyCost: 100, markup: 10, markdown: 20, openFor: hero)

  # Item with a property, equipped by the hero.
  let itemId = newItem(ctx, 0, "longsword", "sword", "Longsword", 1, true)
  var sheet = ctx.items[itemId]
  sheet.cost = 15
  sheet.charges = 2
  sheet.appearance = 3
  ctx.items[itemId] = sheet
  let prop = createProperty(ctx, 1, subtype = 0, costTable = 0,
                            costTableValue = 2, param1 = 0, param1Value = 0)
  discard addItemProperty(ctx, itemId, prop, 2)
  discard addItemToInventory(ctx, itemId, hero)
  discard equipItem(ctx, itemId, 4, nil)

  # A temporary effect applied to the hero.
  let effId = ctx.nextEffectId
  inc ctx.nextEffectId
  ctx.effects[effId] = Effect(id: effId, effectType: 1, subtype: 2,
    durationType: 1, durationMs: 60000, creator: npc, spellId: 7,
    tag: "buff", ints: @[1'i32, 2], floats: @[1.5'f32], strings: @["x"],
    objects: @[npc], iconId: 0, vsRace: -1, vsLawChaos: -1, vsGoodEvil: -1,
    applied: true, appliedTo: hero, expireMs: 60000,
    nextTickMs: high(int64), tickIntervalMs: 0, seq: 1)
  ctx.appliedEffects[hero] = @[effId]
  ctx.nextEffectSeq = 1

  let loc = Location(areaId: area, x: 1.5'f32, y: 2.5'f32, z: 0.0'f32,
                     facing: 0.75'f32)
  let a = ctx.addObject(okCreature, "marker", "Marker", "marker",
                        areaId = area)
  ctx.objects[a].posX = 1.5'f32
  ctx.objects[a].posY = 2.5'f32
  discard ctx.addObject(okCreature, "dummy", "Dummy", "dummy", areaId = area)

  # Locals of every saveable type.
  ctx.locals[modId] = initTable[string, VmValue]()
  ctx.locals[modId]["counter"] = vmInt(7)
  ctx.locals[modId]["ratio"] = vmFloat(2.5'f32)
  ctx.locals[modId]["label"] = vmString("hello")
  ctx.locals[modId]["who"] = vmObject(hero)
  ctx.locals[modId]["v3"] = vmVector(1.0'f32, 2.0'f32, 3.0'f32)
  let locId = ctx.nextLocId
  inc ctx.nextLocId
  ctx.locations[locId] = loc
  ctx.locals[modId]["where"] = vmLocation(locId)

  # Campaign variables (in-memory store, snapshotted in the save).
  w.campaign.campaignSetInt("savedb", "gold", 42)
  w.campaign.campaignSetFloat("savedb", "rate", 1.25'f32)
  w.campaign.campaignSetString("savedb", "note", "keep")
  w.campaign.campaignSetLocation("savedb", "spot", loc)
  w.advance(15000)
  w

suite "save/load format":
  test "round-trips a populated world (re-save is structurally identical)":
    let w = sampleWorld()
    w.advance(4321)
    let doc1 = saveWorld(w)
    let root = parseJson(doc1)
    check root["format"].getStr == "newnw-save"
    check root["version"].getInt == 1
    let w2 = loadWorld(noneResolver(), doc1)
    let doc2 = saveWorld(w2)
    check parseJson(doc2) == parseJson(doc1)

    let ctx = w2.host.ctx
    # Module/area/creature objects and derived indexes are rebuilt.
    check ctx.objects.len == 8
    check ctx.areas.len == 1
    check ctx.pcs.len == 1
    let hero = ctx.pcs[0]
    check ctx.objects[hero].tag == "hero"
    check ctx.objects[hero].onHeartbeat == "hero_hb"
    check ctx.objects[hero].posX == 1.5'f32
    check ctx.chars[hero].baseAbilities[0] == 14
    check ctx.chars[hero].classes.len == 1
    check ctx.chars[hero].classes[0].level == 3
    check ctx.chars[hero].baseSkills[5] == 4
    check ctx.chars[hero].feats == @[1'i32, 5, 9]
    check ctx.gold[hero] == 123
    check ctx.locals[ctx.moduleId]["counter"].intVal == 7
    check ctx.locals[ctx.moduleId]["ratio"].floatVal == 2.5'f32
    check ctx.locals[ctx.moduleId]["label"].strVal == "hello"
    check ctx.locals[ctx.moduleId]["who"].objVal == hero
    check ctx.locals[ctx.moduleId]["v3"].kind == vkVector
    let where = ctx.locals[ctx.moduleId]["where"]
    check where.kind == vkLocation
    check ctx.locations[where.locVal].areaId == ctx.areas[0]
    # Items, properties, equipment and inventory are preserved.
    check ctx.items.len == 1
    for id, sheet in ctx.items:
      check sheet.equippedSlot == 4
      check sheet.possessor == hero
      check sheet.charges == 2
      check sheet.properties.len == 1
      check ctx.itemProps[sheet.properties[0]].propType == 1
    check ctx.inventory[hero].len == 1
    # Effects keep their applied handle list and data.
    check ctx.effects.len == 1
    check ctx.appliedEffects[hero].len == 1
    for id, e in ctx.effects:
      check e.effectType == 1
      check e.ints == @[1'i32, 2]
      check e.floats == @[1.5'f32]
      check e.strings == @["x"]
      check e.objects.len == 1
    # Stores, event scripts, counters, clock and RNG.
    check ctx.stores.len == 1
    for id, st in ctx.stores:
      check st.gold == 500
      check st.openFor == hero
    var foundEv = false
    for id, o in ctx.objects:
      if o.tag == "npc":
        check o.onUserDefined == "npc_ud"
        check o.eventScripts.getOrDefault(1001) == "npc_ev"
        foundEv = true
    check foundEv
    check w2.simMs == w.simMs
    check w2.round == w.round
    check w2.clock.gameMs == w.clock.gameMs
    check w2.rng.state == w.rng.state
    check w2.hbIds.len == 1
    # Campaign variables snapshot round-trips for in-memory stores.
    check w2.campaign.campaignGetInt("savedb", "gold") == 42
    check w2.campaign.campaignGetFloat("savedb", "rate") == 1.25'f32
    check w2.campaign.campaignGetString("savedb", "note") == "keep"
    let spot = w2.campaign.campaignGetLocation("savedb", "spot")
    check spot.x == 1.5'f32
    check spot.facing == 0.75'f32

  test "rejects malformed or wrong-version save documents":
    expect ValueError:
      discard loadWorld(noneResolver(), "{not json")
    expect ValueError:
      discard loadWorld(noneResolver(), "{\"format\":\"other\",\"version\":1}")
    expect ValueError:
      discard loadWorld(noneResolver(),
        "{\"format\":\"newnw-save\",\"version\":99}")

  test "golden fixture tests/fixtures/save_v1.json loads":
    const path = "tests/fixtures/save_v1.json"
    if not fileExists(path): skip()
    let w = loadWorld(noneResolver(), readFile(path))
    let ctx = w.host.ctx
    check ctx.objects.len == 4
    check ctx.chars.len == 1
    let hero = ctx.pcs[0]
    check ctx.chars[hero].baseAbilities[0] == 15
    check ctx.chars[hero].race == 6
    check ctx.chars[hero].classes[0].classId == 0
    check ctx.chars[hero].classes[0].level == 2
    check ctx.gold[hero] == 75
    check ctx.locals[ctx.moduleId]["greeting"].strVal == "welcome"
    check w.simMs == 12000

suite "BIC import":
  test "imports a synthetic BIC into a full runtime character":
    let root = newGffRoot("BIC ")
    root["TemplateResRef", GffResRef] = GffResRef("bicsample")
    root["Tag", GffCExoString] = "bichero"
    let first = newCExoLocString()
    first.entries[0] = "Ada"
    root["FirstName", GffCExoLocString] = first
    let last = newCExoLocString()
    last.entries[0] = "Lovelace"
    root["LastName", GffCExoLocString] = last
    root["Race", GffByte] = 6'u8
    root["Gender", GffByte] = 1'u8
    root["Str", GffByte] = 15'u8
    root["Dex", GffByte] = 12'u8
    root["Con", GffByte] = 14'u8
    root["Int", GffByte] = 16'u8
    root["Wis", GffByte] = 10'u8
    root["Cha", GffByte] = 9'u8
    root["GoodEvil", GffByte] = 70'u8
    root["LawfulChaotic", GffByte] = 30'u8
    root["Subrace", GffCExoString] = ""
    root["Experience", GffDword] = 1000'u32
    root["CurrentHitPoints", GffShort] = 18'i16
    root["MaxHitPoints", GffShort] = 20'i16
    root["Gold", GffDword] = 55'u32
    root["CreatureSize", GffInt] = 3'i32
    root["IsPC", GffByte] = 1'u8
    root["XPosition", GffFloat] = 2.0'f32
    root["YPosition", GffFloat] = 3.0'f32
    root["ZPosition", GffFloat] = 0.0'f32
    root["XOrientation", GffFloat] = 1.25'f32
    root["ScriptHeartbeat", GffResRef] = GffResRef("hb_hero")
    root["ScriptUserDefine", GffResRef] = GffResRef("ud_hero")
    var classes = newGffList()
    var c1 = newGffStruct()
    c1["Class", GffInt] = 0'i32
    c1["ClassLevel", GffShort] = 2'i16
    classes.add c1
    var c2 = newGffStruct()
    c2["Class", GffInt] = 1'i32
    c2["ClassLevel", GffShort] = 1'i16
    classes.add c2
    root["ClassList", GffList] = classes
    var feats = newGffList()
    for f in [1'u16, 5'u16, 9'u16]:
      var fs = newGffStruct()
      fs["Feat", GffWord] = f
      feats.add fs
    root["FeatList", GffList] = feats
    var skills = newGffList()
    for i in 0 .. 31:
      var ss = newGffStruct()
      ss["Rank", GffByte] = (if i == 5: 4'u8 elif i == 7: 2'u8 else: 0'u8)
      skills.add ss
    root["SkillList", GffList] = skills
    var inv = newGffList()
    var itemStruct = newGffStruct()
    itemStruct["BaseItem", GffInt] = 24'i32
    itemStruct["TemplateResRef", GffResRef] = GffResRef("potion")
    itemStruct["Tag", GffCExoString] = "potion"
    let itemName = newCExoLocString()
    itemName.entries[0] = "Healing Potion"
    itemStruct["LocalizedName", GffCExoLocString] = itemName
    itemStruct["StackSize", GffWord] = 3'u16
    itemStruct["Identified", GffByte] = 1'u8
    inv.add itemStruct
    root["ItemList", GffList] = inv
    var equip = newGffList()
    var sword = newGffStruct(4)        # inventory slot 4 = right hand
    sword["BaseItem", GffInt] = 0'i32
    sword["TemplateResRef", GffResRef] = GffResRef("sword")
    sword["Tag", GffCExoString] = "sword"
    let swordName = newCExoLocString()
    swordName.entries[0] = "Longsword"
    sword["LocalizedName", GffCExoLocString] = swordName
    sword["Identified", GffByte] = 1'u8
    equip.add sword
    root["Equip_ItemList", GffList] = equip
    let data = gffBytes(root)

    let w = newWorld(noneResolver())
    let id = importBic(w, data)
    check id != 0
    let ctx = w.host.ctx
    check ctx.objects[id].kind == okCreature
    check ctx.objects[id].tag == "bichero"
    check ctx.objects[id].name == "Ada Lovelace"
    check ctx.objects[id].isPC
    check ctx.objects[id].onHeartbeat == "hb_hero"
    check ctx.objects[id].onUserDefined == "ud_hero"
    check ctx.objects[id].posX == 2.0'f32
    check ctx.objects[id].facing == 1.25'f32
    let c = ctx.chars[id]
    check c.race == 6
    check c.gender == 1
    check c.alignment == [70'i32, 30'i32]
    check c.baseAbilities == [15'i32, 12, 14, 16, 10, 9]
    check c.xp == 1000
    check c.currentHp == 18
    check c.maxHp == 20
    check c.classes.len == 2
    check c.classes[1].classId == 1
    check c.classes[1].level == 1
    check c.feats == @[1'i32, 5, 9]
    check c.baseSkills[5] == 4
    check c.baseSkills[7] == 2
    check ctx.gold[id] == 55
    check ctx.inventory[id].len == 2
    var potions = 0
    var equipped = 0
    for itemId in ctx.inventory[id]:
      if ctx.items[itemId].baseItem == 24:
        potions = ctx.items[itemId].stackSize
      if ctx.items[itemId].baseItem == 0:
        check ctx.items[itemId].equippedSlot == 4
        equipped = 1
    check potions == 3
    check equipped == 1
    # Imported BIC can be saved and reloaded with the same state.
    let doc = saveWorld(w)
    let w2 = loadWorld(noneResolver(), doc)
    check parseJson(saveWorld(w2)) == parseJson(doc)

  test "rejects non-GFF bytes":
    let w = newWorld(noneResolver())
    check importBic(w, "not a gff at all") == 0

  test "imports the committed BIC fixture tests/fixtures/char_sample.bic":
    const path = "tests/fixtures/char_sample.bic"
    if not fileExists(path): skip()
    let w = newWorld(noneResolver())
    let id = importBic(w, readFile(path))
    check id != 0
    let ctx = w.host.ctx
    check ctx.objects[id].name == "Ada Lovelace"
    check ctx.chars[id].race == 6
    check ctx.chars[id].classes.len == 2
    check ctx.chars[id].baseAbilities[0] == 15
    check ctx.gold[id] == 55
    check ctx.inventory[id].len == 2

  test "imports a real BIC when the PRC8 fixture is present":
    const path = "../prc/PRC8/nwn/nwnprc/trunk/users/Flaming_Sword/npf/" &
                 "donanthenthenso1.bic"
    if not fileExists(path): skip()
    let w = newWorld(noneResolver())
    let id = importBic(w, readFile(path))
    check id != 0
    let ctx = w.host.ctx
    check ctx.objects[id].kind == okCreature
    check ctx.objects[id].name.len > 0
    check ctx.chars[id].classes.len > 0
    check ctx.chars[id].baseAbilities[0] > 0
    check ctx.inventory[id].len >= 0
