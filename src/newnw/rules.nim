## Character/class rules (M2.2): races, classes, skills, feats and spells as
## 2DA data resolved through the live resman stack, character sheets,
## deterministic level-up, and the character query natives.
##
## No legacy caps: a character holds any number of classes (`seq`), and class
## row ids are whatever the loaded classes.2da defines. Values come from the
## content layers (base + haks + module + override), never from a baked table.

import std/[math, options, streams, strutils, tables]

import neverwinter/[resman, resref, twoda]
import newnw/[natives, nwvm]

const
  RaceInvalid* = 28            # RACIAL_TYPE_INVALID
  ClassInvalid* = 255          # CLASS_TYPE_INVALID
  AlignmentNeutral* = 1
  AlignmentLawful* = 2
  AlignmentChaotic* = 3
  AlignmentGood* = 4
  AlignmentEvil* = 5
  SizeInvalid* = 0
  SizeTiny* = 1
  SizeSmall* = 2
  SizeMedium* = 3
  SizeLarge* = 4
  SizeHuge* = 5

  DefaultAbilities*: array[6, int32] = [10'i32, 10, 10, 10, 10, 10]

type
  SheetSource* = proc (name: string): Option[string]
    ## Raw 2DA text for a lowercased sheet name (no extension).

  Rules* = ref object
    source*: SheetSource
    cache*: Table[string, Option[TwoDA]]

  RaceInfo* = object
    id*: int32
    label*: string
    appearance*: int32
    adjustments*: array[6, int32]     # STR DEX CON INT WIS CHA
    featsTable*: string
    extraFeatsFirstLevel*: int32
    extraSkillPointsPerLevel*: int32
    firstLevelSkillPointsMult*: int32
    normalFeatEveryNthLevel*: int32
    numberNormalFeatsEveryNthLevel*: int32
    skillPointModifierAbility*: int32  # ability index, -1 = default INT

  ClassInfo* = object
    id*: int32
    label*: string
    hitDie*: int32
    attackTable*: string
    savingThrowTable*: string
    skillsTable*: string
    featsTable*: string
    bonusFeatsTable*: string
    skillPointBase*: int32
    spellGainTable*: string
    spellKnownTable*: string
    playerClass*: bool
    spellCaster*: bool
    primaryAbil*: string

  SkillInfo* = object
    id*: int32
    label*: string
    keyAbility*: int32   # ability index, -1 if unknown
    untrained*: bool
    allClassesCanUse*: bool

  SpellInfo* = object
    id*: int32
    label*: string
    school*: string
    impactScript*: string

  SavingThrowKind* = enum
    stFort, stReflex, stWill

  LevelUpOptions* = object
    hpGain*: int32                    # 0 = deterministic default; >0 explicit
    skillPicks*: seq[(int32, int32)]  # (skill id, ranks to add)
    featPicks*: seq[int32]
    abilityIncrease*: Option[Ability] # applied when due (every 4th level)

  LevelUpResult* = object
    classId*: int32
    classLevel*: int32
    characterLevel*: int32
    hitPointsGained*: int32
    skillPoints*: int32
    skillPointsSpent*: int32
    skillPointsRemaining*: int32
    featSlots*: int32
    featPicksApplied*: seq[int32]
    autoFeats*: seq[int32]
    abilityIncreaseDue*: bool
    abilityIncreased*: bool
    spellGain*: seq[int32]
    spellKnown*: seq[int32]

# ---- 2DA access ----

proc readTwoDASafe*(data: string): TwoDA =
  ## Lenient reader: neverwinter readTwoDA crashes on an all-empty table
  ## (pops the last row then indexes -1); fall back to header parsing.
  try:
    return readTwoDA(newStringStream(data))
  except IndexDefect:
    result = newTwoDA()
    let lines = data.splitLines()
    var i = 0
    while i < lines.len and lines[i].strip.len == 0: inc i
    if i < lines.len: inc i  # "2DA V2.0"
    while i < lines.len and lines[i].strip.len == 0: inc i
    if i < lines.len and lines[i].strip.startsWith("DEFAULT:"):
      let d = lines[i].strip
      if d.len > 8: result.default = some(d[8 .. ^1].strip)
      inc i
      while i < lines.len and lines[i].strip.len == 0: inc i
    if i < lines.len:
      var cols: seq[string] = @[]
      for part in lines[i].strip.splitWhitespace(): cols.add(part)
      if cols.len > 0: result.columns = cols

proc newRules*(source: SheetSource): Rules =
  Rules(source: source, cache: initTable[string, Option[TwoDA]]())

proc newRulesFromResman*(rm: ResMan): Rules =
  ## Resolves 2DA sheets from the resman layer stack (override > hak > base).
  let source = proc (name: string): Option[string] =
    let rrOpt = tryNewResolvedResRef(name.toLowerAscii & ".2da")
    if rrOpt.isNone: return none(string)
    let res = rm[rrOpt.get()]
    if res.isNone: return none(string)
    some(res.get().readAll())
  newRules(source)

proc sheet*(r: Rules, name: string): Option[TwoDA] =
  let key = name.strip.toLowerAscii
  if key.len == 0: return none(TwoDA)
  if r.cache.hasKey(key): return r.cache[key]
  var res = none(TwoDA)
  let raw = r.source(key)
  if raw.isSome:
    try:
      res = some(readTwoDASafe(raw.get()))
    except CatchableError:
      res = none(TwoDA)
  r.cache[key] = res
  res

proc parseIntCell(s: string, default: int32): int32 =
  let v = s.strip
  if v.len == 0 or v.contains('*'): return default
  try: int32(parseInt(v))
  except ValueError: default

proc intCell(t: TwoDA, row: int, col: string, default: int32 = 0): int32 =
  if row < 0 or row >= t.len: return default
  parseIntCell(t[row, col, ""], default)

proc levelRow(t: TwoDA, level: int32): int =
  ## Row for a 1-based level: look up the Level column when present, else
  ## row = level-1 clamped to the table's last row.
  if level <= 0 or t.len == 0: return -1
  var hasLevel = false
  for c in t.columns:
    if c.toLowerAscii == "level":
      hasLevel = true
      break
  if hasLevel:
    for row in 0 ..< t.len:
      if intCell(t, row, "Level", -1) == level: return row
    return -1
  min(int(level - 1), t.len - 1)

# ---- ability helpers ----

proc abilityModifier*(score: int32): int32 =
  int32(floorDiv(int64(score) - 10'i64, 2'i64))

proc abilityFromName*(name: string): int32 =
  case name.strip.toUpperAscii
  of "STR", "STRENGTH": int32(abStr.ord)
  of "DEX", "DEXTERITY": int32(abDex.ord)
  of "CON", "CONSTITUTION": int32(abCon.ord)
  of "INT", "INTELLIGENCE": int32(abInt.ord)
  of "WIS", "WISDOM": int32(abWis.ord)
  of "CHA", "CHARISMA": int32(abCha.ord)
  else: -1

proc abilityScore*(ch: Character, ability: int32, base = false): int32 =
  if ability < 0 or ability > 5: return 0
  if base: ch.baseAbilities[ability]
  else: ch.baseAbilities[ability] + ch.abilityBonuses[ability] +
        ch.effectAbility[ability] + ch.itemAbility[ability]

proc abilityScore*(ch: Character, ability: Ability, base = false): int32 =
  abilityScore(ch, int32(ability.ord), base)

proc xpThreshold*(level: int32): int32 =
  ## Total XP needed to reach `level`: 500*L*(L-1) (1000, 3000, 6000, ...)
  ## with no cap (PRC8 epic levels included). Level <= 1 needs 0.
  if level <= 1: return 0
  let x = 500'i64 * int64(level) * int64(level - 1)
  int32(min(x, int64(high(int32))))

proc levelForXp*(xp: int32): int32 =
  ## Highest level whose threshold is <= xp (level 1 at 0 XP).
  if xp <= 0: return 1
  var lv = int32((1.0 + sqrt(1.0 + 4.0 * float64(xp) / 500.0)) / 2.0)
  if lv < 1: lv = 1
  while xpThreshold(lv + 1) <= xp: inc lv
  while lv > 1 and xpThreshold(lv) > xp: dec lv
  lv

# ---- rules tables ----

proc raceInfo*(r: Rules, race: int32): Option[RaceInfo] =
  if race < 0: return none(RaceInfo)
  let t = r.sheet("racialtypes")
  if t.isNone or int(race) >= t.get().len: return none(RaceInfo)
  let s = t.get()
  let label = s[race, "Label", ""]
  if label.len == 0: return none(RaceInfo)
  var info = RaceInfo(id: race, label: label,
    featsTable: s[race, "FeatsTable", ""].toLowerAscii,
    extraFeatsFirstLevel: intCell(s, race, "ExtraFeatsAtFirstLevel", 0),
    extraSkillPointsPerLevel: intCell(s, race, "ExtraSkillPointsPerLevel", 0),
    firstLevelSkillPointsMult:
      intCell(s, race, "FirstLevelSkillPointsMultiplier", 4),
    normalFeatEveryNthLevel: intCell(s, race, "NormalFeatEveryNthLevel", 3),
    numberNormalFeatsEveryNthLevel:
      intCell(s, race, "NumberNormalFeatsEveryNthLevel", 1),
    skillPointModifierAbility:
      abilityFromName(s[race, "SkillPointModifierAbility", "INT"]))
  info.appearance = intCell(s, race, "Appearance", 0)
  info.adjustments = [
    intCell(s, race, "StrAdjust", 0), intCell(s, race, "DexAdjust", 0),
    intCell(s, race, "ConAdjust", 0), intCell(s, race, "IntAdjust", 0),
    intCell(s, race, "WisAdjust", 0), intCell(s, race, "ChaAdjust", 0)]
  some(info)

proc sizeCategoryForRace*(r: Rules, race: int32): int32 =
  ## Size category from the race's `appearance.2da` row; 0 when unknown.
  if r == nil: return 0
  let ri = r.raceInfo(race)
  if ri.isNone: return 0
  let t = r.sheet("appearance")
  if t.isNone: return 0
  let s = t.get()
  if ri.get().appearance < 0 or int(ri.get().appearance) >= s.len: return 0
  max(0'i32, intCell(s, ri.get().appearance, "SIZECATEGORY", 0))

proc classInfo*(r: Rules, classId: int32): Option[ClassInfo] =
  if classId < 0: return none(ClassInfo)
  let t = r.sheet("classes")
  if t.isNone or int(classId) >= t.get().len: return none(ClassInfo)
  let s = t.get()
  let label = s[classId, "Label", ""]
  if label.len == 0: return none(ClassInfo)
  some(ClassInfo(
    id: classId, label: label,
    hitDie: intCell(s, classId, "HitDie", 0),
    attackTable: s[classId, "AttackBonusTable", ""].toLowerAscii,
    savingThrowTable: s[classId, "SavingThrowTable", ""].toLowerAscii,
    skillsTable: s[classId, "SkillsTable", ""].toLowerAscii,
    featsTable: s[classId, "FeatsTable", ""].toLowerAscii,
    bonusFeatsTable: s[classId, "BonusFeatsTable", ""].toLowerAscii,
    skillPointBase: intCell(s, classId, "SkillPointBase", 0),
    spellGainTable: s[classId, "SpellGainTable", ""].toLowerAscii,
    spellKnownTable: s[classId, "SpellKnownTable", ""].toLowerAscii,
    playerClass: intCell(s, classId, "PlayerClass", 0) != 0,
    spellCaster: intCell(s, classId, "SpellCaster", 0) != 0,
    primaryAbil: s[classId, "PrimaryAbil", ""]))

proc isValidClass*(r: Rules, classId: int32): bool =
  r.classInfo(classId).isSome

proc skillInfo*(r: Rules, skillId: int32): Option[SkillInfo] =
  if skillId < 0: return none(SkillInfo)
  let t = r.sheet("skills")
  if t.isNone or int(skillId) >= t.get().len: return none(SkillInfo)
  let s = t.get()
  let label = s[skillId, "Label", ""]
  if label.len == 0: return none(SkillInfo)
  some(SkillInfo(
    id: skillId, label: label,
    keyAbility: abilityFromName(s[skillId, "KeyAbility", ""]),
    untrained: intCell(s, skillId, "Untrained", 0) != 0,
    allClassesCanUse: intCell(s, skillId, "AllClassesCanUse", 0) != 0))

proc spellInfo*(r: Rules, spellId: int32): Option[SpellInfo] =
  if spellId < 0: return none(SpellInfo)
  let t = r.sheet("spells")
  if t.isNone or int(spellId) >= t.get().len: return none(SpellInfo)
  let s = t.get()
  let label = s[spellId, "Label", ""]
  if label.len == 0: return none(SpellInfo)
  some(SpellInfo(id: spellId, label: label,
    school: s[spellId, "School", ""],
    impactScript: s[spellId, "ImpactScript", ""]))

# ---- character queries ----

proc totalLevel*(ch: Character): int32 =
  for c in ch.classes: result += max(0'i32, c.level)

proc levelByClass*(ch: Character, classId: int32): int32 =
  for c in ch.classes:
    if c.classId == classId: result += max(0'i32, c.level)

proc classByPosition*(ch: Character, pos: int32): int32 =
  ## 1-based class position (legacy argument convention); ClassInvalid when
  ## absent. newnw does not cap the number of classes.
  if pos < 1 or int(pos) > ch.classes.len: return ClassInvalid
  ch.classes[int(pos - 1)].classId

proc levelByPosition*(ch: Character, pos: int32): int32 =
  if pos < 1 or int(pos) > ch.classes.len: return 0
  max(0'i32, ch.classes[int(pos - 1)].level)

proc baseAttackBonus*(r: Rules, ch: Character): int32 =
  for c in ch.classes:
    if c.level <= 0: continue
    let ci = r.classInfo(c.classId)
    if ci.isNone or ci.get().attackTable.len == 0: continue
    let t = r.sheet(ci.get().attackTable)
    if t.isNone: continue
    let row = levelRow(t.get(), c.level)
    if row >= 0: result += intCell(t.get(), row, "BAB", 0)

proc savingThrowBase*(r: Rules, ch: Character,
                      kind: SavingThrowKind): int32 =
  let col = case kind
    of stFort: "FortSave"
    of stReflex: "RefSave"
    of stWill: "WillSave"
  for c in ch.classes:
    if c.level <= 0: continue
    let ci = r.classInfo(c.classId)
    if ci.isNone or ci.get().savingThrowTable.len == 0: continue
    let t = r.sheet(ci.get().savingThrowTable)
    if t.isNone: continue
    let row = levelRow(t.get(), c.level)
    if row >= 0: result += intCell(t.get(), row, col, 0)

proc savingThrow*(r: Rules, ch: Character, kind: SavingThrowKind): int32 =
  ## Base saves from the class tables plus the governing ability modifier
  ## (Fort CON, Reflex DEX, Will WIS).
  let ability = case kind
    of stFort: int32(abCon.ord)
    of stReflex: int32(abDex.ord)
    of stWill: int32(abWis.ord)
  savingThrowBase(r, ch, kind) + abilityModifier(ch.abilityScore(ability))

proc skillIsClassSkill*(r: Rules, ch: Character, skillId: int32,
                        extraClassId: int32 = -1): bool =
  ## True when any of the character's classes lists the skill as a class
  ## skill (ClassSkill=1 in its SkillsTable); `extraClassId` lets level-up
  ## test the class being added before it is committed.
  var classIds: seq[int32] = @[]
  for c in ch.classes: classIds.add c.classId
  if extraClassId >= 0: classIds.add extraClassId
  for classId in classIds:
    let ci = r.classInfo(classId)
    if ci.isNone or ci.get().skillsTable.len == 0: continue
    let t = r.sheet(ci.get().skillsTable)
    if t.isNone: continue
    let s = t.get()
    for row in 0 ..< s.len:
      let idx = intCell(s, row, "SkillIndex", -1)
      let hit = if idx >= 0: idx == skillId else: row == int(skillId)
      if hit and intCell(s, row, "ClassSkill", 0) != 0: return true

proc skillRankCost*(r: Rules, ch: Character, skillId: int32): int32 =
  ## Class skill 1 point per rank, cross-class 2.
  if r.skillIsClassSkill(ch, skillId): 1 else: 2

proc maxSkillRank*(r: Rules, ch: Character, skillId: int32): int32 =
  ## Classic 3.5 rule: level+3 for class skills, half that for cross-class.
  let lv = ch.totalLevel
  if r.skillIsClassSkill(ch, skillId): lv + 3 else: (lv + 3) div 2

proc skillRanks*(ch: Character, skillId: int32): int32 =
  ch.baseSkills.getOrDefault(skillId, 0)

proc skillRank*(r: Rules, ch: Character, skillId: int32,
                base = false): int32 =
  ## GetSkillRank semantics: -1 for a skill that does not exist, otherwise
  ## base ranks, plus the key-ability modifier when `base` is false.
  let si = r.skillInfo(skillId)
  if si.isNone: return -1
  let ranks = ch.baseSkills.getOrDefault(skillId, 0)
  if base: return ranks
  let bonus = if si.get().keyAbility >= 0:
    abilityModifier(ch.abilityScore(si.get().keyAbility)) else: 0
  let effBonus = if ch.effectSkills.len > 0:
    ch.effectSkills.getOrDefault(skillId, 0) else: 0
  let itemBonus = if ch.itemSkills.len > 0:
    ch.itemSkills.getOrDefault(skillId, 0) else: 0
  ranks + bonus + effBonus + itemBonus

proc hasSkill*(r: Rules, ch: Character, skillId: int32): bool =
  ## GetHasSkill: usable skill - trained (rank > 0) or usable untrained.
  let si = r.skillInfo(skillId)
  if si.isNone: return false
  ch.baseSkills.getOrDefault(skillId, 0) > 0 or si.get().untrained

# ---- spells / powers tables ----

proc spellLevelsFromTable(r: Rules, sheetName: string,
                          level: int32): seq[int32] =
  ## 10-element per-spell-level counts from a cls_spgn_*/cls_spkn_* sheet;
  ## empty when the class has no such table.
  if sheetName.len == 0: return @[]
  let t = r.sheet(sheetName)
  if t.isNone: return @[]
  let s = t.get()
  let row = levelRow(s, level)
  if row < 0: return @[]
  result = newSeq[int32](10)
  for i in 0 ..< 10:
    result[i] = intCell(s, row, "SpellLevel" & $i, 0)

proc spellGain*(r: Rules, classId, classLevel: int32): seq[int32] =
  ## Spells per day (spell gain table) at a class level; empty for classes
  ## without a spell gain table.
  let ci = r.classInfo(classId)
  if ci.isNone: return @[]
  r.spellLevelsFromTable(ci.get().spellGainTable, classLevel)

proc spellKnown*(r: Rules, classId, classLevel: int32): seq[int32] =
  ## Spells known (spontaneous casters) at a class level; empty when absent.
  let ci = r.classInfo(classId)
  if ci.isNone: return @[]
  r.spellLevelsFromTable(ci.get().spellKnownTable, classLevel)

proc findColumn(s: TwoDA, name: string): string =
  let want = name.strip.toLowerAscii
  for c in s.columns:
    if c.strip.toLowerAscii == want: return c

proc spellColumnForClass*(r: Rules, classId: int32): string =
  ## Column of spells.2da listing the class's spell levels. Base wizard and
  ## sorcerer share Wiz_Sorc; PRC8 adds a column per prestige/caster class.
  let ci = r.classInfo(classId)
  if ci.isNone: return ""
  let t = r.sheet("spells")
  if t.isNone: return ""
  let label = ci.get().label
  result = findColumn(t.get(), label)
  if result.len == 0 and label.toLowerAscii in ["wizard", "sorcerer"]:
    result = findColumn(t.get(), "Wiz_Sorc")

proc spellsForClass*(r: Rules, classId, spellLevel: int32): seq[int32] =
  ## Spells.2da row ids a class can cast at `spellLevel` (0..9), ascending.
  if spellLevel < 0 or spellLevel > 9: return @[]
  let col = r.spellColumnForClass(classId)
  if col.len == 0: return @[]
  let t = r.sheet("spells")
  if t.isNone: return @[]
  let s = t.get()
  for row in 0 ..< s.len:
    if parseIntCell(s[row, col, ""], -1) == spellLevel:
      result.add int32(row)

proc spellLevelForClass*(r: Rules, classId, spellId: int32): int32 =
  ## Spell level of `spellId` for `classId`, -1 when not on its list.
  if spellId < 0: return -1
  let col = r.spellColumnForClass(classId)
  if col.len == 0: return -1
  let t = r.sheet("spells")
  if t.isNone or int(spellId) >= t.get().len: return -1
  parseIntCell(t.get()[spellId, col, ""], -1)

# ---- character creation and level-up ----

proc newCharacter*(r: Rules, race: int32 = 6,
                   abilities: array[6, int32] = DefaultAbilities,
                   gender: int32 = 0, goodEvil: int32 = 50,
                   lawChaos: int32 = 50): Character =
  ## Creates a character sheet. `abilities` are pre-racial base scores; the
  ## race's adjustments are added here and land in baseAbilities.
  result = Character(race: race, gender: gender,
    alignment: [goodEvil, lawChaos],
    baseAbilities: abilities, sizeCategory: SizeMedium,
    baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](), feats: @[], classes: @[])
  let ri = r.raceInfo(race)
  if ri.isSome:
    for i in 0 ..< 6: result.baseAbilities[i] += ri.get().adjustments[i]
    let app = r.sheet("appearance")
    if app.isSome:
      let s = app.get()
      if ri.get().appearance >= 0 and ri.get().appearance < s.len:
        let sz = intCell(s, ri.get().appearance, "SIZECATEGORY", 0)
        if sz > 0: result.sizeCategory = sz

proc addClassLevel*(r: Rules, ch: var Character, classId: int32,
                    opts: LevelUpOptions = LevelUpOptions()): LevelUpResult =
  ## Adds one class level deterministically: HP (max at first character
  ## level, then average d/2+1, plus CON), skill point budget, feat slots
  ## (normal + racial first-level extra + class bonus table), automatic
  ## racial/class feats, ability increase every 4 character levels, and the
  ## class's spell gain/known rows. Raises ValueError on invalid input and
  ## leaves `ch` unchanged.
  let ci = r.classInfo(classId)
  if ci.isNone:
    raise newException(ValueError, "unknown class id " & $classId)
  if opts.hpGain < 0:
    raise newException(ValueError, "hpGain must be >= 0")

  let beforeTotal = ch.totalLevel
  let firstLevel = beforeTotal == 0
  let afterTotal = beforeTotal + 1
  var newClassLevel = 1'i32
  var existingIdx = -1
  for i, c in ch.classes:
    if c.classId == classId:
      existingIdx = i
      newClassLevel = c.level + 1
      break

  let info = ci.get()
  let ri = r.raceInfo(ch.race)
  let race = if ri.isSome: ri.get() else: RaceInfo(
    skillPointModifierAbility: int32(abInt.ord), normalFeatEveryNthLevel: 3,
    numberNormalFeatsEveryNthLevel: 1, firstLevelSkillPointsMult: 4)

  # HP
  let conMod = abilityModifier(ch.abilityScore(abCon))
  var hpGain = opts.hpGain
  if hpGain == 0:
    hpGain = if firstLevel: info.hitDie + conMod
             else: info.hitDie div 2 + 1 + conMod
  hpGain = max(1'i32, hpGain)

  # Skill point budget
  let skillAbil = if race.skillPointModifierAbility >= 0:
    race.skillPointModifierAbility else: int32(abInt.ord)
  let perLevel = max(1'i32, info.skillPointBase +
    abilityModifier(ch.abilityScore(skillAbil)) +
    race.extraSkillPointsPerLevel)
  let mult = if firstLevel and race.firstLevelSkillPointsMult > 0:
    race.firstLevelSkillPointsMult else: 1
  let skillBudget = perLevel * mult

  # Validate skill picks before mutating anything.
  var spent = 0'i32
  for (skillId, ranks) in opts.skillPicks:
    if ranks <= 0:
      raise newException(ValueError, "skill ranks must be positive")
    let unit = if r.skillIsClassSkill(ch, skillId, classId): 1 else: 2
    spent += int32(unit) * ranks
  if spent > skillBudget:
    raise newException(ValueError, "skill picks cost " & $spent &
      " > budget " & $skillBudget)

  # Feat slots and automatic feats
  var slots = 0'i32
  let nth = max(1'i32, race.normalFeatEveryNthLevel)
  if afterTotal == 1 or afterTotal mod nth == 0:
    slots += max(1'i32, race.numberNormalFeatsEveryNthLevel)
  if afterTotal == 1:
    slots += max(0'i32, race.extraFeatsFirstLevel)
  # Class bonus feat table: row = class level - 1, non-zero = a slot.
  if info.bonusFeatsTable.len > 0:
    let bt = r.sheet(info.bonusFeatsTable)
    if bt.isSome:
      let row = int(newClassLevel - 1)
      if row >= 0 and row < bt.get().len and
         intCell(bt.get(), row, "Bonus", 0) != 0:
        slots += 1
  if opts.featPicks.len > int(slots):
    raise newException(ValueError, "feat picks " & $opts.featPicks.len &
      " > slots " & $slots)

  let abilityDue = afterTotal mod 4 == 0
  var abilityIncreased = false
  if opts.abilityIncrease.isSome and not abilityDue:
    raise newException(ValueError,
      "ability increase only due every 4th character level")

  # Commit mutations.
  if existingIdx >= 0:
    ch.classes[existingIdx].level = newClassLevel
  else:
    ch.classes.add ClassLevel(classId: classId, level: 1)
  ch.maxHp += hpGain
  ch.currentHp += hpGain
  if ch.currentHp > ch.maxHp: ch.currentHp = ch.maxHp

  if opts.skillPicks.len > 0:
    if ch.baseSkills.len == 0: ch.baseSkills = initTable[int32, int32]()
    for (skillId, ranks) in opts.skillPicks:
      ch.baseSkills[skillId] = ch.baseSkills.getOrDefault(skillId, 0) + ranks

  var autoFeats: seq[int32] = @[]
  if afterTotal == 1 and race.featsTable.len > 0:
    let rt = r.sheet(race.featsTable)
    if rt.isSome:
      let s = rt.get()
      for row in 0 ..< s.len:
        let feat = intCell(s, row, "FeatIndex", -1)
        if feat >= 0:
          autoFeats.add feat
          if feat notin ch.feats: ch.feats.add feat
  if info.featsTable.len > 0:
    let ft = r.sheet(info.featsTable)
    if ft.isSome:
      let s = ft.get()
      for row in 0 ..< s.len:
        if intCell(s, row, "GrantedOnLevel", -1) == newClassLevel:
          let feat = intCell(s, row, "FeatIndex", -1)
          if feat >= 0:
            autoFeats.add feat
            if feat notin ch.feats: ch.feats.add feat

  var picksApplied: seq[int32] = @[]
  for feat in opts.featPicks:
    ch.feats.add feat
    picksApplied.add feat

  if abilityDue and opts.abilityIncrease.isSome:
    ch.baseAbilities[opts.abilityIncrease.get().ord] += 1
    abilityIncreased = true

  result = LevelUpResult(
    classId: classId, classLevel: newClassLevel, characterLevel: afterTotal,
    hitPointsGained: hpGain, skillPoints: skillBudget,
    skillPointsSpent: spent, skillPointsRemaining: skillBudget - spent,
    featSlots: slots, featPicksApplied: picksApplied, autoFeats: autoFeats,
    abilityIncreaseDue: abilityDue, abilityIncreased: abilityIncreased,
    spellGain: r.spellGain(classId, newClassLevel),
    spellKnown: r.spellKnown(classId, newClassLevel))

# ---- natives ----

proc charAt(ctx: EngineCtx, raw: uint32): Option[Character] =
  let id = resolveObj(ctx, raw)
  if ctx.chars.hasKey(id): some(ctx.chars[id]) else: none(Character)

proc charKey(ctx: EngineCtx, raw: uint32): uint32 =
  let id = resolveObj(ctx, raw)
  if ctx.chars.hasKey(id): id else: 0

proc installCharacterNatives*(vm: Vm, ctx: EngineCtx, rules: Rules) =
  ## Character query natives (M2.2). IDs/arg counts from nwscript.nss
  ## (base 8193.37-17). Objects without a character sheet answer with the
  ## neutral defaults documented in formats/characters.md.
  vm.defineNative(49'u16, "GetCurrentHitPoints", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      let c = charAt(ctx, args[0].objVal)
      if c.isSome: return vmInt(c.get().currentHp)
      if ctx.combat.hasKey(id): return vmInt(ctx.combat[id].hp)
      vmInt(0))
  vm.defineNative(50'u16, "GetMaxHitPoints", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      let c = charAt(ctx, args[0].objVal)
      if c.isSome: return vmInt(c.get().maxHp)
      if ctx.combat.hasKey(id): return vmInt(ctx.combat[id].maxHp)
      vmInt(0))
  vm.defineNative(107'u16, "GetRacialType", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: c.get().race else: RaceInvalid))
  vm.defineNative(125'u16, "GetGoodEvilValue", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: c.get().alignment[0] else: 50))
  vm.defineNative(126'u16, "GetAlignmentLawChaos", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      let v = if c.isSome: c.get().alignment[1] else: 50
      vmInt(if v > 50: AlignmentLawful
            elif v < 50: AlignmentChaotic
            else: AlignmentNeutral))
  vm.defineNative(127'u16, "GetAlignmentGoodEvil", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      let v = if c.isSome: c.get().alignment[0] else: 50
      vmInt(if v > 50: AlignmentGood
            elif v < 50: AlignmentEvil
            else: AlignmentNeutral))
  # AdjustAlignment(201): ALIGNMENT_ALL(0), NEUTRAL(1), LAWFUL(2),
  # CHAOTIC(3), GOOD(4), EVIL(5); values 0..100, 100 = good/lawful.
  # Party-wide shift (bAllPartyMembers) is not applied: no party model.
  vm.defineNative(201'u16, "AdjustAlignment",
    @[nkObject, nkInt, nkInt, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = charKey(ctx, args[0].objVal)
      if id != 0:
        var c = ctx.chars[id]
        let shift = args[2].intVal
        template toward(v: int32, delta: int32): int32 =
          clamp(v + delta, 0'i32, 100'i32)
        template toNeutral(v: int32, delta: int32): int32 =
          let d = abs(delta)
          if v < 50: min(50'i32, v + d)
          elif v > 50: max(50'i32, v - d)
          else: v
        case args[1].intVal
        of 0:
          c.alignment[0] = toward(c.alignment[0], shift)
          c.alignment[1] = toward(c.alignment[1], shift)
        of 1:
          c.alignment[0] = toNeutral(c.alignment[0], shift)
          c.alignment[1] = toNeutral(c.alignment[1], shift)
        of 2: c.alignment[1] = toward(c.alignment[1], shift)
        of 3: c.alignment[1] = toward(c.alignment[1], -shift)
        of 4: c.alignment[0] = toward(c.alignment[0], shift)
        of 5: c.alignment[0] = toward(c.alignment[0], -shift)
        else: discard
        ctx.chars[id] = c
      vmInt(0))
  vm.defineNative(139'u16, "GetAbilityScore",
    @[nkObject, nkInt, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let ability = args[1].intVal
      if ability < 0 or ability > 5: return vmInt(0)
      let c = charAt(ctx, args[0].objVal)
      if c.isNone: return vmInt(10)
      vmInt(c.get().abilityScore(ability, args[2].intVal != 0)))
  vm.defineNative(140'u16, "GetIsDead", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      let c = charAt(ctx, args[0].objVal)
      var dead = c.isSome and c.get().currentHp <= 0
      if ctx.combat.hasKey(id) and ctx.combat[id].dead: dead = true
      vmInt(if dead: 1 else: 0))
  vm.defineNative(166'u16, "GetHitDice", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: c.get().totalLevel else: 0))
  vm.defineNative(285'u16, "GetHasFeat",
    @[nkInt, nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[1].objVal)
      let has = c.isSome and (args[0].intVal in c.get().feats or
                              args[0].intVal in c.get().itemFeats)
      vmInt(if has: 1 else: 0))
  vm.defineNative(286'u16, "GetHasSkill", @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[1].objVal)
      vmInt(if c.isSome and rules.hasSkill(c.get(), args[0].intVal): 1 else: 0))
  vm.defineNative(315'u16, "GetSkillRank",
    @[nkInt, nkObject, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[1].objVal)
      if c.isNone: return vmInt(-1)
      vmInt(rules.skillRank(c.get(), args[0].intVal,
                            args[2].intVal != 0)))
  vm.defineNative(331'u16, "GetAbilityModifier", @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let ability = args[0].intVal
      if ability < 0 or ability > 5: return vmInt(0)
      let c = charAt(ctx, args[1].objVal)
      let score = if c.isSome: c.get().abilityScore(ability) else: 10
      vmInt(abilityModifier(score)))
  vm.defineNative(341'u16, "GetClassByPosition", @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[1].objVal)
      vmInt(if c.isSome: classByPosition(c.get(), args[0].intVal)
            else: ClassInvalid))
  vm.defineNative(342'u16, "GetLevelByPosition", @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[1].objVal)
      vmInt(if c.isSome: levelByPosition(c.get(), args[0].intVal) else: 0))
  vm.defineNative(343'u16, "GetLevelByClass", @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[1].objVal)
      vmInt(if c.isSome: levelByClass(c.get(), args[0].intVal) else: 0))
  vm.defineNative(358'u16, "GetGender", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: c.get().gender else: 0))
  vm.defineNative(393'u16, "GiveXPToCreature", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = charKey(ctx, args[0].objVal)
      if id != 0:
        var c = ctx.chars[id]
        let before = c.xp
        c.xp = int32(max(0'i64, int64(c.xp) + int64(args[1].intVal)))
        ctx.chars[id] = c
        if ctx.onXpGained != nil and c.xp != before:
          ctx.onXpGained(int64(c.xp) - int64(before))
      vmInt(0))
  vm.defineNative(394'u16, "SetXP", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = charKey(ctx, args[0].objVal)
      if id != 0:
        var c = ctx.chars[id]
        let before = c.xp
        c.xp = max(0'i32, args[1].intVal)
        ctx.chars[id] = c
        if ctx.onXpGained != nil and c.xp != before:
          ctx.onXpGained(int64(c.xp) - int64(before))
      vmInt(0))
  vm.defineNative(395'u16, "GetXP", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: c.get().xp else: 0))
  vm.defineNative(479'u16, "GetCreatureSize", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let o = ctx.getObj(args[0].objVal)
      if o.kind != okCreature: return vmInt(SizeInvalid)
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: c.get().sizeCategory else: SizeMedium))
  vm.defineNative(490'u16, "GetSubRace", @[nkObject], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmString(if c.isSome: c.get().subRace else: ""))
  vm.defineNative(491'u16, "GetFortitudeSavingThrow", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: rules.savingThrow(c.get(), stFort) else: 0))
  vm.defineNative(492'u16, "GetWillSavingThrow", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: rules.savingThrow(c.get(), stWill) else: 0))
  vm.defineNative(493'u16, "GetReflexSavingThrow", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: rules.savingThrow(c.get(), stReflex) else: 0))
  vm.defineNative(699'u16, "GetBaseAttackBonus", @[nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = resolveObj(ctx, args[0].objVal)
      if ctx.combat.hasKey(id) and ctx.combat[id].babOverride >= 0:
        return vmInt(ctx.combat[id].babOverride)
      let c = charAt(ctx, args[0].objVal)
      vmInt(if c.isSome: rules.baseAttackBonus(c.get()) else: 0))
  vm.defineNative(937'u16, "SetCurrentHitPoints", @[nkObject, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = charKey(ctx, args[0].objVal)
      if id != 0:
        var c = ctx.chars[id]
        c.currentHp = min(max(0'i32, args[1].intVal), max(0'i32, c.maxHp))
        ctx.chars[id] = c
        if ctx.combat.hasKey(id):
          var st = ctx.combat[id]
          st.dead = c.currentHp <= 0
          ctx.combat[id] = st
      else:
        let rid = resolveObj(ctx, args[0].objVal)
        if ctx.combat.hasKey(rid):
          var st = ctx.combat[rid]
          st.hp = clamp(args[1].intVal, 0, max(0'i32, st.maxHp))
          st.dead = st.hp <= 0 and st.maxHp > 0
          ctx.combat[rid] = st
      vmInt(0))
