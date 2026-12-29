# newnw character/class rules (M2.2)

newnw-defined character sheet, level-up and character-native semantics.
Implementation: `src/newnw/rules.nim`, sheet types in `src/newnw/natives.nim`.
NWScript native IDs and argument counts stay NWN-compatible.

## Data as 2DA, no caps

Rules tables come from the live resman layer stack (base + haks + module +
override/development), read lazily and cached per `Rules` instance:
`racialtypes`, `classes`, `appearance`, `skills`, `spells`, `feat`,
`cls_atk_*`, `cls_savthr_*`, `cls_skill_*`, `cls_feat_*`, `cls_bfeat_*`,
`cls_spgn_*`, `cls_spkn_*`, `race_feat_*`. Nothing is baked into the binary.

- A character's classes are a `seq[ClassLevel]` in acquisition order: any
  number of classes (legacy 3-class cap gone) and any class row id
  (`classes.2da` row; PRC8 classes past base row 41 load like any other).
- Ability order is `ABILITY_*`: 0 STR, 1 DEX, 2 CON, 3 INT, 4 WIS, 5 CHA.
- `newCharacter(rules, race, abilities)` takes pre-racial base scores, adds
  the race's `StrAdjust..ChaAdjust` into `baseAbilities`, and reads the
  creature size (`CREATURE_SIZE_*`) from `appearance.2da.SIZECATEGORY` via
  the race's `Appearance` row. Alignment defaults to 50/50.

Ability modifier: `floor((score - 10) / 2)`. Total score = `baseAbilities` +
`abilityBonuses` + effect `effectAbility` + equipment `itemAbility` (M2.5);
`baseAbilities` are base scores.

## Derived statistics

- **BAB**: sum over classes of `BAB` in the class's `AttackBonusTable`; the
  row for class level L is row L-1 (clamped to the table's last row).
- **Saves**: sum over classes of `FortSave`/`RefSave`/`WillSave` in the
  class's `SavingThrowTable` (matched on the `Level` column), plus ability
  modifier: Fort CON, Reflex DEX, Will WIS.
- **Skills**: class skills are the union of `ClassSkill=1` rows (matched by
  `SkillIndex`) in each class's `SkillsTable`. Class skill cost is 1 point
  per rank, cross-class 2. Max rank is `level + 3` (class) or
  `(level + 3) / 2` (cross-class). `skillRank(base=FALSE)` adds the
  key-ability modifier from `skills.2da.KeyAbility`; unknown skill id → -1.
  `GetHasSkill` is true for a trained skill (rank > 0) or a skill with
  `Untrained=1` in `skills.2da`. Skill rank includes effect `effectSkills`
  and equipment `itemSkills` bonuses.
- **Feats**: a general feat slot at character level 1, then every
  `NormalFeatEveryNthLevel` (from `racialtypes`, default 3), taking
  `NumberNormalFeatsEveryNthLevel` slots (default 1). At character level 1
  add `ExtraFeatsAtFirstLevel` (human: 1) and auto-grant every feat in the
  race's `FeatsTable`. Class bonus feat slots come from `BonusFeatsTable`:
  row = class level - 1, a non-zero `Bonus` cell = one slot. Automatic class
  feats are rows of `FeatsTable` whose `GrantedOnLevel` equals the new class
  level.
- **Ability increases**: due every 4th character level (regardless of class),
  applied when the caller supplies `abilityIncrease` in `LevelUpOptions`.
- **HP**: deterministic — first character level `hitDie + CON mod`, later
  levels `hitDie / 2 + 1 + CON mod`, minimum 1 per level. `LevelUpOptions.hpGain > 0`
  overrides; 0 selects the deterministic default; negative raises.
- **Skill points**: `(SkillPointBase + SkillPointModifierAbility mod +
  ExtraSkillPointsPerLevel)`, minimum 1, multiplied by
  `FirstLevelSkillPointsMultiplier` (4) on the first character level. Skill
  picks costing more than the budget raise `ValueError`.
- **XP**: threshold for level L is `500 * L * (L - 1)` (level 1 = 0, level 2
  = 1,000, level 20 = 190,000, level 40 = 780,000), no cap. `levelForXp`
  returns the highest level reachable.

## Spells / powers tables

- `spellGain` / `spellKnown` read a class's `SpellGainTable` /
  `SpellKnownTable` row matched on the `Level` column and return a
  10-element vector of `SpellLevel0..9` counts (0 when absent). An empty
  seq means the class has no such table at all (non-caster).
- Spell lists come from `spells.2da`: the class's `Label` names its column;
  Wizard and Sorcerer share the `Wiz_Sorc` column. PRC8 adds one column per
  prestige/caster class (`Blackguard`, `Cultist`, ...).
- `spellsForClass(classId, spellLevel)` lists row ids (ascending);
  `spellLevelForClass` is the inverse (-1 when not on the list).

## Level-up (`addClassLevel`)

Validation happens before mutation: an invalid class id, negative `hpGain`,
skill picks over budget / non-positive ranks, more feat picks than slots,
or an ability increase when none is due raises `ValueError` and leaves the
character unchanged. Feat picks are appended as given (repeatable feats are
allowed by data); automatic feats are de-duplicated.

## Character natives

Sheets live in `EngineCtx.chars[objectId]`; destroying an object drops its
sheet. Objects without a sheet (plain creatures) answer neutral defaults;
non-creatures answer invalid values.

| ID | Native | Sheet semantics | No sheet |
|---:|---|---|---|
| 49 | `GetCurrentHitPoints` | current HP | 0 |
| 50 | `GetMaxHitPoints` | max HP | 0 |
| 107 | `GetRacialType` | `race` row | 28 (`RACIAL_TYPE_INVALID`) |
| 125 | `GetGoodEvilValue` | alignment[0] 0..100 | 50 |
| 126 | `GetAlignmentLawChaos` | >50 lawful(2), <50 chaotic(3), else neutral(1) | neutral |
| 127 | `GetAlignmentGoodEvil` | >50 good(4), <50 evil(5), else neutral(1) | neutral |
| 139 | `GetAbilityScore` | base or base+bonuses; invalid ability 0 | 10 |
| 140 | `GetIsDead` | current HP <= 0 | 0 |
| 166 | `GetHitDice` | total class levels | 0 |
| 285 | `GetHasFeat` | feat in list or equipment `itemFeats` (3rd arg ignored) | 0 |
| 286 | `GetHasSkill` | trained or untrained-usable | 0 |
| 315 | `GetSkillRank` | base ranks or ranks+key ability mod; -1 unknown skill | -1 |
| 331 | `GetAbilityModifier` | modifier of total score | 0 |
| 341 | `GetClassByPosition` | 1-based position, else 255 (`CLASS_TYPE_INVALID`) | 255 |
| 342 | `GetLevelByPosition` | 1-based position level, else 0 | 0 |
| 343 | `GetLevelByClass` | summed levels in class id | 0 |
| 358 | `GetGender` | stored gender | 0 |
| 393 | `GiveXPToCreature` | add XP (clamped >= 0) | no-op |
| 394 | `SetXP` | set XP (clamped >= 0) | no-op |
| 395 | `GetXP` | stored XP | 0 |
| 479 | `GetCreatureSize` | `sizeCategory` | 3 (medium) for creatures, 0 otherwise |
| 490 | `GetSubRace` | stored string | "" |
| 491 | `GetFortitudeSavingThrow` | total Fort save | 0 |
| 492 | `GetWillSavingThrow` | total Will save | 0 |
| 493 | `GetReflexSavingThrow` | total Reflex save | 0 |
| 699 | `GetBaseAttackBonus` | BAB summed from class tables | 0 |
| 937 | `SetCurrentHitPoints` | clamp to 0..maxHp (0 = dead) | no-op |
| 201 | `AdjustAlignment` | shift good/evil or law/chaos (ALL/NEUTRAL/LAWFUL/CHAOTIC/GOOD/EVIL), clamp 0..100 | no-op |

`AdjustAlignment` values: alignment[0] good/evil, alignment[1] law/chaos,
100 = good/lawful. `ALIGNMENT_NEUTRAL` pulls both axes toward 50 without
crossing; `ALIGNMENT_ALL` adds the signed shift to both. Party-wide shift
(`bAllPartyMembers`) is not applied (no party model).

`World` installs these natives when constructed with a `Rules` instance;
the fixture runner builds rules from its resman stack
(`newRulesFromResman`), so PRC8 2DA overrides apply automatically.
