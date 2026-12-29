import std/[options, os, strutils, tables, unittest]

import neverwinter/nwscript/nwasm
import neverwinter/twoda
import newnw/[ncs, nwvm, natives, rules, world, layers, fixture]

# ---- synthetic 2DA fixtures ----

proc mk2da(cols: openArray[string], rows: openArray[seq[string]]): string =
  result = "2DA V2.0\n\n" & cols.join(" ") & "\n"
  for i, row in rows:
    result.add $i
    for j in 0 ..< cols.len:
      let v = if j < row.len and row[j].len > 0: row[j] else: "****"
      result.add " " & v
    result.add "\n"

proc synthTables(): Table[string, string] =
  result = initTable[string, string]()
  # classes: 0 Fighter, 1 Wizard, 2 Sorcerer, 300 Prestige, 301 Extra
  var classRows: seq[seq[string]] = @[]
  let classCols = ["Label", "HitDie", "AttackBonusTable", "FeatsTable",
    "SavingThrowTable", "SkillsTable", "BonusFeatsTable", "SkillPointBase",
    "SpellGainTable", "SpellKnownTable", "PlayerClass", "SpellCaster",
    "PrimaryAbil"]
  for i in 0 .. 301:
    case i
    of 0: classRows.add @["Fighter", "10", "cls_atk_1", "cls_feat_fighter",
          "cls_sav_fighter", "cls_skill_fighter", "cls_bfeat_fighter", "2",
          "", "", "1", "0", "STR"]
    of 1: classRows.add @["Wizard", "4", "cls_atk_3", "cls_feat_wizard",
          "cls_sav_wizard", "cls_skill_wizard", "cls_bfeat_wizard", "2",
          "cls_spgn_wizard", "", "1", "1", "INT"]
    of 2: classRows.add @["Sorcerer", "4", "cls_atk_3", "", "cls_sav_wizard",
          "", "", "2", "cls_spgn_wizard", "cls_spkn_wizard", "1", "1", "CHA"]
    of 300: classRows.add @["Prestige", "8", "cls_atk_2", "", "cls_sav_fighter",
            "", "", "4", "", "", "1", "0", "STR"]
    of 301: classRows.add @["Extra", "6", "cls_atk_2", "", "cls_sav_fighter",
            "", "", "4", "", "", "1", "0", "STR"]
    else: classRows.add @[]
  result["classes"] = mk2da(classCols, classRows)

  var atk1: seq[seq[string]] = @[]
  var atk2: seq[seq[string]] = @[]
  var atk3: seq[seq[string]] = @[]
  var savF: seq[seq[string]] = @[]
  var savW: seq[seq[string]] = @[]
  for lv in 1 .. 20:
    atk1.add @[$lv]
    atk2.add @[$(3 * lv div 4)]
    atk3.add @[$(lv div 2)]
    savF.add @[$lv, $(2 + lv div 2), $(lv div 3), $(lv div 3)]
    savW.add @[$lv, $(lv div 3), $(lv div 3), $(2 + lv div 2)]
  result["cls_atk_1"] = mk2da(["BAB"], atk1)
  result["cls_atk_2"] = mk2da(["BAB"], atk2)
  result["cls_atk_3"] = mk2da(["BAB"], atk3)
  result["cls_sav_fighter"] = mk2da(["Level", "FortSave", "RefSave", "WillSave"], savF)
  result["cls_sav_wizard"] = mk2da(["Level", "FortSave", "RefSave", "WillSave"], savW)

  var skills: seq[seq[string]] = @[]
  for i in 0 .. 16: skills.add @[]
  let skillCols = ["Label", "KeyAbility", "Untrained", "AllClassesCanUse"]
  skills[1] = @["Concentration", "CON", "1", "1"]
  skills[5] = @["Hide", "DEX", "1", "1"]
  skills[16] = @["Spellcraft", "INT", "0", "0"]
  result["skills"] = mk2da(skillCols, skills)

  result["cls_skill_fighter"] = mk2da(["SkillLabel", "SkillIndex", "ClassSkill"],
    @[@["Concentration", "1", "1"], @["Hide", "5", "0"],
      @["Spellcraft", "16", "0"]])
  result["cls_skill_wizard"] = mk2da(["SkillLabel", "SkillIndex", "ClassSkill"],
    @[@["Concentration", "1", "1"], @["Spellcraft", "16", "1"]])

  result["cls_feat_fighter"] = mk2da(
    ["FeatLabel", "FeatIndex", "List", "GrantedOnLevel", "OnMenu"],
    @[@["SpecialStrike", "100", "3", "4", "0"],
      @["WeaponFocus", "50", "1", "-1", "0"]])
  result["cls_feat_wizard"] = mk2da(
    ["FeatLabel", "FeatIndex", "List", "GrantedOnLevel", "OnMenu"],
    @[@["ScribeScroll", "60", "1", "-1", "0"]])

  var bfF: seq[seq[string]] = @[]
  for lv in 1 .. 20: bfF.add @[if lv in [1, 3]: "1" else: "0"]
  result["cls_bfeat_fighter"] = mk2da(["Bonus"], bfF)
  result["cls_bfeat_wizard"] = mk2da(["Bonus"], @[@["0"]])

  result["cls_spgn_wizard"] = mk2da(
    ["Level", "NumSpellLevels", "SpellLevel0", "SpellLevel1", "SpellLevel2"],
    @[@["1", "3", "3", "1", "0"], @["2", "4", "4", "2", "0"],
      @["3", "4", "4", "2", "1"],
      @["4", "5", "4", "3", "2"], @["5", "5", "4", "3", "2"]])
  result["cls_spkn_wizard"] = mk2da(
    ["Level", "SpellLevel0", "SpellLevel1", "SpellLevel2"],
    @[@["1", "5", "2", "0"], @["2", "6", "2", "1"]])

  result["spells"] = mk2da(
    ["Label", "Name", "School", "ImpactScript", "Wiz_Sorc"],
    @[@["Magic_Missile", "MagicMissile", "Evocation", "impact_mm", "0"],
      @["Fireball", "Fireball", "Evocation", "impact_fb", "3"],
      @["Cure_Light", "CureLight", "Conjuration", "impact_cl", "1"]])

  result["appearance"] = mk2da(["LABEL", "SIZECATEGORY", "RACIALTYPE"],
    @[@["Dwarf", "3", "0"], @["Human", "3", "6"], @["Gnome", "2", "2"]])

  let raceCols = ["Label", "Appearance", "StrAdjust", "DexAdjust", "ConAdjust",
    "IntAdjust", "WisAdjust", "ChaAdjust", "ExtraFeatsAtFirstLevel",
    "ExtraSkillPointsPerLevel", "FirstLevelSkillPointsMultiplier",
    "NormalFeatEveryNthLevel", "NumberNormalFeatsEveryNthLevel",
    "SkillPointModifierAbility", "FeatsTable"]
  var races: seq[seq[string]] = @[]
  for i in 0 .. 6: races.add @[]
  races[0] = @["Dwarf", "0", "0", "0", "2", "0", "0", "-2", "0", "0", "4",
               "3", "1", "INT", "race_feat_dwarf"]
  races[2] = @["Gnome", "2", "-2", "0", "2", "0", "0", "0", "0", "0", "4",
               "3", "1", "INT", "race_feat_gnome"]
  races[6] = @["Human", "1", "0", "0", "0", "0", "0", "0", "1", "1", "4",
               "3", "1", "INT", "race_feat_human"]
  result["racialtypes"] = mk2da(raceCols, races)

  result["race_feat_human"] = mk2da(["FeatLabel", "FeatIndex"],
    @[@["QuickMaster", "258"]])
  result["race_feat_dwarf"] = mk2da(["FeatLabel", "FeatIndex"],
    @[@["Darkvision", "77"]])
  result["race_feat_gnome"] = mk2da(["FeatLabel", "FeatIndex"],
    @[@["GnomeTricks", "88"]])

proc synthRules(): Rules =
  let tables = synthTables()
  newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))

# ---- minimal bytecode assembler (same conventions as world_tests) ----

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

proc cO(a: var Asm, id: uint32): int =
  a.emit(CONSTANT, TYPE_OBJECT, i32be(cast[int32](id)))

proc act(a: var Asm, cmd: uint16, argc: uint8): int =
  a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc ret(a: var Asm) = discard a.emit(RET)

proc runAsm(w: World, a: Asm) =
  let prog = loadNcs(a.bytes)
  let ev = EventArgs(kind: evModuleLoad, selfId: w.host.ctx.moduleId)
  w.dispatch(ev, proc () = discard execute(w.host.vm, newScript(w.host.vm, prog),
                                           ScriptState()))

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

# ---- tests ----

suite "character rules (synthetic data)":
  test "ability modifiers floor toward -inf; base vs total scores":
    check abilityModifier(1) == -5
    check abilityModifier(8) == -1
    check abilityModifier(9) == -1
    check abilityModifier(10) == 0
    check abilityModifier(11) == 0
    check abilityModifier(12) == 1
    check abilityModifier(20) == 5
    var ch = Character(baseAbilities: [14'i32, 10, 12, 8, 10, 16])
    check ch.abilityScore(0) == 14
    ch.abilityBonuses[0] = 2
    check ch.abilityScore(0) == 16
    check ch.abilityScore(0, base = true) == 14
    check ch.abilityScore(6) == 0

  test "race data: adjustments, size from appearance, invalid race":
    let r = synthRules()
    let dwarf = r.newCharacter(0)
    check dwarf.baseAbilities[abCon.ord] == 12
    check dwarf.baseAbilities[abCha.ord] == 8
    check dwarf.sizeCategory == SizeMedium
    let gnome = r.newCharacter(2)
    check gnome.baseAbilities[abStr.ord] == 8
    check gnome.baseAbilities[abCon.ord] == 12
    check gnome.sizeCategory == SizeSmall
    let human = r.newCharacter(6)
    check human.baseAbilities == DefaultAbilities
    check human.alignment == [50'i32, 50]
    let unknown = r.newCharacter(9)
    check unknown.sizeCategory == SizeMedium
    check r.raceInfo(9).isNone

  test "fighter 1 to 20: HP, skill points, feats, BAB, saves":
    let r = synthRules()
    var ch = r.newCharacter(6, [16'i32, 10, 14, 10, 10, 10])
    var totalSp = 0'i32
    for i in 0 ..< 20:
      let lv = int32(i + 1)
      let res = r.addClassLevel(ch, 0, LevelUpOptions(
        abilityIncrease: (if lv mod 4 == 0: some(abStr) else: none(Ability))))
      totalSp += res.skillPoints
      case lv
      of 1:
        check res.hitPointsGained == 12          # 10 + CON 2
        check res.skillPoints == 12              # (2 + 0 + 1 human) * 4
        check res.featSlots == 3                 # normal + human + class bonus
        check 258'i32 in res.autoFeats           # racial feat
        check 100'i32 notin res.autoFeats
        check not res.abilityIncreaseDue
      of 2:
        check res.hitPointsGained == 8           # 10/2 + 1 + 2
        check res.skillPoints == 3
        check res.featSlots == 0
      of 3:
        check res.featSlots == 2                 # normal (3rd) + class bonus
      of 4:
        check res.autoFeats == @[100'i32]        # GrantedOnLevel=4
        check res.abilityIncreaseDue
        check res.abilityIncreased
      else:
        discard
    check ch.maxHp == 12 + 19 * 8
    check ch.currentHp == ch.maxHp
    check totalSp == 12 + 19 * 3
    check r.baseAttackBonus(ch) == 20
    check r.savingThrowBase(ch, stFort) == 12
    check r.savingThrow(ch, stFort) == 14        # + CON 2
    check r.savingThrow(ch, stReflex) == 6       # + DEX 0
    check r.savingThrow(ch, stWill) == 6         # + WIS 0
    check ch.baseAbilities[abStr.ord] == 21
    check 258'i32 in ch.feats
    check 100'i32 in ch.feats

  test "skill picks: budget, class vs cross-class cost, validation":
    let r = synthRules()
    var ch = r.newCharacter(6, [16'i32, 14, 14, 10, 10, 10])
    let res = r.addClassLevel(ch, 0,
      LevelUpOptions(skillPicks: @[(1'i32, 4'i32), (5'i32, 4'i32)]))
    check res.skillPoints == 12
    check res.skillPointsSpent == 12             # 4*1 + 4*2
    check res.skillPointsRemaining == 0
    check ch.skillRanks(1) == 4
    check ch.skillRanks(5) == 4
    check r.skillRank(ch, 1) == 6                # + CON 2
    check r.skillRank(ch, 1, base = true) == 4
    check r.skillRank(ch, 5) == 6                # + DEX 2
    check r.skillRank(ch, 99) == -1
    check r.skillIsClassSkill(ch, 1)
    check not r.skillIsClassSkill(ch, 5)
    check r.skillRankCost(ch, 1) == 1
    check r.skillRankCost(ch, 5) == 2
    check r.maxSkillRank(ch, 1) == 4             # level 1 + 3
    check r.maxSkillRank(ch, 5) == 2             # (1 + 3) / 2
    check r.hasSkill(ch, 1)
    check r.hasSkill(ch, 5)
    check not r.hasSkill(ch, 16)                 # trained-only, 0 ranks
    check not r.hasSkill(ch, 99)
    ch.baseSkills[16] = 1
    check r.hasSkill(ch, 16)

    var fresh = r.newCharacter(6, [16'i32, 14, 14, 10, 10, 10])
    expect ValueError:
      discard r.addClassLevel(fresh, 0,
        LevelUpOptions(skillPicks: @[(1'i32, 5'i32), (5'i32, 4'i32)]))
    check fresh.classes.len == 0 and fresh.maxHp == 0
    expect ValueError:
      discard r.addClassLevel(fresh, 0,
        LevelUpOptions(skillPicks: @[(1'i32, -1'i32)]))
    check fresh.classes.len == 0

  test "feat picks and ability increase validation; multi-class, no caps":
    let r = synthRules()
    var ch = r.newCharacter(6)
    expect ValueError:
      discard r.addClassLevel(ch, 0,
        LevelUpOptions(featPicks: @[1'i32, 2, 3, 4]))
    check ch.classes.len == 0
    expect ValueError:
      discard r.addClassLevel(ch, 0,
        LevelUpOptions(abilityIncrease: some(abStr)))
    check ch.classes.len == 0
    expect ValueError:
      discard r.addClassLevel(ch, 999)
    check ch.classes.len == 0

    discard r.addClassLevel(ch, 0,
      LevelUpOptions(featPicks: @[1'i32, 2, 3]))
    check ch.feats == @[258'i32, 1, 2, 3]
    discard r.addClassLevel(ch, 1)               # Wizard
    discard r.addClassLevel(ch, 2)               # Sorcerer
    discard r.addClassLevel(ch, 300)             # class row beyond 255
    discard r.addClassLevel(ch, 301)
    check ch.classes.len == 5
    check ch.totalLevel == 5
    check r.isValidClass(300)
    check ch.classByPosition(1) == 0
    check ch.classByPosition(2) == 1
    check ch.classByPosition(5) == 301
    check ch.classByPosition(0) == ClassInvalid
    check ch.classByPosition(6) == ClassInvalid
    check ch.levelByPosition(3) == 1
    check ch.levelByPosition(9) == 0
    check ch.levelByClass(300) == 1

    # 4th character level due mid multi-class; order of classes preserved.
    var hpCh = r.newCharacter(6)
    let hpRes = r.addClassLevel(hpCh, 0, LevelUpOptions(hpGain: 7))
    check hpRes.hitPointsGained == 7 and hpCh.maxHp == 7
    expect ValueError:
      discard r.addClassLevel(hpCh, 0, LevelUpOptions(hpGain: -1))
    check hpCh.totalLevel == 1

    var multi = r.newCharacter(6)
    discard r.addClassLevel(multi, 0)
    discard r.addClassLevel(multi, 0)
    discard r.addClassLevel(multi, 1)
    let res = r.addClassLevel(multi, 1,
      LevelUpOptions(abilityIncrease: some(abCon)))
    check res.characterLevel == 4
    check res.abilityIncreaseDue and res.abilityIncreased
    check multi.baseAbilities[abCon.ord] == 11
    check multi.classByPosition(1) == 0
    check multi.classByPosition(2) == 1
    check multi.levelByClass(1) == 2

  test "spell tables: gain/known per level, class spell lists":
    let r = synthRules()
    check r.spellGain(0, 1).len == 0             # fighter: no table
    check r.spellGain(1, 1) == @[3'i32, 1, 0, 0, 0, 0, 0, 0, 0, 0]
    check r.spellGain(1, 2) == @[4'i32, 2, 0, 0, 0, 0, 0, 0, 0, 0]
    check r.spellGain(1, 3) == @[4'i32, 2, 1, 0, 0, 0, 0, 0, 0, 0]
    check r.spellKnown(1, 1).len == 0            # wizard has no known table
    check r.spellKnown(2, 1) == @[5'i32, 2, 0, 0, 0, 0, 0, 0, 0, 0]
    check r.spellColumnForClass(1) == "Wiz_Sorc"
    check r.spellColumnForClass(2) == "Wiz_Sorc" # sorcerer shares column
    check r.spellColumnForClass(300) == ""
    check r.spellsForClass(1, 0) == @[0'i32]
    check r.spellsForClass(1, 1) == @[2'i32]
    check r.spellsForClass(1, 3) == @[1'i32]
    check r.spellsForClass(2, 0) == @[0'i32]
    check r.spellsForClass(1, 10).len == 0
    check r.spellLevelForClass(1, 1) == 3
    check r.spellLevelForClass(1, 999) == -1
    check r.spellInfo(0).get().label == "Magic_Missile"
    check r.spellInfo(0).get().school == "Evocation"
    check r.spellInfo(0).get().impactScript == "impact_mm"
    check r.spellInfo(9).isNone

  test "xp thresholds and level lookup (no cap)":
    check xpThreshold(1) == 0
    check xpThreshold(2) == 1000
    check xpThreshold(3) == 3000
    check xpThreshold(4) == 6000
    check xpThreshold(20) == 190000
    check xpThreshold(21) == 210000
    check xpThreshold(40) == 780000
    check levelForXp(0) == 1
    check levelForXp(-5) == 1
    check levelForXp(999) == 1
    check levelForXp(1000) == 2
    check levelForXp(2999) == 2
    check levelForXp(3000) == 3
    check levelForXp(189999) == 19
    check levelForXp(190000) == 20
    check levelForXp(209999) == 20
    check levelForXp(210000) == 21
    check levelForXp(780000) == 40

  test "character natives: direct handler coverage and defaults":
    let r = synthRules()
    let w = newWorld(proc (name: string): Option[string] = none(string),
                     rules = r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let cid = ctx.addObject(okCreature, "pc", "PC", "pc", area, isPC = true)
    let plain = ctx.addObject(okCreature, "mob", "Mob", "mob", area)
    var ch = r.newCharacter(6, [16'i32, 14, 14, 10, 10, 10], gender = 1,
                            goodEvil = 80, lawChaos = 20)
    discard r.addClassLevel(ch, 0,
      LevelUpOptions(skillPicks: @[(1'i32, 4'i32), (5'i32, 2'i32)]))
    discard r.addClassLevel(ch, 0)
    discard r.addClassLevel(ch, 1)
    discard r.addClassLevel(ch, 1)
    ch.subRace = "Plains"
    ch.abilityBonuses[abStr.ord] = 2
    ch.currentHp = 12
    ctx.chars[cid] = ch

    check call(w, 343, vmInt(0), vmObject(cid)).intVal == 2
    check call(w, 343, vmInt(1), vmObject(cid)).intVal == 2
    check call(w, 343, vmInt(2), vmObject(cid)).intVal == 0
    check call(w, 341, vmInt(1), vmObject(cid)).intVal == 0
    check call(w, 341, vmInt(2), vmObject(cid)).intVal == 1
    check call(w, 341, vmInt(3), vmObject(cid)).intVal == ClassInvalid
    check call(w, 342, vmInt(1), vmObject(cid)).intVal == 2
    check call(w, 342, vmInt(2), vmObject(cid)).intVal == 2
    check call(w, 342, vmInt(3), vmObject(cid)).intVal == 0
    check call(w, 166, vmObject(cid)).intVal == 4
    check call(w, 107, vmObject(cid)).intVal == 6
    check call(w, 490, vmObject(cid)).strVal == "Plains"
    check call(w, 358, vmObject(cid)).intVal == 1
    check call(w, 479, vmObject(cid)).intVal == SizeMedium

    check call(w, 139, vmObject(cid), vmInt(0), vmInt(0)).intVal == 18
    check call(w, 139, vmObject(cid), vmInt(0), vmInt(1)).intVal == 16
    check call(w, 139, vmObject(cid), vmInt(6), vmInt(0)).intVal == 0
    check call(w, 331, vmInt(0), vmObject(cid)).intVal == 4
    check call(w, 331, vmInt(1), vmObject(cid)).intVal == 2
    check call(w, 331, vmInt(9), vmObject(cid)).intVal == 0

    # 2 fighter + 2 wizard: maxHp 30, BAB 2+1=3, saves + ability mods.
    check call(w, 50, vmObject(cid)).intVal == 30
    check call(w, 49, vmObject(cid)).intVal == 12
    check call(w, 140, vmObject(cid)).intVal == 0
    discard call(w, 937, vmObject(cid), vmInt(99))
    check call(w, 49, vmObject(cid)).intVal == 30
    discard call(w, 937, vmObject(cid), vmInt(-5))
    check call(w, 49, vmObject(cid)).intVal == 0
    check call(w, 140, vmObject(cid)).intVal == 1
    discard call(w, 937, vmObject(cid), vmInt(5))
    check call(w, 140, vmObject(cid)).intVal == 0
    check call(w, 699, vmObject(cid)).intVal == 3
    check call(w, 491, vmObject(cid)).intVal == 5
    check call(w, 493, vmObject(cid)).intVal == 2
    check call(w, 492, vmObject(cid)).intVal == 3   # wizard good Will base

    check call(w, 285, vmInt(258), vmObject(cid), vmInt(0)).intVal == 1
    check call(w, 285, vmInt(999), vmObject(cid), vmInt(0)).intVal == 0
    check call(w, 286, vmInt(1), vmObject(cid)).intVal == 1
    check call(w, 286, vmInt(16), vmObject(cid)).intVal == 0
    check call(w, 315, vmInt(1), vmObject(cid), vmInt(0)).intVal == 6
    check call(w, 315, vmInt(1), vmObject(cid), vmInt(1)).intVal == 4
    check call(w, 315, vmInt(99), vmObject(cid), vmInt(0)).intVal == -1

    check call(w, 125, vmObject(cid)).intVal == 80
    check call(w, 127, vmObject(cid)).intVal == AlignmentGood
    check call(w, 126, vmObject(cid)).intVal == AlignmentChaotic
    check call(w, 395, vmObject(cid)).intVal == 0
    discard call(w, 394, vmObject(cid), vmInt(1000))
    check call(w, 395, vmObject(cid)).intVal == 1000
    discard call(w, 393, vmObject(cid), vmInt(500))
    check call(w, 395, vmObject(cid)).intVal == 1500
    discard call(w, 394, vmObject(cid), vmInt(-50))
    check call(w, 395, vmObject(cid)).intVal == 0

    # Creature without a sheet: documented neutral defaults.
    check call(w, 107, vmObject(plain)).intVal == RaceInvalid
    check call(w, 341, vmInt(1), vmObject(plain)).intVal == ClassInvalid
    check call(w, 343, vmInt(0), vmObject(plain)).intVal == 0
    check call(w, 139, vmObject(plain), vmInt(0), vmInt(0)).intVal == 10
    check call(w, 331, vmInt(0), vmObject(plain)).intVal == 0
    check call(w, 479, vmObject(plain)).intVal == SizeMedium
    check call(w, 50, vmObject(plain)).intVal == 0
    check call(w, 49, vmObject(plain)).intVal == 0
    check call(w, 140, vmObject(plain)).intVal == 0
    check call(w, 490, vmObject(plain)).strVal == ""
    check call(w, 286, vmInt(1), vmObject(plain)).intVal == 0
    check call(w, 315, vmInt(1), vmObject(plain), vmInt(0)).intVal == -1
    check call(w, 125, vmObject(plain)).intVal == 50
    check call(w, 127, vmObject(plain)).intVal == AlignmentNeutral
    check call(w, 126, vmObject(plain)).intVal == AlignmentNeutral

    # Non-creature / invalid objects.
    check call(w, 479, vmObject(ctx.moduleId)).intVal == SizeInvalid
    check call(w, 479, vmObject(ObjInvalidRaw2)).intVal == SizeInvalid
    check call(w, 107, vmObject(ObjInvalidRaw2)).intVal == RaceInvalid
    check call(w, 341, vmInt(1), vmObject(ObjInvalidRaw2)).intVal == ClassInvalid

  test "AdjustAlignment directions, neutral pull and clamps":
    let r = synthRules()
    let w = newWorld(proc (name: string): Option[string] = none(string),
                     rules = r)
    let ctx = w.host.ctx
    let cid = ctx.addObject(okCreature, "pc", "PC", "pc")
    ctx.chars[cid] = Character(alignment: [50'i32, 50'i32],
      baseSkills: initTable[int32, int32](),
      effectSkills: initTable[int32, int32](),
      itemSkills: initTable[int32, int32]())
    discard call(w, 201, vmObject(cid), vmInt(4), vmInt(20), vmInt(0))
    check ctx.chars[cid].alignment == [70'i32, 50'i32]
    discard call(w, 201, vmObject(cid), vmInt(5), vmInt(15), vmInt(0))
    check ctx.chars[cid].alignment == [55'i32, 50'i32]
    discard call(w, 201, vmObject(cid), vmInt(2), vmInt(60), vmInt(0))
    check ctx.chars[cid].alignment[1] == 100
    discard call(w, 201, vmObject(cid), vmInt(3), vmInt(30), vmInt(0))
    check ctx.chars[cid].alignment[1] == 70
    discard call(w, 201, vmObject(cid), vmInt(1), vmInt(10), vmInt(0))
    check ctx.chars[cid].alignment == [50'i32, 60'i32]
    discard call(w, 201, vmObject(cid), vmInt(0), vmInt(5), vmInt(0))
    check ctx.chars[cid].alignment == [55'i32, 65'i32]
    discard call(w, 201, vmObject(cid), vmInt(0), vmInt(-100), vmInt(0))
    check ctx.chars[cid].alignment == [0'i32, 0'i32]
    discard call(w, 201, vmObject(ObjInvalidRaw2), vmInt(4), vmInt(20),
                 vmInt(0))

  test "character natives are wired into the VM (bytecode call chain)":
    let r = synthRules()
    let w = newWorld(proc (name: string): Option[string] = none(string),
                     rules = r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let cid = ctx.addObject(okCreature, "pc", "PC", "pc", area, isPC = true)
    var ch = r.newCharacter(6)
    discard r.addClassLevel(ch, 0)
    discard r.addClassLevel(ch, 0)
    ch.subRace = "Plains"
    ctx.chars[cid] = ch
    var a: Asm
    discard a.cO(cid); discard a.cI(0); discard a.act(343, 2)
    discard a.act(4, 1)                          # PrintInteger(GetLevelByClass)
    discard a.cO(cid); discard a.act(490, 1); discard a.act(1, 1)
    a.ret
    w.runAsm(a)
    check w.host.errors.len == 0
    check ctx.logs == @["2", "Plains"]

suite "character rules with game data (local assets; skipped if absent)":
  test "base data: human fighter 1 to 20 from data/base 2DAs":
    if not dirExists("data/base"):
      skip()
    else:
      let stack = buildDefaultStack("data/base")
      let r = newRulesFromResman(stack.rm)
      let human = r.raceInfo(6)
      check human.isSome
      check human.get().label == "Human"
      check human.get().extraFeatsFirstLevel == 1
      let fighter = r.classInfo(4)
      check fighter.isSome and fighter.get().label == "Fighter"
      check fighter.get().hitDie == 10
      check fighter.get().skillPointBase == 2
      let wizard = r.classInfo(10)
      check wizard.isSome and wizard.get().label == "Wizard"
      check wizard.get().spellGainTable == "cls_spgn_wiz"
      var ch = r.newCharacter(6, [16'i32, 10, 14, 10, 10, 10])
      check ch.sizeCategory == SizeMedium
      var totalSp = 0'i32
      for i in 0 ..< 20:
        let lv = int32(i + 1)
        totalSp += r.addClassLevel(ch, 4, LevelUpOptions(
          abilityIncrease: (if lv mod 4 == 0: some(abStr) else: none(Ability))
        )).skillPoints
      check ch.maxHp == 12 + 19 * 8
      check r.baseAttackBonus(ch) == 20
      check r.savingThrow(ch, stFort) == 14
      check r.savingThrow(ch, stReflex) == 6
      check r.savingThrow(ch, stWill) == 6
      check totalSp == 69
      check ch.baseAbilities[abStr.ord] == 21
      check r.skillIsClassSkill(ch, 1)          # Concentration
      check not r.skillIsClassSkill(ch, 5)      # Hide
      check r.skillRankCost(ch, 1) == 1
      check r.skillRankCost(ch, 5) == 2
      check r.spellGain(10, 1)[0] == 3          # Wizard level 1 slots
      check r.spellGain(10, 1)[1] == 1
      check r.spellGain(4, 1).len == 0          # Fighter: no table
      check r.spellsForClass(10, 0).len > 0     # wizard cantrips
      check r.spellsForClass(4, 0).len == 0
      check r.spellInfo(0).isSome
      check xpThreshold(20) == 190000
      check levelForXp(190000) == 20

  test "PRC8 layers: extended classes and prestige spell columns":
    if not dirExists("data/base"):
      skip()
    else:
      let haks = prc8HakPaths()
      var missing = false
      for h in haks:
        if not fileExists(h): missing = true
      if missing:
        skip()
      else:
        let stack = buildDefaultStack("data/base", language = "en",
                                      userDir = "", haks = haks)
        let r = newRulesFromResman(stack.rm)
        let ci = r.classInfo(254)               # PRC8 class row past base 41
        check ci.isSome
        check ci.get().label == "ShadowThief"
        var ch = r.newCharacter(6)
        discard r.addClassLevel(ch, 254)
        check ch.levelByClass(254) == 1
        let bg = r.classInfo(31)
        check bg.isSome and bg.get().label == "Blackguard"
        check r.spellColumnForClass(31) == "Blackguard"
        check r.spellsForClass(31, 1).len == 11

  test "PRC8 class levels 1 to 20 (Archivist, class 190) follow data tables":
    if not dirExists("data/base"):
      skip()
    else:
      let haks = prc8HakPaths()
      var missing = false
      for h in haks:
        if not fileExists(h): missing = true
      if missing:
        skip()
      else:
        let stack = buildDefaultStack("data/base", language = "en",
                                      userDir = "", haks = haks)
        let r = newRulesFromResman(stack.rm)
        let cid = 190'i32
        let ci = r.classInfo(cid)
        check ci.isSome
        check ci.get().label == "Archivist"
        check ci.get().hitDie == 6
        check ci.get().spellCaster
        check ci.get().attackTable == "cls_atk_3"
        check ci.get().savingThrowTable == "cls_savthr_cler"
        check ci.get().spellGainTable == "cls_spgn_archv"
        check ci.get().bonusFeatsTable == "cls_bfeat_archv"
        let atkT = r.sheet("cls_atk_3").get()
        let savT = r.sheet("cls_savthr_cler").get()
        let spgT = r.sheet("cls_spgn_archv").get()
        let bfT = r.sheet("cls_bfeat_archv").get()
        let human = r.raceInfo(6).get()
        check human.normalFeatEveryNthLevel == 3
        check human.extraFeatsFirstLevel == 1
        check human.extraSkillPointsPerLevel == 1
        check human.firstLevelSkillPointsMult == 4

        var ch = r.newCharacter(6, [14'i32, 12, 14, 16, 10, 8])
        let conMod = abilityModifier(ch.abilityScore(abCon))
        var expectedHp = 0'i32
        for lv in 1'i32 .. 20:
          let intMod = abilityModifier(ch.abilityScore(abInt))
          let res = r.addClassLevel(ch, cid, LevelUpOptions(
            abilityIncrease: (if lv mod 4 == 0: some(abInt) else: none(Ability))))
          check res.classId == cid
          check res.classLevel == lv
          check res.characterLevel == lv
          check ch.totalLevel == lv
          check ch.levelByClass(cid) == lv
          check ch.levelByPosition(1) == lv
          check ch.classByPosition(1) == cid
          # HP: max hit die at first level, then half+1 each level.
          let hpGain = if lv == 1: 6 + conMod else: 6 div 2 + 1 + conMod
          check res.hitPointsGained == hpGain
          expectedHp += hpGain
          check ch.maxHp == expectedHp and ch.currentHp == expectedHp
          # Attack bonus and saves follow the class tables.
          check r.baseAttackBonus(ch) == atkT[int(lv - 1), "BAB", "0"].parseInt
          let row = int(lv - 1)
          check r.savingThrowBase(ch, stFort) ==
            savT[row, "FortSave", "0"].parseInt
          check r.savingThrowBase(ch, stReflex) ==
            savT[row, "RefSave", "0"].parseInt
          check r.savingThrowBase(ch, stWill) ==
            savT[row, "WillSave", "0"].parseInt
          # Skill budget includes INT mod and the human per-level bonus.
          let budget = (4 + intMod + 1) * (if lv == 1: 4 else: 1)
          check res.skillPoints == budget
          check res.skillPointsSpent == 0
          check res.skillPointsRemaining == budget
          # Feat slots: normal feats every 3rd level, human first-level
          # extra, and the class bonus-feat table.
          var slots = 0'i32
          if lv == 1 or lv mod 3 == 0: slots += 1
          if lv == 1: slots += 1
          if bfT[row, "Bonus", "0"].parseInt != 0: slots += 1
          check res.featSlots == slots
          # Spells per day match cls_spgn_archv row.
          check res.spellGain == r.spellGain(cid, lv)
          check res.spellGain.len == 10
          check res.spellGain[0] == spgT[row, "SpellLevel0", "0"].parseInt
          check res.spellGain[9] == spgT[row, "SpellLevel9", "0"].parseInt
          # Ability increase every 4th character level.
          check res.abilityIncreaseDue == (lv mod 4 == 0)
          check res.abilityIncreased == (lv mod 4 == 0)
        check ch.baseAbilities[abInt.ord] == 16 + 5
        check ch.maxHp == (6 + conMod) + 19 * (4 + conMod)
        check r.baseAttackBonus(ch) == 10
        check r.savingThrowBase(ch, stFort) == 12
        check r.savingThrowBase(ch, stReflex) == 6
        check r.savingThrowBase(ch, stWill) == 12
        check r.spellGain(cid, 1) == @[3'i32, 2, 0, 0, 0, 0, 0, 0, 0, 0]
        check r.spellGain(cid, 20) ==
          @[4'i32, 5, 5, 5, 5, 5, 5, 5, 5, 5]
        check r.spellKnown(cid, 1).len == 0   # prepared caster: no known table
        check levelForXp(xpThreshold(20)) == 20

