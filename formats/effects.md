# newnw effects system (M2.4)

newnw-defined effect runtime semantics and the NWScript effect natives.
Implementation: `src/newnw/effects.nim` (state, stacking, timers, icons,
natives), `src/newnw/natives.nim` (`Effect`/`VisualEvent`, `EngineCtx`
registries, derived `CombatState`/`Character` effect fields),
`src/newnw/combat.nim` (mitigation and derived stats consume effect
aggregates), `src/newnw/world.nim` (event-loop integration). Native IDs and
argument counts follow the EE `nwscript.nss` (base 8193.37-17); note that
several defaults now always appear at call sites (e.g. `GetEffectType`
takes two arguments, `EffectVisualEffect` five, `ApplyEffectToObject`
four).

## Values and lifecycle

- NWScript `effect` values (`ENGINE_STRUCTURE_0`, VM kind `vkEffect`) are
  `uint32` handles into `EngineCtx.effects`; `0` is the invalid effect.
- `Effect*` constructors create a *template* (`applied = false`,
  `durationType = -1`, `creator` = `OBJECT_SELF` at creation, `spellId = -1`,
  subtype `SUBTYPE_MAGICAL`).
- `ApplyEffectToObject(durationType, e, target, fDuration)` applies the
  template and any linked children:
  - The first application binds the template handle in place; applying an
    already-applied handle creates a fresh applied copy.
  - `DURATION_TYPE_INSTANT (0)` executes immediately and stores nothing.
  - `DURATION_TYPE_TEMPORARY (1)` expires at `simMs + round(fDuration*1000)`
    when `fDuration > 0`; `fDuration <= 0` means no expiry.
  - `DURATION_TYPE_PERMANENT (2)` never expires.
- Effects are plain value data (no closures or pointers) so M2.6 save/load
  can serialize `EngineCtx.effects` and `appliedEffects` directly.
- `RemoveEffect` deletes the applied instance and its linked children;
  `GetIsEffectValid` is TRUE only for applied, non-visual effect handles.
- `GetFirstEffect`/`GetNextEffect` iterate applied non-visual effects in
  application order with a per-object cursor; `GetEffectLinkId` returns the
  same non-empty string for every member of one applied linked group.
- Destroying an object drops the effects applied to it. Moving areas keeps
  effects on the creature. Destroying the creator makes `GetEffectCreator`
  return `OBJECT_INVALID`.

## Durations, ticks and the event loop

`World.pass` runs effects after combat turns and before heartbeats:
delayed commands -> action queues -> combat turns -> effect expiry and
ticks -> heartbeats. `World.advance` stops at the next effect expiry or
regeneration tick as well as at delayed/combat/heartbeat times.

- `EffectRegenerate(amount, intervalSeconds)` ticks every
  `intervalSeconds` (first tick one interval after application, healing on
  tick; negative amounts deal magical damage). It expires on its own
  duration schedule.
- Expiry and ticks at the same timestamp process expiries first, then
  ticks, in application order (deterministic, not table order).

## Stacking and priority

Each non-visual effect has a stack key derived from its type and
discriminating parameters:

| Effect family | Key parameters |
|---|---|
| AC inc/dec | modify type, damage type |
| Ability inc/dec | ability |
| Attack inc/dec | modifier type |
| Damage inc/dec | damage type |
| Damage resistance | damage type, ranged-only |
| Damage immunity inc/dec | damage type |
| Saving throw inc/dec | save kind (`SAVING_THROW_FORT/REFLEX/WILL`), save type |
| Skill inc/dec | skill |
| Immunity / Spell immunity / Bonus feat | parameter value |
| Area of effect | area effect id |
| Everything else | effect type |

- Effects with the same key compete on a target. Priority is determined by
  subtype: Unyielding (32) > Extraordinary (24) > Supernatural (16) >
  Magical (8).
- A new effect with lower priority than an existing same-key effect is
  rejected (no effect, template stays unapplied). Equal or higher priority
  replaces all existing same-key effects (newer wins/refreshes).
- Visual effects, beams and appear/disappear effects have an empty key and
  never compete: each application is independent.
- Effects with different keys stack (e.g. AC dodge and natural, STR and DEX
  increases, different skills/immunity types).

`MagicalEffect`, `SupernaturalEffect`, `ExtraordinaryEffect` and
`UnyieldingEffect` set the subtype on a template and return its handle;
`TagEffect`, `SetEffectSpellId`, `VersusRacialTypeEffect`,
`VersusAlignmentEffect`, `VersusTrapEffect` and `HideEffectIcon` mutate and
return the handle; `EffectLinkEffects(child, parent)` appends the child to
the parent's link list and returns the parent.

## Persistence rules (subtype)

- `removeEffectsForRest(ctx, target)` removes Magical and Extraordinary
  effects; Supernatural and Unyielding persist.
- `removeMagicalEffects(ctx, target)` (dispel magic) removes Magical only.
- These helpers are the engine hooks for rest/dispel (M2.8 adds the
  scripted rest/dispel paths); `RemoveEffect` always works regardless of
  subtype.

## Stat integration

`effects.recomputeEffects` rebuilds aggregates on the target after every
apply/remove/expiry into `CombatState`/`Character` (plain fields so
combat/rules stay independent of `effects.nim`):

- AC: `effectAc` on top of `CombatState.ac` (AC effects whose damage type is
  `AC_VS_DAMAGE_TYPE_ALL` or 0; specific-type AC is stored and stacked but
  not yet filtered in generic `armorClass`).
- Attack: `effectAttack` added in `attackBonus`; damage: `effectDamage` added
  to attack damage rolls.
- Saves: `effectFort/Reflex/Will` added in `savingThrowTotal` (save-type
  filtering is not yet applied to generic totals).
- Ability: `Character.effectAbility` included in `abilityScore`; skills:
  `Character.effectSkills` included in `skillTotal`/`skillRank` totals.
- Immunity: `EffectImmunity` sets bits in `effectImmunityMask`, unioned with
  `CombatState.immunityMask` for `GetIsImmune` and save immunity. Applying
  an effect whose mapped immunity type is active blocks it (paralysis,
  blindness, deafness, slow, entangle, silence, stun, sleep, charm,
  dominate, confusion, curse, daze, ability/attack/damage/immunity/AC/
  speed/save/spell-resistance/skill decreases, knockdown, negative level,
  poison, disease, fear, death).
- Damage mitigation: `EffectDamageResistance` takes the highest flat
  reduction per damage type; `EffectDamageImmunityIncrease`/`Decrease` give
  percent immunity (increase minus decrease, capped 0..100); the strongest
  applicable `EffectDamageReduction` combines with state DR (power bypass
  rule unchanged). Temporary hit points (`EffectTemporaryHitpoints`) are
  added to `CombatState.tempHp` on apply, absorbed before HP in
  `applyDamage` (`DamageResult.absorbed`), and subtracted on removal.
- Instant effects: `EffectDamage` -> `applyDamage` (amount, type, power);
  `EffectHeal` -> `heal`; `EffectDeath` -> kills unless immune to
  `IMMUNITY_TYPE_DEATH`; `EffectResurrection` -> raises a dead creature to
  1 HP; `EffectVisualEffect` records a `VisualEvent` in
  `EngineCtx.visualEvents`. Instant-only types applied with a non-instant
  duration are not stored.

## Icons

`effectIconId(effect)` maps the effect type/parameters to an
`EFFECT_ICON_*` row (AC inc 35, AC dec 36, ability increases 27/59/61/63/65/67
and decreases 28/60/62/64/66/68, saves 39/40, skills 43/44, resistance 1,
regenerate 2, DR 3, temp HP 4, ...), `EffectIcon(n)` uses row `n` (1..255),
and `effectIconResref(rules, effect)` resolves the row's `Icon` column from
`effecticons.2da` through the live content stack. Hidden icons return 0/"".
Visual effects have no icon row.

## Natives (IDs from EE nwscript.nss)

- Constructors: all `Effect*` families in the corpus frequency table,
  including damage/heal/death/resurrection, ability/AC/attack/damage/
  saving-throw/skill increases and decreases, resistance, DR, immunity,
  spell immunity, temp HP, regeneration, movement speed, mental/condition
  effects, polymorph, swarm, AOE, beam, summon, icon, hit-point-change,
  modify-attacks, spell-level absorption, dispel, bonus feat, run-script.
- Modifiers: `MagicalEffect`, `SupernaturalEffect`, `ExtraordinaryEffect`,
  `UnyieldingEffect`, `TagEffect`, `SetEffectSpellId`,
  `VersusRacialTypeEffect`, `VersusAlignmentEffect`, `VersusTrapEffect`,
  `HideEffectIcon`, `EffectIcon`, `EffectLinkEffects`.
- Runtime: `ApplyEffectToObject`, `ApplyEffectAtLocation` (locations are
  M2.7; instant visual effects record target 0, persistent effects drop),
  `RemoveEffect`, `GetFirstEffect`, `GetNextEffect`, `GetIsEffectValid`,
  `GetEffectType(effect, bAllTypes)`, `GetEffectSubType`,
  `GetEffectCreator`, `GetEffectSpellId`, `GetHasSpellEffect`,
  `GetHasFeatEffect`, `GetEffectInteger`/`GetEffectFloat`/
  `GetEffectString`/`GetEffectObject`, `GetEffectTag`, `GetEffectDuration`,
  `GetEffectDurationRemaining`, `GetEffectLinkId`,
  `GetLastRunScriptEffect`, `GetLastRunScriptEffectScriptType`.

`GetEffectType` returns `EFFECT_TYPE_INVALIDEFFECT` (0) for the legacy
hidden types (Appear, Cutscene Dominated, Damage, Death, Disappear, Heal,
HitPointChangeWhenDying, Knockdown, ModifyAttacks, SummonCreature, Taunt,
Wounding) unless `bAllTypes` is nonzero, matching EE. `EffectRunScript`
stores its scripts/interval/data and records the last-run script type
fields, but the on-applied/removed/interval script callbacks are not fired
yet. `EffectSummonCreature`/`EffectAreaOfEffect`/`EffectPolymorph` etc.
store their parameters; their world effects land with M2.7/M2.8.
