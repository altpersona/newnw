## Combat core (M2.3): deterministic dice/RNG, attack bonus and AC, attack
## resolution (natural 1/20, crit threat/confirm, damage), saving throws
## with immunity, skill checks, damage mitigation (immunity/resistance/DR),
## death/HP bookkeeping and base-item weapon profiles.
##
## Pure rules live here; the event loop, attack scheduling, event-script
## dispatch and native registration live in `world.nim`.

import std/[math, options, strutils, tables]

import neverwinter/twoda
import newnw/[natives, rules]

const
  DefaultCombatSeed* = 0x9E3779B97F4A7C15'u64

  DamageTypeNone* = 0
  DamageTypeBludgeoning* = 1
  DamageTypePiercing* = 2
  DamageTypeSlashing* = 4
  DamageTypeMagical* = 8
  DamageTypeAcid* = 16
  DamageTypeCold* = 32
  DamageTypeDivine* = 64
  DamageTypeElectrical* = 128
  DamageTypeFire* = 256
  DamageTypeNegative* = 512
  DamageTypePositive* = 1024
  DamageTypeSonic* = 2048

  ImmunityTypeNone* = 0
  ImmunityTypeMindSpells* = 1
  ImmunityTypePoison* = 2
  ImmunityTypeDisease* = 3
  ImmunityTypeFear* = 4
  ImmunityTypeTrap* = 5
  ImmunityTypeParalysis* = 6
  ImmunityTypeDeath* = 32
  ImmunityTypeCriticalHit* = 31

  ActionInvalid* = 65535
  ActionAttackObject* = 3

  AcDodgeBonus* = 0
  AcNaturalBonus* = 1
  AcArmourEnchantmentBonus* = 2
  AcShieldEnchantmentBonus* = 3
  AcDeflectionBonus* = 4

type
  AttackRoll* = object
    attackRoll*: int32       # natural d20
    total*: int32
    targetAc*: int32
    hit*: bool
    threat*: bool
    confirmRoll*: int32
    confirmed*: bool
    crit*: bool
    damage*: int32
    damageType*: int32

  DamageResult* = object
    requested*: int32
    applied*: int32
    absorbed*: int32         # damage taken by temporary hit points
    immune*: bool
    resisted*: int32
    killed*: bool
    hpAfter*: int32

# ---- deterministic RNG (SplitMix64) ----

proc nextU64*(rng: var Rng): uint64 =
  rng.state += 0x9E3779B97F4A7C15'u64
  var z = rng.state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc nextInt*(rng: var Rng, n: int32): int32 =
  ## Uniform value in 0 ..< n (0 when n <= 0), rejection-sampled.
  if n <= 0: return 0
  let range = uint64(n)
  let threshold = (0'u64 - range) mod range
  var r = rng.nextU64()
  while r < threshold: r = rng.nextU64()
  int32(r mod range)

proc randomInt*(rng: var Rng, nMax: int32): int32 =
  ## NWScript Random(nMax): 0 ..< nMax (0 when nMax <= 0).
  rng.nextInt(nMax)

proc rollDie*(rng: var Rng, sides: int32): int32 =
  if sides <= 0: return 0
  1 + rng.nextInt(sides)

proc rollDice*(rng: var Rng, count, sides: int32): int32 =
  ## Sum of `count` dice with `sides` faces (0 when either is <= 0).
  if count <= 0 or sides <= 0: return 0
  for i in 0 ..< count: result += rng.rollDie(sides)

# ---- state and derived statistics ----

proc initCombatState*(): CombatState =
  CombatState(babOverride: -1, ac: AcModifiers(maxDex: -1),
              destroyable: true, raiseable: true, nextAttackMs: high(int64))

proc stateOf*(ctx: EngineCtx, id: uint32): CombatState =
  ## Read-only view: defaults when the object has no combat state yet.
  if ctx.combat.hasKey(id): ctx.combat[id] else: initCombatState()

proc stateFor*(ctx: EngineCtx, id: uint32): var CombatState =
  ## Mutable state (creates a default entry when absent).
  ctx.combat.mgetOrPut(id, initCombatState())

proc isCreature*(ctx: EngineCtx, id: uint32): bool =
  ctx.objects.hasKey(id) and ctx.objects[id].kind == okCreature

proc creatureDead*(ctx: EngineCtx, id: uint32): bool =
  if ctx.chars.hasKey(id) and ctx.chars[id].currentHp <= 0: return true
  if ctx.combat.hasKey(id) and ctx.combat[id].dead: return true
  false

proc currentHp*(ctx: EngineCtx, id: uint32): int32 =
  if ctx.chars.hasKey(id): ctx.chars[id].currentHp
  elif ctx.combat.hasKey(id): ctx.combat[id].hp
  else: 0

proc maxHp*(ctx: EngineCtx, id: uint32): int32 =
  if ctx.chars.hasKey(id): ctx.chars[id].maxHp
  elif ctx.combat.hasKey(id): ctx.combat[id].maxHp
  else: 0

proc setCurrentHp*(ctx: EngineCtx, id: uint32, value: int32) =
  if ctx.chars.hasKey(id):
    var ch = ctx.chars[id]
    ch.currentHp = clamp(value, 0, max(0'i32, ch.maxHp))
    ctx.chars[id] = ch
  elif ctx.objects.hasKey(id):
    var st = ctx.stateOf(id)
    st.hp = clamp(value, 0, max(0'i32, st.maxHp))
    ctx.combat[id] = st

proc creatureSize*(ctx: EngineCtx, id: uint32): int32 =
  if ctx.chars.hasKey(id): ctx.chars[id].sizeCategory
  elif ctx.isCreature(id): SizeMedium
  else: SizeInvalid

proc sizeModifier*(size: int32): int32 =
  ## 3.5 size modifier applied to both attack rolls and AC.
  case size
  of SizeTiny: 2
  of SizeSmall: 1
  of SizeLarge: -1
  of SizeHuge: -2
  else: 0

proc unarmedProfile*(size: int32): WeaponProfile =
  let (count, sides) = case size
    of SizeTiny, SizeSmall: (1'i32, 2'i32)
    of SizeLarge: (1'i32, 4'i32)
    of SizeHuge: (1'i32, 6'i32)
    else: (1'i32, 3'i32)
  WeaponProfile(diceCount: count, dieSides: sides,
                damageType: DamageTypeBludgeoning, critRange: 1,
                critMultiplier: 2)

proc parseCell(s: string, default: int32): int32 =
  let v = s.strip
  if v.len == 0 or v.contains('*'): return default
  try: int32(parseInt(v))
  except ValueError: default

proc weaponFromBaseItem*(r: Rules, baseItem: int32): Option[WeaponProfile] =
  ## Builds a weapon profile from baseitems.2da (NumDice, DieToRoll,
  ## CritThreat, CritHitMult, RangedWeapon, WeaponType -> damage type).
  ## None for invalid rows or non-weapons.
  if baseItem < 0 or r == nil: return none(WeaponProfile)
  let tOpt = r.sheet("baseitems")
  if tOpt.isNone or int(baseItem) >= tOpt.get().len: return none(WeaponProfile)
  let t = tOpt.get()
  let dice = parseCell(t[baseItem, "NumDice", ""], 0)
  let sides = parseCell(t[baseItem, "DieToRoll", ""], 0)
  if dice <= 0 or sides <= 0: return none(WeaponProfile)
  let wtype = parseCell(t[baseItem, "WeaponType", ""], 0)
  let dtype: int32 = case wtype
    of 1: DamageTypePiercing
    of 2: DamageTypeBludgeoning
    of 3: DamageTypeSlashing
    else: DamageTypeBludgeoning
  let critRange = max(1'i32, parseCell(t[baseItem, "CritThreat", ""], 1))
  let critMult = max(1'i32, parseCell(t[baseItem, "CritHitMult", ""], 2))
  let rangedRaw = t[baseItem, "RangedWeapon", ""].strip
  let ranged = rangedRaw.len > 0 and not rangedRaw.contains('*')
  some(WeaponProfile(diceCount: dice, dieSides: sides,
                     damageType: dtype, critRange: critRange,
                     critMultiplier: critMult, ranged: ranged))

proc effectiveWeapon*(ctx: EngineCtx, id: uint32): WeaponProfile =
  let st = ctx.stateOf(id)
  if st.equipHasWeapon and st.equipWeapon.dieSides > 0 and
     st.equipWeapon.diceCount > 0:
    result = st.equipWeapon
    if result.critRange <= 0: result.critRange = 1
    if result.critMultiplier <= 0: result.critMultiplier = 2
    if result.damageType == 0: result.damageType = DamageTypeBludgeoning
  elif st.weapon.dieSides > 0 and st.weapon.diceCount > 0:
    result = st.weapon
    if result.critRange <= 0: result.critRange = 1
    if result.critMultiplier <= 0: result.critMultiplier = 2
    if result.damageType == 0: result.damageType = DamageTypeBludgeoning
  else:
    result = unarmedProfile(ctx.creatureSize(id))

proc baseBab*(ctx: EngineCtx, rules: Rules, id: uint32): int32 =
  let st = ctx.stateOf(id)
  if st.babOverride >= 0: return st.babOverride
  if rules != nil and ctx.chars.hasKey(id):
    return rules.baseAttackBonus(ctx.chars[id])
  0

proc attackBonus*(ctx: EngineCtx, rules: Rules, id: uint32): int32 =
  ## Full attack bonus: BAB + STR (or DEX for ranged) + size + weapon +
  ## combat-state misc bonuses.
  if not ctx.isCreature(id): return 0
  let st = ctx.stateOf(id)
  let w = ctx.effectiveWeapon(id)
  var abilMod = 0'i32
  if ctx.chars.hasKey(id):
    let ch = ctx.chars[id]
    let abil = if w.ranged: int32(abDex.ord) else: int32(abStr.ord)
    abilMod = abilityModifier(ch.abilityScore(abil))
  baseBab(ctx, rules, id) + abilMod + sizeModifier(ctx.creatureSize(id)) +
    w.attackBonus + st.attackBonus + st.effectAttack + st.equipAttack

proc armorClass*(ctx: EngineCtx, rules: Rules, id: uint32): int32 =
  ## AC = 10 + armor/shield/natural/deflection/dodge/misc + DEX (capped)
  ## + size modifier.
  if not ctx.isCreature(id): return 0
  discard rules
  let st = ctx.stateOf(id)
  var dexMod = 0'i32
  if ctx.chars.hasKey(id):
    dexMod = abilityModifier(ctx.chars[id].abilityScore(abDex))
  if st.ac.maxDex >= 0 and dexMod > st.ac.maxDex: dexMod = st.ac.maxDex
  10 + st.ac.armor + st.ac.shield + st.ac.natural + st.ac.deflection +
    st.ac.dodge + st.ac.misc + st.effectAc + st.equipAc + dexMod +
    sizeModifier(ctx.creatureSize(id))

proc attackCount*(bab: int32): int32 =
  ## Iterative attacks per round: BAB 1-5 one, 6-10 two, 11-15 three, ...
  if bab <= 0: return 1
  1 + (bab - 1) div 5

proc savingThrowTotal*(ctx: EngineCtx, rules: Rules, id: uint32,
                       kind: SavingThrowKind): int32 =
  var total = 0'i32
  let st = ctx.stateOf(id)
  if ctx.chars.hasKey(id):
    let ch = ctx.chars[id]
    if rules != nil:
      total = rules.savingThrow(ch, kind)
    else:
      let abil = case kind
        of stFort: int32(abCon.ord)
        of stReflex: int32(abDex.ord)
        of stWill: int32(abWis.ord)
      total = abilityModifier(ch.abilityScore(abil))
  let bonus = case kind
    of stFort: st.fortBonus + st.effectFort + st.equipFort
    of stReflex: st.reflexBonus + st.effectReflex + st.equipReflex
    of stWill: st.willBonus + st.effectWill + st.equipWill
  total + bonus

proc skillTotal*(ctx: EngineCtx, rules: Rules, id: uint32,
                 skill: int32): int32 =
  ## GetSkillRank semantics: ranks + key-ability modifier (-1 unknown).
  if not ctx.chars.hasKey(id): return 0
  if rules != nil: return rules.skillRank(ctx.chars[id], skill)
  ctx.chars[id].baseSkills.getOrDefault(skill, 0) +
    (if ctx.chars[id].effectSkills.len > 0:
       ctx.chars[id].effectSkills.getOrDefault(skill, 0) else: 0) +
    (if ctx.chars[id].itemSkills.len > 0:
       ctx.chars[id].itemSkills.getOrDefault(skill, 0) else: 0)

proc initiativeRoll*(rng: var Rng, ctx: EngineCtx, id: uint32): int32 =
  var dexMod = 0'i32
  if ctx.chars.hasKey(id):
    dexMod = abilityModifier(ctx.chars[id].abilityScore(abDex))
  rng.rollDie(20) + dexMod

# ---- checks and damage ----

proc resolveAttack*(rng: var Rng, attackBonus, targetAc: int32,
                    weapon: WeaponProfile, damageBonus: int32 = 0): AttackRoll =
  ## Rolls one attack: natural 1 always misses, natural 20 always hits and
  ## threatens; a hit threatens a crit when the roll is within the weapon's
  ## crit range and confirms with a second attack roll vs AC. Damage rolls
  ## the weapon dice plus `damageBonus` (ability mod, misc), minimum 1, and
  ## multiplies the total on a confirmed crit.
  let w = if weapon.dieSides > 0: weapon else: WeaponProfile(
    diceCount: 1, dieSides: 3, damageType: DamageTypeBludgeoning,
    critRange: 1, critMultiplier: 2)
  result.attackRoll = rng.rollDie(20)
  result.total = result.attackRoll + attackBonus
  result.targetAc = targetAc
  result.damageType = w.damageType
  let threatMin = 21 - max(1'i32, w.critRange)
  if result.attackRoll == 1:
    result.hit = false
  elif result.attackRoll == 20:
    result.hit = true
    result.threat = result.attackRoll >= threatMin
  else:
    result.hit = result.total >= targetAc
    result.threat = result.hit and result.attackRoll >= threatMin
  if result.threat:
    result.confirmRoll = rng.rollDie(20)
    result.confirmed = result.confirmRoll != 1 and
      (result.confirmRoll == 20 or result.confirmRoll + attackBonus >= targetAc)
  if result.hit:
    result.crit = result.confirmed
    var dmg = w.flatDamage + damageBonus
    for i in 0 ..< max(0'i32, w.diceCount):
      dmg += rng.rollDie(max(1'i32, w.dieSides))
    dmg = max(1'i32, dmg)
    if result.crit: dmg *= max(1'i32, w.critMultiplier)
    result.damage = dmg

proc savingThrowCheck*(rng: var Rng, total, dc: int32): int32 =
  ## 1 on success, 0 on failure; natural 1 fails, natural 20 succeeds.
  let roll = rng.rollDie(20)
  if roll == 1: return 0
  if roll == 20: return 1
  if roll + total >= dc: 1 else: 0

proc synergySaveImmunity(saveType: int32): int32 =
  ## SAVING_THROW_TYPE_* -> IMMUNITY_TYPE_* where the two notions overlap.
  case saveType
  of 1: ImmunityTypeMindSpells
  of 2: ImmunityTypePoison
  of 3: ImmunityTypeDisease
  of 4: ImmunityTypeFear
  of 11: ImmunityTypeDeath
  of 14: ImmunityTypeTrap
  of 20: ImmunityTypeParalysis
  else: 0

proc savingThrowNative*(rng: var Rng, ctx: EngineCtx, rules: Rules,
                        targetId: uint32, kind: SavingThrowKind,
                        dc, saveType: int32): int32 =
  ## NWScript saves: 0 fail, 1 success, 2 immune to the save type.
  if not ctx.isCreature(targetId): return 0
  let imm = synergySaveImmunity(saveType)
  if imm > 0:
    let st = ctx.stateOf(targetId)
    if ((st.immunityMask or st.effectImmunityMask) and (1'u64 shl imm)) != 0:
      return 2
  savingThrowCheck(rng, savingThrowTotal(ctx, rules, targetId, kind), dc)

proc skillCheck*(rng: var Rng, total, dc: int32): bool =
  rng.rollDie(20) + total >= dc

proc applyDamage*(ctx: EngineCtx, targetId: uint32, amount: int32,
                  dtype: int32, power: int32 = 0): DamageResult =
  ## Applies raw damage to a creature after percent immunity, per-type
  ## resistance and damage reduction. Marks death at 0 HP and clears combat
  ## target state. Sheetless creatures get a 1 HP pool on first damage
  ## (or their configured combat-state HP).
  result.requested = max(0'i32, amount)
  if amount <= 0 or not ctx.isCreature(targetId): return
  if creatureDead(ctx, targetId): return
  var st = ctx.stateFor(targetId)
  st.lastDamageTaken = initTable[int32, int32]()
  st.lastDamageTotal = 0
  var dmg = amount
  let immPct = clamp(max(max(st.damageImmunity.getOrDefault(dtype, 0),
                             st.effectDamageImmunity.getOrDefault(dtype, 0)),
                         st.equipDamageImmunity.getOrDefault(dtype, 0)),
                     0, 100)
  if immPct >= 100:
    result.immune = true
    dmg = 0
  elif immPct > 0:
    dmg = dmg * (100 - immPct) div 100
  let resist = max(0'i32, max(max(st.damageResistance.getOrDefault(dtype, 0),
                                  st.effectResistance.getOrDefault(dtype, 0)),
                              st.equipResistance.getOrDefault(dtype, 0)))
  if resist > 0 and dmg > 0:
    let cut = min(resist, dmg)
    dmg -= cut
    result.resisted += cut
  # Damage reduction applies to physical damage only (3.5/NWN). The
  # applicable DR is the largest of the state's DR, active effect DR and
  # equipment DR whose power is not bypassed by `power`.
  if dmg > 0 and
     dtype in [DamageTypeBludgeoning, DamageTypePiercing, DamageTypeSlashing]:
    var dr = 0'i32
    if st.damageReduction > 0 and power < st.damageReductionPower:
      dr = max(dr, st.damageReduction)
    if st.effectDamageReduction > 0 and
       power < st.effectDamageReductionPower:
      dr = max(dr, st.effectDamageReduction)
    if st.equipDamageReduction > 0 and
       power < st.equipDamageReductionPower:
      dr = max(dr, st.equipDamageReduction)
    if dr > 0:
      let cut = min(dr, dmg)
      dmg -= cut
      result.resisted += cut
  result.applied = max(0'i32, dmg)
  if result.applied > 0:
    st.damageTaken[dtype] = st.damageTaken.getOrDefault(dtype, 0) + result.applied
    st.totalDamageTaken += result.applied
    st.lastDamageTaken[dtype] = result.applied
    st.lastDamageTotal = result.applied
    var hpLoss = result.applied
    if st.tempHp > 0:
      let absorbed = min(st.tempHp, hpLoss)
      st.tempHp -= absorbed
      hpLoss -= absorbed
      result.absorbed = absorbed
    if ctx.chars.hasKey(targetId):
      var ch = ctx.chars[targetId]
      ch.currentHp = max(0'i32, ch.currentHp - hpLoss)
      ctx.chars[targetId] = ch
    else:
      if st.maxHp <= 0:
        st.maxHp = 1
        st.hp = 1
      st.hp = max(0'i32, st.hp - hpLoss)
  if ctx.chars.hasKey(targetId):
    if ctx.chars[targetId].currentHp <= 0:
      st.dead = true
      result.killed = true
  else:
    if st.hp <= 0:
      st.dead = true
      result.killed = true
  if result.killed:
    st.inCombat = false
    st.attackTarget = 0
    st.attemptedTarget = 0
  ctx.combat[targetId] = st
  result.hpAfter = currentHp(ctx, targetId)

proc heal*(ctx: EngineCtx, targetId: uint32, amount: int32): int32 =
  ## Heals a living creature up to max HP; returns HP after. Dead targets
  ## stay at 0 (raising is an effect, M2.4).
  if amount <= 0 or not ctx.isCreature(targetId): return currentHp(ctx, targetId)
  if creatureDead(ctx, targetId): return currentHp(ctx, targetId)
  let before = currentHp(ctx, targetId)
  setCurrentHp(ctx, targetId, before + amount)
  currentHp(ctx, targetId)

proc killCreature*(ctx: EngineCtx, targetId: uint32): bool =
  ## Marks a creature dead (0 HP) and clears its combat targets. Returns
  ## false when the target is not a living creature.
  if not ctx.isCreature(targetId): return false
  if creatureDead(ctx, targetId): return true
  if ctx.chars.hasKey(targetId):
    var ch = ctx.chars[targetId]
    ch.currentHp = 0
    ctx.chars[targetId] = ch
  var st = ctx.stateFor(targetId)
  if not ctx.chars.hasKey(targetId):
    if st.maxHp <= 0: st.maxHp = 1
    st.hp = 0
  st.dead = true
  st.inCombat = false
  st.attackTarget = 0
  st.attemptedTarget = 0
  ctx.combat[targetId] = st
  true

proc raiseCreature*(ctx: EngineCtx, targetId: uint32, hp: int32 = 1): bool =
  ## Raises a dead creature to `hp` HP (clamped to max). Returns false if
  ## the target is not a creature; a living creature is left unchanged.
  if not ctx.isCreature(targetId): return false
  if not creatureDead(ctx, targetId): return true
  if ctx.chars.hasKey(targetId):
    var ch = ctx.chars[targetId]
    ch.currentHp = min(max(1'i32, hp), max(1'i32, ch.maxHp))
    ctx.chars[targetId] = ch
  var st = ctx.stateFor(targetId)
  if not ctx.chars.hasKey(targetId):
    if st.maxHp <= 0: st.maxHp = 1
    st.hp = min(max(1'i32, hp), max(1'i32, st.maxHp))
  st.dead = false
  ctx.combat[targetId] = st
  true
