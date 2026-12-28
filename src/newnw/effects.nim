## Effects system (M2.4): effect templates and applied instances, durations,
## stacking/priority/expiry, regeneration ticks, subtype persistence rules
## (rest/dispel/death), icons from effecticons.2da, and the NWScript effect
## natives. Implementation details and newnw-defined semantics are
## documented in `formats/effects.md`.
##
## Script-visible effect values (`effect`, ENGINE_STRUCTURE_0) are uint32
## handles into `EngineCtx.effects`. Removed applied instances are deleted;
## script templates stay until the module ends. Effects are plain data so
## M2.6 save/load can serialize them.

import std/[algorithm, math, options, strutils, tables]

import neverwinter/twoda
import newnw/[natives, nwvm, rules, combat]

const
  DurationTypeInstant* = 0
  DurationTypeTemporary* = 1
  DurationTypePermanent* = 2

  SubtypeInvalid* = 0
  SubtypeMagical* = 8
  SubtypeSupernatural* = 16
  SubtypeExtraordinary* = 24
  SubtypeUnyielding* = 32

  AcVsDamageTypeAll* = 4103

  EffectTypeInvalid* = 0
  EffectTypeDamageResistance* = 1
  EffectTypeRegenerate* = 3
  EffectTypeDamageReduction* = 7
  EffectTypeTemporaryHitpoints* = 9
  EffectTypeEntangle* = 11
  EffectTypeInvulnerable* = 12
  EffectTypeDeaf* = 13
  EffectTypeResurrection* = 14
  EffectTypeImmunity* = 15
  EffectTypeEnemyAttackBonus* = 17
  EffectTypeArcaneSpellFailure* = 18
  EffectTypeAreaOfEffect* = 20
  EffectTypeBeam* = 21
  EffectTypeCharmed* = 23
  EffectTypeConfused* = 24
  EffectTypeFrightened* = 25
  EffectTypeDominated* = 26
  EffectTypeParalyze* = 27
  EffectTypeDazed* = 28
  EffectTypeStunned* = 29
  EffectTypeSleep* = 30
  EffectTypePoison* = 31
  EffectTypeDisease* = 32
  EffectTypeCurse* = 33
  EffectTypeSilence* = 34
  EffectTypeTurned* = 35
  EffectTypeHaste* = 36
  EffectTypeSlow* = 37
  EffectTypeAbilityIncrease* = 38
  EffectTypeAbilityDecrease* = 39
  EffectTypeAttackIncrease* = 40
  EffectTypeAttackDecrease* = 41
  EffectTypeDamageIncrease* = 42
  EffectTypeDamageDecrease* = 43
  EffectTypeDamageImmunityIncrease* = 44
  EffectTypeDamageImmunityDecrease* = 45
  EffectTypeAcIncrease* = 46
  EffectTypeAcDecrease* = 47
  EffectTypeMovementSpeedIncrease* = 48
  EffectTypeMovementSpeedDecrease* = 49
  EffectTypeSavingThrowIncrease* = 50
  EffectTypeSavingThrowDecrease* = 51
  EffectTypeSpellResistanceIncrease* = 52
  EffectTypeSpellResistanceDecrease* = 53
  EffectTypeSkillIncrease* = 54
  EffectTypeSkillDecrease* = 55
  EffectTypeInvisibility* = 56
  EffectTypeImprovedInvisibility* = 57
  EffectTypeDarkness* = 58
  EffectTypeDispelMagicAll* = 59
  EffectTypeElementalShield* = 60
  EffectTypeNegativeLevel* = 61
  EffectTypePolymorph* = 62
  EffectTypeSanctuary* = 63
  EffectTypeTrueSeeing* = 64
  EffectTypeSeeInvisible* = 65
  EffectTypeTimeStop* = 66
  EffectTypeBlindness* = 67
  EffectTypeSpellLevelAbsorption* = 68
  EffectTypeDispelMagicBest* = 69
  EffectTypeUltravision* = 70
  EffectTypeMissChance* = 71
  EffectTypeConcealment* = 72
  EffectTypeSpellImmunity* = 73
  EffectTypeVisualEffect* = 74
  EffectTypeDisappearAppear* = 75
  EffectTypeSwarm* = 76
  EffectTypeTurnResistanceDecrease* = 77
  EffectTypeTurnResistanceIncrease* = 78
  EffectTypePetrify* = 79
  EffectTypeCutsceneParalyze* = 80
  EffectTypeEthereal* = 81
  EffectTypeSpellFailure* = 82
  EffectTypeCutsceneGhost* = 83
  EffectTypeCutsceneImmobilize* = 84
  EffectTypeRunScript* = 85
  EffectTypeIcon* = 86
  EffectTypePacify* = 87
  EffectTypeBonusFeat* = 88
  EffectTypeTimeStopImmunity* = 89
  EffectTypeForceWalk* = 90
  EffectTypeAppear* = 91
  EffectTypeCutsceneDominated* = 92
  EffectTypeDamage* = 93
  EffectTypeDeath* = 94
  EffectTypeDisappear* = 95
  EffectTypeHeal* = 96
  EffectTypeHitPointChangeWhenDying* = 97
  EffectTypeKnockdown* = 98
  EffectTypeModifyAttacks* = 99
  EffectTypeSummonCreature* = 100
  EffectTypeTaunt* = 101
  EffectTypeWounding* = 102
  EffectTypeDamageShield* = 103   # newnw internal (no nwscript constant)

  # Immunity types (IMMUNITY_TYPE_*) used by effect gating.
  ImmunityMindSpells = 1
  ImmunityPoison = 2
  ImmunityDisease = 3
  ImmunityFear = 4
  ImmunityTrap = 5
  ImmunityParalysis = 6
  ImmunityBlindness = 7
  ImmunityDeafness = 8
  ImmunitySlow = 9
  ImmunityEntangle = 10
  ImmunitySilence = 11
  ImmunityStun = 12
  ImmunitySleep = 13
  ImmunityCharm = 14
  ImmunityDominate = 15
  ImmunityConfused = 16
  ImmunityCursed = 17
  ImmunityDazed = 18
  ImmunityAbilityDecrease = 19
  ImmunityAttackDecrease = 20
  ImmunityDamageDecrease = 21
  ImmunityDamageImmunityDecrease = 22
  ImmunityAcDecrease = 23
  ImmunityMovementSpeedDecrease = 24
  ImmunitySavingThrowDecrease = 25
  ImmunitySpellResistanceDecrease = 26
  ImmunitySkillDecrease = 27
  ImmunityKnockdown = 28
  ImmunityNegativeLevel = 29
  ImmunityCriticalHit = 31
  ImmunityDeath = 32

proc getInt(e: Effect, i: int, def: int32 = 0): int32 =
  if i >= 0 and i < e.ints.len: e.ints[i] else: def

proc getFloat(e: Effect, i: int, def: float32 = 0.0'f32): float32 =
  if i >= 0 and i < e.floats.len: e.floats[i] else: def

proc getStr(e: Effect, i: int): string =
  if i >= 0 and i < e.strings.len: e.strings[i] else: ""

proc getObj(e: Effect, i: int): uint32 =
  if i >= 0 and i < e.objects.len: e.objects[i] else: 0'u32

proc allocEffect(ctx: EngineCtx, e: Effect): uint32 =
  result = ctx.nextEffectId
  inc ctx.nextEffectId
  var v = e
  v.id = result
  ctx.effects[result] = v

proc makeTemplate(ctx: EngineCtx, effectType: int32,
                  ints: seq[int32] = @[],
                  floats: seq[float32] = @[],
                  strings: seq[string] = @[],
                  objects: seq[uint32] = @[]): uint32 =
  let e = Effect(effectType: effectType, subtype: SubtypeMagical,
                 durationType: -1, creator: ctx.events.selfId, spellId: -1,
                 ints: ints, floats: floats, strings: strings,
                 objects: objects, iconId: 0, vsRace: -1,
                 vsLawChaos: -1, vsGoodEvil: -1, expireMs: high(int64),
                 nextTickMs: high(int64))
  allocEffect(ctx, e)

proc removeId(list: var seq[uint32], id: uint32) =
  let idx = list.find(id)
  if idx >= 0: list.delete(idx)

proc activeHandles(ctx: EngineCtx, targetId: uint32): seq[uint32] =
  if not ctx.appliedEffects.hasKey(targetId): return @[]
  for h in ctx.appliedEffects[targetId]:
    if ctx.effects.hasKey(h):
      let e = ctx.effects[h]
      if e.applied and e.appliedTo == targetId:
        result.add h

proc activeEffects*(ctx: EngineCtx, targetId: uint32): seq[Effect] =
  for h in ctx.activeHandles(targetId):
    result.add ctx.effects[h]

proc subtypePriority(subtype: int32): int =
  case subtype
  of SubtypeUnyielding: 4
  of SubtypeExtraordinary: 3
  of SubtypeSupernatural: 2
  else: 1

proc stackKey(e: Effect): string =
  ## Effects with the same non-empty key compete on a target; the higher
  ## subtype priority wins and equal priority replaces (newer wins).
  ## Empty key = never stacks/never replaced (transient visuals/beams).
  let t = e.effectType
  case t
  of EffectTypeAcIncrease, EffectTypeAcDecrease:
    $t & ":" & $getInt(e, 1, 0) & ":" & $getInt(e, 2, AcVsDamageTypeAll)
  of EffectTypeAbilityIncrease, EffectTypeAbilityDecrease:
    $t & ":" & $getInt(e, 0, 0)
  of EffectTypeAttackIncrease, EffectTypeAttackDecrease:
    $t & ":" & $getInt(e, 1, 0)
  of EffectTypeDamageIncrease, EffectTypeDamageDecrease:
    $t & ":" & $getInt(e, 1, 8)
  of EffectTypeDamageResistance:
    $t & ":" & $getInt(e, 0, 0) & ":" & $getInt(e, 3, 0)
  of EffectTypeDamageImmunityIncrease, EffectTypeDamageImmunityDecrease:
    $t & ":" & $getInt(e, 0, 0)
  of EffectTypeSavingThrowIncrease, EffectTypeSavingThrowDecrease:
    $t & ":" & $getInt(e, 0, 0) & ":" & $getInt(e, 2, 0)
  of EffectTypeSkillIncrease, EffectTypeSkillDecrease:
    $t & ":" & $getInt(e, 0, 0)
  of EffectTypeImmunity, EffectTypeSpellImmunity, EffectTypeBonusFeat:
    $t & ":" & $getInt(e, 0, 0)
  of EffectTypeAreaOfEffect:
    $t & ":" & $getInt(e, 0, 0)
  of EffectTypeVisualEffect, EffectTypeBeam, EffectTypeDisappear,
     EffectTypeAppear, EffectTypeDisappearAppear:
    ""
  else:
    $t

proc effectImmunityType(effectType: int32): int32 =
  ## Immunity type that blocks an effect of this type, or 0 if none.
  case effectType
  of EffectTypeParalyze, EffectTypeCutsceneParalyze: int32(ImmunityParalysis)
  of EffectTypeBlindness: int32(ImmunityBlindness)
  of EffectTypeDeaf: int32(ImmunityDeafness)
  of EffectTypeSlow: int32(ImmunitySlow)
  of EffectTypeEntangle: int32(ImmunityEntangle)
  of EffectTypeSilence: int32(ImmunitySilence)
  of EffectTypeStunned: int32(ImmunityStun)
  of EffectTypeSleep: int32(ImmunitySleep)
  of EffectTypeCharmed: int32(ImmunityCharm)
  of EffectTypeDominated: int32(ImmunityDominate)
  of EffectTypeConfused: int32(ImmunityConfused)
  of EffectTypeCurse: int32(ImmunityCursed)
  of EffectTypeDazed: int32(ImmunityDazed)
  of EffectTypeAbilityDecrease: int32(ImmunityAbilityDecrease)
  of EffectTypeAttackDecrease: int32(ImmunityAttackDecrease)
  of EffectTypeDamageDecrease: int32(ImmunityDamageDecrease)
  of EffectTypeDamageImmunityDecrease: int32(ImmunityDamageImmunityDecrease)
  of EffectTypeAcDecrease: int32(ImmunityAcDecrease)
  of EffectTypeMovementSpeedDecrease: int32(ImmunityMovementSpeedDecrease)
  of EffectTypeSavingThrowDecrease: int32(ImmunitySavingThrowDecrease)
  of EffectTypeSpellResistanceDecrease: int32(ImmunitySpellResistanceDecrease)
  of EffectTypeSkillDecrease: int32(ImmunitySkillDecrease)
  of EffectTypeKnockdown: int32(ImmunityKnockdown)
  of EffectTypeNegativeLevel: int32(ImmunityNegativeLevel)
  of EffectTypePoison: int32(ImmunityPoison)
  of EffectTypeDisease: int32(ImmunityDisease)
  of EffectTypeFrightened: int32(ImmunityFear)
  of EffectTypeDeath, EffectTypeResurrection: int32(ImmunityDeath)
  else: 0

proc blockedByImmunity(ctx: EngineCtx, targetId: uint32, e: Effect): bool =
  if not ctx.isCreature(targetId): return false
  let imm = effectImmunityType(e.effectType)
  if imm <= 0 or imm >= 64: return false
  let st = ctx.stateOf(targetId)
  ((st.immunityMask or st.effectImmunityMask) and (1'u64 shl imm)) != 0

proc recomputeEffects*(ctx: EngineCtx, targetId: uint32) =
  ## Rebuilds all aggregate effect bonuses on a target from its active
  ## applied effects (idempotent; called after every apply/remove/expiry).
  if not ctx.objects.hasKey(targetId): return
  var st = ctx.stateFor(targetId)
  st.effectAc = 0
  st.effectAttack = 0
  st.effectDamage = 0
  st.effectFort = 0
  st.effectReflex = 0
  st.effectWill = 0
  st.effectImmunityMask = 0'u64
  st.effectDamageReduction = 0
  st.effectDamageReductionPower = 0
  var immInc = initTable[int32, int32]()
  var immDec = initTable[int32, int32]()
  var resist = initTable[int32, int32]()
  var abil: array[6, int32]
  var skills = initTable[int32, int32]()
  for h in ctx.activeHandles(targetId):
    let e = ctx.effects[h]
    case e.effectType
    of EffectTypeAcIncrease:
      let dt = getInt(e, 2, AcVsDamageTypeAll)
      if dt == AcVsDamageTypeAll or dt == 0: st.effectAc += getInt(e, 0, 0)
    of EffectTypeAcDecrease:
      let dt = getInt(e, 2, AcVsDamageTypeAll)
      if dt == AcVsDamageTypeAll or dt == 0: st.effectAc -= getInt(e, 0, 0)
    of EffectTypeAttackIncrease:
      st.effectAttack += getInt(e, 0, 0)
    of EffectTypeAttackDecrease:
      st.effectAttack -= getInt(e, 0, 0)
    of EffectTypeDamageIncrease:
      st.effectDamage += getInt(e, 0, 0)
    of EffectTypeDamageDecrease:
      st.effectDamage -= getInt(e, 0, 0)
    of EffectTypeAbilityIncrease:
      let a = getInt(e, 0, -1)
      if a >= 0 and a < 6: abil[a] += getInt(e, 1, 0)
    of EffectTypeAbilityDecrease:
      let a = getInt(e, 0, -1)
      if a >= 0 and a < 6: abil[a] -= getInt(e, 1, 0)
    of EffectTypeSavingThrowIncrease:
      case getInt(e, 0, 0)
      of 1: st.effectFort += getInt(e, 1, 0)
      of 2: st.effectReflex += getInt(e, 1, 0)
      of 3: st.effectWill += getInt(e, 1, 0)
      else: discard
    of EffectTypeSavingThrowDecrease:
      case getInt(e, 0, 0)
      of 1: st.effectFort -= getInt(e, 1, 0)
      of 2: st.effectReflex -= getInt(e, 1, 0)
      of 3: st.effectWill -= getInt(e, 1, 0)
      else: discard
    of EffectTypeSkillIncrease:
      let sk = getInt(e, 0, 0)
      skills[sk] = skills.getOrDefault(sk, 0) + getInt(e, 1, 0)
    of EffectTypeSkillDecrease:
      let sk = getInt(e, 0, 0)
      skills[sk] = skills.getOrDefault(sk, 0) - getInt(e, 1, 0)
    of EffectTypeImmunity:
      let t = getInt(e, 0, 0)
      if t > 0 and t < 64: st.effectImmunityMask = st.effectImmunityMask or
        (1'u64 shl t)
    of EffectTypeDamageImmunityIncrease:
      let dt = getInt(e, 0, 0)
      immInc[dt] = max(immInc.getOrDefault(dt, 0), getInt(e, 1, 0))
    of EffectTypeDamageImmunityDecrease:
      let dt = getInt(e, 0, 0)
      immDec[dt] = immDec.getOrDefault(dt, 0) + getInt(e, 1, 0)
    of EffectTypeDamageResistance:
      let dt = getInt(e, 0, 0)
      resist[dt] = max(resist.getOrDefault(dt, 0), getInt(e, 1, 0))
    of EffectTypeDamageReduction:
      let amount = getInt(e, 0, 0)
      let power = getInt(e, 1, 0)
      if amount > st.effectDamageReduction or
         (amount == st.effectDamageReduction and
          power > st.effectDamageReductionPower):
        st.effectDamageReduction = amount
        st.effectDamageReductionPower = power
    of EffectTypeTemporaryHitpoints:
      discard  # tracked incrementally in CombatState.tempHp
    else:
      discard
  st.effectDamageImmunity = initTable[int32, int32]()
  for dt, inc in immInc:
    let pct = clamp(inc - immDec.getOrDefault(dt, 0), 0, 100)
    if pct > 0: st.effectDamageImmunity[dt] = pct
  st.effectResistance = resist
  ctx.combat[targetId] = st
  if ctx.chars.hasKey(targetId):
    var ch = ctx.chars[targetId]
    ch.effectAbility = abil
    ch.effectSkills = skills
    ctx.chars[targetId] = ch

proc removeAppliedHandle*(ctx: EngineCtx, targetId, handle: uint32): bool

proc notifyIfKilled(ctx: EngineCtx, targetId: uint32, killed: bool) =
  ## Runs the world's death callback for a kill performed by an effect
  ## (M2.8), with the target's last damager as the killer.
  if killed and not ctx.onCreatureDied.isNil:
    ctx.onCreatureDied(ctx, targetId, ctx.stateOf(targetId).lastDamager)

proc applyInstant(ctx: EngineCtx, e: Effect, targetId: uint32) =
  case e.effectType
  of EffectTypeHeal:
    discard heal(ctx, targetId, getInt(e, 0, 0))
  of EffectTypeDamage:
    let dtype = getInt(e, 1, DamageTypeMagical)
    let res = applyDamage(ctx, targetId, getInt(e, 0, 0), dtype,
                          getInt(e, 2, 0))
    notifyIfKilled(ctx, targetId, res.killed)
  of EffectTypeResurrection:
    discard raiseCreature(ctx, targetId, 1)
  of EffectTypeDeath:
    if ctx.isCreature(targetId) and not blockedByImmunity(ctx, targetId, e):
      let wasDead = creatureDead(ctx, targetId)
      let ok = killCreature(ctx, targetId)
      notifyIfKilled(ctx, targetId, ok and not wasDead)
  of EffectTypeVisualEffect:
    ctx.visualEvents.add VisualEvent(
      targetId: targetId, vfxId: getInt(e, 0, 0),
      missEffect: getInt(e, 1, 0) != 0, scale: getFloat(e, 2, 1.0'f32),
      atSimMs: ctx.now())
  else:
    discard

proc applyOne(ctx: EngineCtx, tpl: Effect, targetId: uint32,
              durationType: int32, durationMs: int64,
              linkId: string, parentAppl: uint32): uint32 =
  if durationType notin [DurationTypeTemporary, DurationTypePermanent]:
    return 0
  if tpl.effectType in [EffectTypeHeal, EffectTypeDamage, EffectTypeDeath,
                        EffectTypeResurrection]:
    return 0   # instant-only effect types
  if blockedByImmunity(ctx, targetId, tpl):
    return 0
  let key = stackKey(tpl)
  let prio = subtypePriority(tpl.subtype)
  if key.len > 0:
    var existing: seq[uint32] = @[]
    for h in ctx.activeHandles(targetId):
      if stackKey(ctx.effects[h]) == key:
        existing.add h
    for h in existing:
      if subtypePriority(ctx.effects[h].subtype) > prio:
        return 0
    for h in existing:
      discard removeAppliedHandle(ctx, targetId, h)
  let now = ctx.now()
  var e = tpl
  e.children = @[]
  e.parent = parentAppl
  e.applied = true
  e.appliedTo = targetId
  e.durationType = durationType
  e.durationMs = if durationType == DurationTypeTemporary:
    max(0'i64, durationMs) else: 0
  e.expireMs = if durationType == DurationTypeTemporary and durationMs > 0:
    now + durationMs else: high(int64)
  e.nextTickMs = high(int64)
  e.tickIntervalMs = 0
  e.tickAmount = getInt(e, 0, 0)
  if e.effectType == EffectTypeRegenerate:
    let intervalMs = int64(round(float64(getFloat(e, 0, 0.0'f32)) * 1000.0))
    if intervalMs > 0:
      e.tickIntervalMs = intervalMs
      e.nextTickMs = now + intervalMs
  e.linkId = linkId
  e.seq = ctx.nextEffectSeq
  inc ctx.nextEffectSeq
  var h: uint32
  if not tpl.applied:
    h = tpl.id
    e.id = h
    ctx.effects[h] = e
  else:
    e.id = 0
    h = allocEffect(ctx, e)
  ctx.appliedEffects.mgetOrPut(targetId, @[]).add h
  if e.effectType == EffectTypeTemporaryHitpoints:
    var st = ctx.stateFor(targetId)
    st.tempHp += max(0'i32, getInt(e, 0, 0))
    ctx.combat[targetId] = st
  recomputeEffects(ctx, targetId)
  h

proc applyGroup(ctx: EngineCtx, templateHandle: uint32, targetId: uint32,
                durationType: int32, durationMs: int64,
                parentAppl: uint32, linkId: string): uint32 =
  if not ctx.effects.hasKey(templateHandle): return 0
  let tpl = ctx.effects[templateHandle]
  let links = tpl.links
  let lid = if linkId.len > 0: linkId else: $ctx.nextEffectId
  if durationType == DurationTypeInstant:
    applyInstant(ctx, tpl, targetId)
    for ch in links:
      discard applyGroup(ctx, ch, targetId, durationType, durationMs, 0, lid)
    return 0
  let h = applyOne(ctx, tpl, targetId, durationType, durationMs, lid, parentAppl)
  if h == 0: return 0
  if parentAppl != 0 and ctx.effects.hasKey(parentAppl):
    var p = ctx.effects[parentAppl]
    p.children.add h
    ctx.effects[parentAppl] = p
  for ch in links:
    discard applyGroup(ctx, ch, targetId, durationType, durationMs, h, lid)
  h

proc applyEffect*(ctx: EngineCtx, templateHandle, targetId: uint32,
                  durationType: int32, durationMs: int64): uint32 =
  ## Applies an effect template (and any linked children) to `targetId`.
  ## Returns the applied instance handle, or 0 for instant/blocked effects.
  if not ctx.objects.hasKey(targetId): return 0
  applyGroup(ctx, templateHandle, targetId, durationType, durationMs, 0, "")

proc removeAppliedHandle*(ctx: EngineCtx, targetId, handle: uint32): bool =
  if not ctx.effects.hasKey(handle): return false
  let e = ctx.effects[handle]
  if not e.applied or e.appliedTo != targetId: return false
  let kids = e.children
  for k in kids:
    discard removeAppliedHandle(ctx, targetId, k)
  if e.parent != 0 and ctx.effects.hasKey(e.parent):
    var p = ctx.effects[e.parent]
    removeId(p.children, handle)
    ctx.effects[e.parent] = p
  if e.effectType == EffectTypeTemporaryHitpoints:
    var st = ctx.stateFor(targetId)
    st.tempHp = max(0'i32, st.tempHp - max(0'i32, getInt(e, 0, 0)))
    ctx.combat[targetId] = st
  if ctx.appliedEffects.hasKey(targetId):
    removeId(ctx.appliedEffects[targetId], handle)
    if ctx.appliedEffects[targetId].len == 0:
      ctx.appliedEffects.del targetId
  ctx.effects.del handle
  recomputeEffects(ctx, targetId)
  true

proc removeEffect*(ctx: EngineCtx, targetId, handle: uint32): bool =
  removeAppliedHandle(ctx, targetId, handle)

proc removeEffectsWhere(ctx: EngineCtx, targetId: uint32,
                        subtypes: openArray[int32]): int =
  var due: seq[uint32] = @[]
  for h in ctx.activeHandles(targetId):
    let e = ctx.effects[h]
    if e.subtype in subtypes and e.parent == 0:
      due.add h
  for h in due:
    if removeAppliedHandle(ctx, targetId, h): inc result

proc removeEffectsForRest*(ctx: EngineCtx, targetId: uint32): int =
  ## Resting removes magical and extraordinary effects; supernatural and
  ## unyielding effects persist.
  removeEffectsWhere(ctx, targetId,
    [int32(SubtypeMagical), int32(SubtypeExtraordinary)])

proc removeMagicalEffects*(ctx: EngineCtx, targetId: uint32): int =
  ## Dispel magic removes magical effects only.
  removeEffectsWhere(ctx, targetId, [int32(SubtypeMagical)])

proc effectNextEventMs*(ctx: EngineCtx): int64 =
  result = high(int64)
  for targetId, list in ctx.appliedEffects:
    discard targetId
    for h in list:
      if not ctx.effects.hasKey(h): continue
      let e = ctx.effects[h]
      if not e.applied: continue
      if e.expireMs < result: result = e.expireMs
      if e.tickIntervalMs > 0 and e.nextTickMs < result:
        result = e.nextTickMs

proc processEffectEvents*(ctx: EngineCtx, simMs: int64) =
  ## Expires due temporary effects and runs due regeneration ticks at
  ## `simMs` in deterministic (application order) order. Called by the
  ## world event loop between combat and heartbeats.
  var targets: seq[uint32] = @[]
  for t in ctx.appliedEffects.keys: targets.add t
  targets.sort()
  var expires: seq[(uint32, uint32)] = @[]
  var ticks: seq[(uint32, uint32)] = @[]
  for t in targets:
    for h in ctx.appliedEffects.getOrDefault(t, @[]):
      if not ctx.effects.hasKey(h): continue
      let e = ctx.effects[h]
      if not e.applied or e.appliedTo != t: continue
      if e.expireMs <= simMs: expires.add((t, h))
      elif e.nextTickMs <= simMs: ticks.add((t, h))
  expires.sort(proc (a, b: (uint32, uint32)): int = cmp(a[1], b[1]))
  ticks.sort(proc (a, b: (uint32, uint32)): int = cmp(a[1], b[1]))
  for (t, h) in expires:
    discard removeAppliedHandle(ctx, t, h)
  for (t, h) in ticks:
    if not ctx.effects.hasKey(h): continue
    var e = ctx.effects[h]
    if not e.applied or e.appliedTo != t or e.nextTickMs > simMs: continue
    if e.effectType == EffectTypeRegenerate and e.tickIntervalMs > 0:
      if e.tickAmount > 0:
        discard heal(ctx, t, e.tickAmount)
      elif e.tickAmount < 0:
        let res = applyDamage(ctx, t, -e.tickAmount, DamageTypeMagical)
        notifyIfKilled(ctx, t, res.killed)
      e.nextTickMs += e.tickIntervalMs
      ctx.effects[h] = e

# ---- icons ----

proc effectIconId*(e: Effect): int32 =
  ## Derived EFFECT_ICON_* id for an effect (0 = none).
  if e.hideIcon: return 0
  if e.effectType == EffectTypeIcon:
    let id = getInt(e, 0, 0)
    return if id >= 1 and id <= 255: id else: 0
  if e.iconId > 0: return e.iconId
  const abilityInc = [27'i32, 59, 61, 63, 65, 67]
  const abilityDec = [28'i32, 60, 62, 64, 66, 68]
  case e.effectType
  of EffectTypeDamageResistance: 1
  of EffectTypeRegenerate: 2
  of EffectTypeDamageReduction: 3
  of EffectTypeTemporaryHitpoints: 4
  of EffectTypeEntangle: 5
  of EffectTypeInvulnerable: 6
  of EffectTypeDeaf: 7
  of EffectTypeImmunity: 9
  of EffectTypeEnemyAttackBonus: 11
  of EffectTypeCharmed: 12
  of EffectTypeConfused: 13
  of EffectTypeFrightened: 14
  of EffectTypeDominated: 15
  of EffectTypeParalyze, EffectTypeCutsceneParalyze: 16
  of EffectTypeDazed: 17
  of EffectTypeStunned: 18
  of EffectTypeSleep: 19
  of EffectTypePoison: 20
  of EffectTypeDisease: 21
  of EffectTypeCurse: 22
  of EffectTypeSilence: 23
  of EffectTypeTurned: 24
  of EffectTypeHaste: 25
  of EffectTypeSlow: 26
  of EffectTypeAbilityIncrease:
    let a = getInt(e, 0, -1)
    if a >= 0 and a < 6: abilityInc[a] else: 0
  of EffectTypeAbilityDecrease:
    let a = getInt(e, 0, -1)
    if a >= 0 and a < 6: abilityDec[a] else: 0
  of EffectTypeAttackIncrease: 29
  of EffectTypeAttackDecrease: 30
  of EffectTypeDamageIncrease: 31
  of EffectTypeDamageDecrease: 32
  of EffectTypeDamageImmunityIncrease: 33
  of EffectTypeDamageImmunityDecrease: 34
  of EffectTypeAcIncrease: 35
  of EffectTypeAcDecrease: 36
  of EffectTypeMovementSpeedIncrease: 37
  of EffectTypeMovementSpeedDecrease: 38
  of EffectTypeSavingThrowIncrease: 39
  of EffectTypeSavingThrowDecrease: 40
  of EffectTypeSpellResistanceIncrease: 41
  of EffectTypeSpellResistanceDecrease: 42
  of EffectTypeSkillIncrease: 43
  of EffectTypeSkillDecrease: 44
  of EffectTypeInvisibility: 45
  of EffectTypeImprovedInvisibility: 46
  of EffectTypeDarkness: 47
  of EffectTypeDispelMagicAll: 48
  of EffectTypeElementalShield: 49
  of EffectTypeNegativeLevel: 50
  of EffectTypePolymorph: 51
  of EffectTypeSanctuary: 52
  of EffectTypeTrueSeeing: 53
  of EffectTypeSeeInvisible: 54
  of EffectTypeTimeStop: 55
  of EffectTypeBlindness: 56
  of EffectTypeSpellLevelAbsorption: 57
  of EffectTypeDispelMagicBest: 58
  of EffectTypeSpellImmunity: 106
  of EffectTypeEthereal: 107
  of EffectTypeConcealment: 108
  of EffectTypePetrify: 109
  of EffectTypeSpellFailure: 110
  of EffectTypeKnockdown: 98
  of EffectTypeWounding: 129
  else: 0

proc effectIconResrefById*(rules: Rules, iconId: int32): string =
  if iconId <= 0 or rules == nil: return ""
  let tOpt = rules.sheet("effecticons")
  if tOpt.isNone: return ""
  let t = tOpt.get()
  if int(iconId) >= t.len: return ""
  let s = t[iconId, "Icon", ""].strip
  if s.len == 0 or s.contains('*'): return ""
  s

proc effectIconResref*(rules: Rules, e: Effect): string =
  effectIconResrefById(rules, effectIconId(e))

# ---- natives ----

proc getEffect(ctx: EngineCtx, raw: uint32): Option[Effect] =
  if raw == 0 or not ctx.effects.hasKey(raw): return none(Effect)
  some(ctx.effects[raw])

proc isAppliedValid(ctx: EngineCtx, raw: uint32): bool =
  if not ctx.effects.hasKey(raw): return false
  let e = ctx.effects[raw]
  e.applied and e.appliedTo != 0 and
    e.effectType != EffectTypeVisualEffect

proc installEffectNatives*(vm: Vm, ctx: EngineCtx) =
  ## NWScript effect natives (M2.4). IDs and argument counts follow the
  ## EE nwscript.nss (base 8193.37-17; defaults are filled at call sites).
  proc addIntEffect(id: uint16, name: string, effectType: int32,
                    argc: int) =
    var kinds: seq[NativeKind] = @[]
    for i in 0 ..< argc: kinds.add nkInt
    vm.defineNative(id, name, kinds, nrEffect,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        var ints: seq[int32] = @[]
        for a in args: ints.add a.intVal
        vmEffect(makeTemplate(ctx, effectType, ints)))

  # Instant / core constructors.
  addIntEffect(78'u16, "EffectHeal", EffectTypeHeal, 1)
  addIntEffect(79'u16, "EffectDamage", EffectTypeDamage, 3)
  addIntEffect(80'u16, "EffectAbilityIncrease", EffectTypeAbilityIncrease, 2)
  addIntEffect(81'u16, "EffectDamageResistance", EffectTypeDamageResistance, 4)
  addIntEffect(119'u16, "EffectDamageReduction", EffectTypeDamageReduction, 4)
  addIntEffect(115'u16, "EffectACIncrease", EffectTypeAcIncrease, 3)
  addIntEffect(450'u16, "EffectACDecrease", EffectTypeAcDecrease, 3)
  addIntEffect(446'u16, "EffectAbilityDecrease", EffectTypeAbilityDecrease, 2)
  addIntEffect(118'u16, "EffectAttackIncrease", EffectTypeAttackIncrease, 2)
  addIntEffect(447'u16, "EffectAttackDecrease", EffectTypeAttackDecrease, 2)
  addIntEffect(120'u16, "EffectDamageIncrease", EffectTypeDamageIncrease, 2)
  addIntEffect(448'u16, "EffectDamageDecrease", EffectTypeDamageDecrease, 2)
  addIntEffect(275'u16, "EffectDamageImmunityIncrease",
    EffectTypeDamageImmunityIncrease, 2)
  addIntEffect(449'u16, "EffectDamageImmunityDecrease",
    EffectTypeDamageImmunityDecrease, 2)
  addIntEffect(117'u16, "EffectSavingThrowIncrease",
    EffectTypeSavingThrowIncrease, 3)
  addIntEffect(452'u16, "EffectSavingThrowDecrease",
    EffectTypeSavingThrowDecrease, 3)
  addIntEffect(351'u16, "EffectSkillIncrease", EffectTypeSkillIncrease, 2)
  addIntEffect(453'u16, "EffectSkillDecrease", EffectTypeSkillDecrease, 2)
  addIntEffect(314'u16, "EffectTemporaryHitpoints",
    EffectTypeTemporaryHitpoints, 1)
  addIntEffect(273'u16, "EffectImmunity", EffectTypeImmunity, 1)
  addIntEffect(149'u16, "EffectSpellImmunity", EffectTypeSpellImmunity, 1)
  addIntEffect(165'u16, "EffectMovementSpeedIncrease",
    EffectTypeMovementSpeedIncrease, 1)
  addIntEffect(451'u16, "EffectMovementSpeedDecrease",
    EffectTypeMovementSpeedDecrease, 1)
  addIntEffect(462'u16, "EffectNegativeLevel", EffectTypeNegativeLevel, 2)
  addIntEffect(138'u16, "EffectCurse", EffectTypeCurse, 6)
  addIntEffect(250'u16, "EffectPoison", EffectTypePoison, 1)
  addIntEffect(251'u16, "EffectDisease", EffectTypeDisease, 1)
  addIntEffect(457'u16, "EffectInvisibility", EffectTypeInvisibility, 1)
  addIntEffect(464'u16, "EffectSanctuary", EffectTypeSanctuary, 1)
  addIntEffect(458'u16, "EffectConcealment", EffectTypeConcealment, 2)
  addIntEffect(477'u16, "EffectMissChance", EffectTypeMissChance, 2)
  addIntEffect(690'u16, "EffectSpellFailure", EffectTypeSpellFailure, 3)
  addIntEffect(212'u16, "EffectSpellResistanceIncrease",
    EffectTypeSpellResistanceIncrease, 1)
  addIntEffect(454'u16, "EffectSpellResistanceDecrease",
    EffectTypeSpellResistanceDecrease, 1)
  addIntEffect(553'u16, "EffectTurnResistanceIncrease",
    EffectTypeTurnResistanceIncrease, 1)
  addIntEffect(552'u16, "EffectTurnResistanceDecrease",
    EffectTypeTurnResistanceDecrease, 1)
  addIntEffect(481'u16, "EffectDisappear", EffectTypeDisappear, 1)
  addIntEffect(480'u16, "EffectAppear", EffectTypeAppear, 1)
  addIntEffect(463'u16, "EffectPolymorph", EffectTypePolymorph, 5)
  addIntEffect(487'u16, "EffectDamageShield", EffectTypeDamageShield, 3)
  addIntEffect(1107'u16, "EffectBonusFeat", EffectTypeBonusFeat, 1)
  addIntEffect(485'u16, "EffectModifyAttacks", EffectTypeModifyAttacks, 1)
  addIntEffect(472'u16, "EffectSpellLevelAbsorption",
    EffectTypeSpellLevelAbsorption, 3)
  addIntEffect(460'u16, "EffectDispelMagicAll", EffectTypeDispelMagicAll, 1)
  addIntEffect(473'u16, "EffectDispelMagicBest", EffectTypeDispelMagicBest, 1)

  # No-argument constructors.
  proc addNoArg(id: uint16, name: string, effectType: int32) =
    vm.defineNative(id, name, @[], nrEffect,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmEffect(makeTemplate(ctx, effectType)))
  addNoArg(82'u16, "EffectResurrection", EffectTypeResurrection)
  addNoArg(270'u16, "EffectHaste", EffectTypeHaste)
  addNoArg(271'u16, "EffectSlow", EffectTypeSlow)
  addNoArg(468'u16, "EffectBlindness", EffectTypeBlindness)
  addNoArg(150'u16, "EffectDeaf", EffectTypeDeaf)
  addNoArg(154'u16, "EffectSleep", EffectTypeSleep)
  addNoArg(148'u16, "EffectParalyze", EffectTypeParalyze)
  addNoArg(161'u16, "EffectStunned", EffectTypeStunned)
  addNoArg(160'u16, "EffectDazed", EffectTypeDazed)
  addNoArg(157'u16, "EffectConfused", EffectTypeConfused)
  addNoArg(158'u16, "EffectFrightened", EffectTypeFrightened)
  addNoArg(156'u16, "EffectCharmed", EffectTypeCharmed)
  addNoArg(159'u16, "EffectDominated", EffectTypeDominated)
  addNoArg(252'u16, "EffectSilence", EffectTypeSilence)
  addNoArg(134'u16, "EffectKnockdown", EffectTypeKnockdown)
  addNoArg(130'u16, "EffectEntangle", EffectTypeEntangle)
  addNoArg(583'u16, "EffectPetrify", EffectTypePetrify)
  addNoArg(585'u16, "EffectCutsceneParalyze", EffectTypeCutsceneParalyze)
  addNoArg(757'u16, "EffectCutsceneGhost", EffectTypeCutsceneGhost)
  addNoArg(767'u16, "EffectCutsceneImmobilize", EffectTypeCutsceneImmobilize)
  addNoArg(604'u16, "EffectCutsceneDominated", EffectTypeCutsceneDominated)
  addNoArg(467'u16, "EffectTimeStop", EffectTypeTimeStop)
  addNoArg(711'u16, "EffectEthereal", EffectTypeEthereal)
  addNoArg(465'u16, "EffectTrueSeeing", EffectTypeTrueSeeing)
  addNoArg(466'u16, "EffectSeeInvisible", EffectTypeSeeInvisible)
  addNoArg(461'u16, "EffectUltravision", EffectTypeUltravision)
  addNoArg(459'u16, "EffectDarkness", EffectTypeDarkness)
  addNoArg(379'u16, "EffectTurned", EffectTypeTurned)

  # Mixed-argument constructors.
  vm.defineNative(133'u16, "EffectDeath", @[nkInt, nkInt], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeDeath,
        @[args[0].intVal, args[1].intVal])))
  vm.defineNative(164'u16, "EffectRegenerate", @[nkInt, nkFloat], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeRegenerate,
        @[args[0].intVal], @[args[1].floatVal])))
  vm.defineNative(180'u16, "EffectVisualEffect",
    @[nkInt, nkInt, nkFloat, nkVector, nkVector], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeVisualEffect,
        @[args[0].intVal, args[1].intVal], @[args[2].floatVal])))
  vm.defineNative(83'u16, "EffectSummonCreature",
    @[nkString, nkInt, nkFloat, nkInt, nkInt, nkObject], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeSummonCreature,
        @[args[1].intVal, args[3].intVal, args[4].intVal],
        @[args[2].floatVal], @[args[0].strVal],
        @[args[5].objVal])))
  vm.defineNative(171'u16, "EffectAreaOfEffect",
    @[nkInt, nkString, nkString, nkString], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeAreaOfEffect,
        @[args[0].intVal], @[],
        @[args[1].strVal, args[2].strVal, args[3].strVal])))
  vm.defineNative(207'u16, "EffectBeam",
    @[nkInt, nkObject, nkInt, nkInt, nkFloat, nkVector, nkVector], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeBeam,
        @[args[0].intVal, args[2].intVal, args[3].intVal], @[args[4].floatVal],
        @[], @[args[1].objVal])))
  vm.defineNative(510'u16, "EffectSwarm",
    @[nkInt, nkString, nkString, nkString, nkString], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeSwarm, @[args[0].intVal], @[],
        @[args[1].strVal, args[2].strVal, args[3].strVal, args[4].strVal])))
  vm.defineNative(482'u16, "EffectDisappearAppear",
    @[nkLocation, nkInt], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeDisappearAppear,
        @[args[1].intVal], @[], @[], @[args[0].locVal])))
  vm.defineNative(387'u16, "EffectHitPointChangeWhenDying", @[nkFloat],
    nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeHitPointChangeWhenDying, @[],
        @[args[0].floatVal])))
  vm.defineNative(955'u16, "EffectRunScript",
    @[nkString, nkString, nkString, nkFloat, nkString], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(makeTemplate(ctx, EffectTypeRunScript, @[],
        @[args[3].floatVal],
        @[args[0].strVal, args[1].strVal, args[2].strVal, args[4].strVal])))
  vm.defineNative(959'u16, "EffectIcon", @[nkInt], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let id = args[0].intVal
      if id < 1 or id > 255: return vmEffect(0)
      vmEffect(makeTemplate(ctx, EffectTypeIcon, @[id])))

  # Effect modifiers (mutate and return the same template handle).
  proc modifyTemplate(raw: uint32, fn: proc (e: var Effect)): uint32 =
    if ctx.effects.hasKey(raw) and not ctx.effects[raw].applied:
      var e = ctx.effects[raw]
      fn(e)
      ctx.effects[raw] = e
      result = raw
    else:
      result = 0
  proc addSubtype(id: uint16, name: string, subtype: int32) =
    vm.defineNative(id, name, @[nkEffect], nrEffect,
      proc (vm: Vm, args: seq[VmValue]): VmValue =
        vmEffect(modifyTemplate(args[0].effectVal,
          proc (e: var Effect) = e.subtype = subtype)))
  addSubtype(112'u16, "MagicalEffect", SubtypeMagical)
  addSubtype(113'u16, "SupernaturalEffect", SubtypeSupernatural)
  addSubtype(114'u16, "ExtraordinaryEffect", SubtypeExtraordinary)
  addSubtype(1036'u16, "UnyieldingEffect", SubtypeUnyielding)
  vm.defineNative(850'u16, "TagEffect", @[nkEffect, nkString], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(modifyTemplate(args[0].effectVal,
        proc (e: var Effect) = e.tag = args[1].strVal)))
  vm.defineNative(356'u16, "VersusRacialTypeEffect",
    @[nkEffect, nkInt], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(modifyTemplate(args[0].effectVal,
        proc (e: var Effect) = e.vsRace = args[1].intVal)))
  vm.defineNative(355'u16, "VersusAlignmentEffect",
    @[nkEffect, nkInt, nkInt], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(modifyTemplate(args[0].effectVal,
        proc (e: var Effect) =
          e.vsLawChaos = args[1].intVal
          e.vsGoodEvil = args[2].intVal)))
  vm.defineNative(357'u16, "VersusTrapEffect", @[nkEffect], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(modifyTemplate(args[0].effectVal,
        proc (e: var Effect) = e.vsTrap = true)))
  vm.defineNative(1125'u16, "SetEffectSpellId", @[nkEffect, nkInt], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(modifyTemplate(args[0].effectVal,
        proc (e: var Effect) = e.spellId = args[1].intVal)))
  vm.defineNative(199'u16, "EffectLinkEffects",
    @[nkEffect, nkEffect], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let child = args[0].effectVal
      let parent = args[1].effectVal
      if not ctx.effects.hasKey(child) or not ctx.effects.hasKey(parent):
        return vmEffect(0)
      if ctx.effects[parent].applied:
        return vmEffect(parent)
      var p = ctx.effects[parent]
      if child notin p.links: p.links.add child
      ctx.effects[parent] = p
      vmEffect(parent))

  # Application and removal.
  vm.defineNative(220'u16, "ApplyEffectToObject",
    @[nkInt, nkEffect, nkObject, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let durationType = args[0].intVal
      let target = resolveObj(ctx, args[2].objVal)
      let durationMs = int64(round(max(0.0'f64, float64(args[3].floatVal)) *
                             1000.0))
      if target != 0 and ctx.objects.hasKey(target):
        discard applyEffect(ctx, args[1].effectVal, target, durationType,
                            durationMs)
      vmInt(0))
  vm.defineNative(216'u16, "ApplyEffectAtLocation",
    @[nkInt, nkEffect, nkLocation, nkFloat], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      # Locations are not modeled yet (M2.7); instant effects still execute
      # (visual events record targetId 0), persistent ones are dropped.
      let durationType = args[0].intVal
      if durationType == DurationTypeInstant and
         ctx.effects.hasKey(args[1].effectVal):
        let tpl = ctx.effects[args[1].effectVal]
        applyInstant(ctx, tpl, 0)
      vmInt(0))
  vm.defineNative(87'u16, "RemoveEffect", @[nkObject, nkEffect], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let target = resolveObj(ctx, args[0].objVal)
      if target != 0:
        discard removeEffect(ctx, target, args[1].effectVal)
      vmInt(0))

  # Iteration and queries.
  vm.defineNative(85'u16, "GetFirstEffect", @[nkObject], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let target = resolveObj(ctx, args[0].objVal)
      var list: seq[uint32] = @[]
      for h in ctx.activeHandles(target):
        if ctx.effects[h].effectType != EffectTypeVisualEffect:
          list.add h
      ctx.effectCursor[target] = if list.len > 0: 1 else: 0
      vmEffect(if list.len > 0: list[0] else: 0'u32))
  vm.defineNative(86'u16, "GetNextEffect", @[nkObject], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let target = resolveObj(ctx, args[0].objVal)
      var list: seq[uint32] = @[]
      for h in ctx.activeHandles(target):
        if ctx.effects[h].effectType != EffectTypeVisualEffect:
          list.add h
      let idx = ctx.effectCursor.getOrDefault(target, 0)
      if idx >= 0 and idx < list.len:
        ctx.effectCursor[target] = idx + 1
        return vmEffect(list[idx])
      ctx.effectCursor[target] = list.len
      vmEffect(0'u32))
  vm.defineNative(88'u16, "GetIsEffectValid", @[nkEffect], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(if isAppliedValid(ctx, args[0].effectVal): 1 else: 0))
  vm.defineNative(89'u16, "GetEffectDurationType", @[nkEffect], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(-1)
      let e = ctx.effects[h]
      if not e.applied: return vmInt(-1)
      vmInt(e.durationType))
  vm.defineNative(90'u16, "GetEffectSubType", @[nkEffect], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(0)
      vmInt(ctx.effects[h].subtype))
  vm.defineNative(91'u16, "GetEffectCreator", @[nkEffect], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmObject(ObjInvalidRaw2)
      let c = ctx.effects[h].creator
      if ctx.objects.hasKey(c): vmObject(c) else: vmObject(ObjInvalidRaw2))
  vm.defineNative(170'u16, "GetEffectType",
    @[nkEffect, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(EffectTypeInvalid)
      let e = ctx.effects[h]
      let allTypes = args[1].intVal != 0
      if not allTypes and e.effectType in [EffectTypeAppear,
          EffectTypeCutsceneDominated, EffectTypeDamage, EffectTypeDeath,
          EffectTypeDisappear, EffectTypeHeal, EffectTypeHitPointChangeWhenDying,
          EffectTypeKnockdown, EffectTypeModifyAttacks,
          EffectTypeSummonCreature, EffectTypeTaunt, EffectTypeWounding]:
        return vmInt(EffectTypeInvalid)
      vmInt(e.effectType))
  vm.defineNative(305'u16, "GetEffectSpellId", @[nkEffect], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(-1)
      vmInt(ctx.effects[h].spellId))
  vm.defineNative(304'u16, "GetHasSpellEffect",
    @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let spell = args[0].intVal
      let target = resolveObj(ctx, args[1].objVal)
      for h in ctx.activeHandles(target):
        let e = ctx.effects[h]
        if e.effectType != EffectTypeVisualEffect and e.spellId == spell:
          return vmInt(1)
      vmInt(0))
  vm.defineNative(543'u16, "GetHasFeatEffect",
    @[nkInt, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let feat = args[0].intVal
      let target = resolveObj(ctx, args[1].objVal)
      for h in ctx.activeHandles(target):
        let e = ctx.effects[h]
        if e.effectType == EffectTypeBonusFeat and getInt(e, 0, -1) == feat:
          return vmInt(1)
      vmInt(0))
  vm.defineNative(939'u16, "GetEffectInteger",
    @[nkEffect, nkInt], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(0)
      vmInt(getInt(ctx.effects[h], int(args[1].intVal), 0)))
  vm.defineNative(941'u16, "GetEffectString",
    @[nkEffect, nkInt], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmString("")
      vmString(getStr(ctx.effects[h], int(args[1].intVal))))
  vm.defineNative(849'u16, "GetEffectTag", @[nkEffect], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmString("")
      vmString(ctx.effects[h].tag))
  vm.defineNative(852'u16, "GetEffectDuration", @[nkEffect], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(0)
      let e = ctx.effects[h]
      if not e.applied or e.durationType != DurationTypeTemporary: return vmInt(0)
      vmInt(int32(e.durationMs div 1000)))
  vm.defineNative(853'u16, "GetEffectDurationRemaining", @[nkEffect], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmInt(0)
      let e = ctx.effects[h]
      if not e.applied or e.durationType != DurationTypeTemporary or
         e.expireMs == high(int64):
        return vmInt(0)
      let rem = max(0'i64, e.expireMs - ctx.now())
      vmInt(int32(rem div 1000)))
  vm.defineNative(940'u16, "GetEffectFloat",
    @[nkEffect, nkInt], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmFloat(0.0'f32)
      vmFloat(getFloat(ctx.effects[h], int(args[1].intVal), 0.0'f32)))
  vm.defineNative(942'u16, "GetEffectObject",
    @[nkEffect, nkInt], nrObject,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmObject(ObjInvalidRaw2)
      let o = getObj(ctx.effects[h], int(args[1].intVal))
      if o != 0 and ctx.objects.hasKey(o): vmObject(o)
      else: vmObject(ObjInvalidRaw2))
  vm.defineNative(958'u16, "HideEffectIcon", @[nkEffect], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(modifyTemplate(args[0].effectVal,
        proc (e: var Effect) = e.hideIcon = true)))
  vm.defineNative(1096'u16, "GetEffectLinkId", @[nkEffect], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let h = args[0].effectVal
      if not ctx.effects.hasKey(h): return vmString("")
      vmString(ctx.effects[h].linkId))
  vm.defineNative(956'u16, "GetLastRunScriptEffect", @[], nrEffect,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmEffect(ctx.lastRunScriptEffect))
  vm.defineNative(957'u16, "GetLastRunScriptEffectScriptType", @[], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(ctx.lastRunScriptEffectType))
