# newnw combat rules (M2.3)

newnw-defined combat semantics and combat-native behavior. Implementation:
`src/newnw/combat.nim` (pure rules + `CombatState` in `natives.nim`) and
`src/newnw/world.nim` (event loop, event scripts, natives). Native IDs and
argument counts follow nwscript.nss (base 8193.37-17).

## Deterministic RNG and dice

`World.rng` is a SplitMix64 stream seeded with `DefaultCombatSeed`
(`0x9E3779B97F4A7C15`), so combat is reproducible per world. Re-seeding is
`world.rng = Rng(state: seed)`.

- `Random(nMax)` -> `0 ..< nMax`; `0` when `nMax <= 0`.
- `d2`..`d100` (`dN(nNumDice=1)`) -> sum of `nNumDice` uniform rolls in
  `1..N`; `0` when `nNumDice <= 0`. `rollDice` uses rejection sampling to
  avoid modulo bias.

## Derived combat statistics

Per-object combat state is `EngineCtx.combat[objectId]` (`CombatState`; a
default state exists for any object via `initCombatState` with
`babOverride = -1`, uncapped DEX, `destroyable/raiseable = true`).

- **Attack bonus**: `BAB + STR mod` (melee) or `DEX mod` (weapon `ranged`) +
  size modifier + weapon `attackBonus` (equipped weapon preferred, M2.5) +
  state `attackBonus` + equipment `equipAttack`.
  - BAB: `state.babOverride` when `>= 0` (`SetBaseAttackBonus`), otherwise
    the character's class-table BAB (`rules.baseAttackBonus`).
  - Weapon: `state.weapon` when it has dice, else the size-based unarmed
    profile (1d2 tiny/small, 1d3 medium, 1d4 large, 1d6 huge; bludgeoning,
    crit 20/x2).
- **Armor class**: `10 + armor + shield + natural + deflection + dodge +
  misc + DEX mod (capped by ac.maxDex when >= 0) + size modifier`
  plus equipment `equipAc` (base armour/shield AC and AC properties, M2.5).
- **Size modifier**: tiny +2, small +1, medium 0, large -1, huge -2
  (applied to both attack rolls and AC).
- **Saves**: class base save from each class's saving-throw table plus
  ability modifier (Fort CON, Reflex DEX, Will WIS) plus state
  `fortBonus/reflexBonus/willBonus` plus equipment `equipFort`/`equipReflex`/`equipWill`.
- **Weapon profile from items**: `weaponFromBaseItem(rules, baseItemRow)`
  reads `baseitems.2da`: `NumDice`, `DieToRoll`, `CritThreat` (1 => 20,
  2 => 19-20), `CritHitMult`, `RangedWeapon` (non-empty => ranged), and
  maps `WeaponType` 1/2/3 to piercing/bludgeoning/slashing. Rows without
  weapon dice return none. Equipped items (M2.5, `formats/items.md`)
  populate the equipment aggregates (`equipWeapon`, `equipAc`, etc.);
  `GetWeaponRanged` reports whether the effective weapon is ranged.

## Attacks

`resolveAttack(rng, attackBonus, targetAc, weapon, damageBonus)`:

1. Roll d20. Natural 1 always misses. Natural 20 always hits and threatens.
   Otherwise hit when `d20 + attackBonus >= AC`.
2. Threat when the roll is `>= 21 - critRange` (default range 1 => 20).
   Confirm with a second attack roll: natural 1 fails, natural 20 confirms,
   otherwise `d20 + attackBonus >= AC`.
3. Damage on a hit: `max(1, weapon dice + weapon.flatDamage + damageBonus)`
   where `damageBonus` is the governing ability modifier plus state
   `damageBonus`; a confirmed crit multiplies the total by
   `critMultiplier`.

Iterative attacks per round: `1 + (BAB - 1) div 5` (BAB 1-5 one, 6-10 two,
11-15 three, 16+ four); BAB <= 0 still gets one attack.

## Damage mitigation and damage bookkeeping

`EngineCtx.applyDamage(targetId, amount, damageType, power)` applies, in
order:

1. Percent immunity per `DAMAGE_TYPE_*` value (state, effect and equipment
   tables): `>= 100` => immune (0 damage, `immune = true`); otherwise scales
   damage by the largest applicable percentage.
2. Flat resistance per damage type (state, effect and equipment tables),
   capped at remaining damage.
3. Damage reduction (state, effect and equipment DR): applies to physical
   types (bludgeoning/piercing/slashing) only, bypassed when the attacker
   weapon's `enhancement` (power) `>=` the DR power.

Applied damage subtracts HP, accumulates `damageTaken[type]` and
`totalDamageTaken` lifetime counters, records the triggering event in
`lastDamageTaken`/`lastDamageTotal` (`GetDamageDealtByType` and
`GetTotalDamageDealt` report that last damage event's applied damage, per
type / total, matching the oracle's OnDamaged semantics), and marks the
creature dead at 0 HP.
Characters use their `Character.currentHp/maxHp`; sheet-less creatures use
`CombatState.hp/maxHp` (a first hit on an unconfigured sheet-less creature
gives it a 1 HP pool). Dead creatures take no further damage and `heal`
does not raise them (raising belongs to effects, M2.4). `GetIsDead` checks
character HP <= 0 or combat `dead`; `SetCurrentHitPoints` keeps the dead
flag in sync. `SetIsDestroyable` stores destroyable/raiseable/
selectableWhenDead flags (corpse lifecycle itself is not implemented yet).

## Saves and skill checks

- `FortitudeSave` / `ReflexSave` / `WillSave` return 1 on success, 0 on
  failure, 2 when immune to the save type without rolling. Natural 1 fails,
  natural 20 succeeds, otherwise `d20 + total save >= DC`. Immunity mapping
  `SAVING_THROW_TYPE_* -> IMMUNITY_TYPE_*`: mind spells 1, poison 2,
  disease 3, fear 4, death 11->32, trap 14->5, paralysis 20->6.
- `GetIsImmune(creature, nImmunityType)` reads bit `nImmunityType` of
  `state.immunityMask` (0..63; 0 or invalid => 0).
- `GetIsSkillSuccessful(target, skill, DC)`: `d20 + skill total >= DC` with
  no natural-1/20 rule; skill total is `rules.skillRank` (ranks + key-ability
  modifier, -1 for unknown skills on a character sheet, 0 for no sheet).

## Combat event loop

`startCombat(w, attacker, target)` marks the attacker in combat (if either
is dead/not a creature or attacker == target, no-op), sets
`attackTarget`/`attemptedTarget`, rolls initiative `d20 + DEX mod` on first
entry, and schedules its first turn at the next round boundary
(`(simMs div 6000 + 1) * 6000`). `ActionAttack(target, bPassive)` calls
`startCombat` with `OBJECT_SELF` (passive currently ignored).

Each event-loop pass runs in this order: delayed commands -> action queues
-> combat turns -> effect timers -> heartbeats. A pass processes active
combatants whose `nextAttackMs <= simMs`, sorted by initiative descending
then object id ascending. A turn makes the iterative attack sequence against
its current target (stopping if either dies); then advances `nextAttackMs`
by one round.

Per attack:

- OnAttacked fires on the target (`evAttacked`, `otherId = attacker`) even
  on a miss.
- On a hit, `lastAttacker`/`lastDamager` on the target and `attemptedTarget`
  on the attacker are recorded, damage is applied, then OnDamaged fires
  (`evDamaged`, `otherId = attacker`) when damage applied > 0.
- On death, OnDeath fires (`evCreatureDeath`, `otherId = killer`; read with
  `GetLastKiller`), combat ends for the victim and for every combatant
  targeting it.
- A surviving target that is not in combat retaliates by entering combat
  against its attacker (next turn at the next round boundary).

`endCombat` clears `inCombat`, `attackTarget` and `attemptedTarget`.
`GetAttackTarget` / `GetAttemptedAttackTarget` return `OBJECT_INVALID` for
missing/invalid targets. `GetCurrentAction` returns `ACTION_ATTACKOBJECT`
(3) while in combat, else `ACTION_INVALID` (65535). `GetChallengeRating`
returns the character's total class levels as a float (0.0 otherwise).

## Combat natives (IDs from nwscript.nss)

| ID | Native | ID | Native |
|---:|---|---:|---|
| 0 | `Random` | 344 | `GetDamageDealtByType` |
| 37 | `ActionAttack` | 345 | `GetTotalDamageDealt` |
| 95-103 | `d2`,`d3`,`d4`,`d6`,`d8`,`d10`,`d12`,`d20`,`d100` | 346 | `GetLastDamager` |
| 108 | `FortitudeSave` | 361 | `GetAttemptedAttackTarget` |
| 109 | `ReflexSave` | 422 | `GetIsWeaponEffective` |
| 110 | `WillSave` | 437 | `GetLastKiller` |
| 116 | `GetAC` | 494 | `GetChallengeRating` |
| 274 | `GetIsImmune` | 511 | `GetWeaponRanged` (0 stub) |
| 316 | `GetAttackTarget` | 522 | `GetCurrentAction` |
| 320 | `GetIsInCombat` | 689 | `GetIsSkillSuccessful` |
| 323 | `SetIsDestroyable` | 735 / 736 | `GetActionMode` / `SetActionMode` |
| 494 | `GetChallengeRating` | 755 | `SetBaseAttackBonus` |

`SetActionMode` (736) / `GetActionMode` (735) read/write a bitmask of
`ACTION_MODE_*` ids (0..30) on `WorldObject.actionModes`; status non-zero
sets the bit, 0 clears it. Modes are stored state only (no stealth/feint
combat effect yet).

`GetAC`: creature -> computed AC; item/door/placeable -> 0; anything else
(area/module/waypoint/invalid) -> -1. `GetIsWeaponEffective`: 0 when the
target has DR the caller's weapon power cannot bypass or 100% immunity to
the weapon's damage type; 1 otherwise (invalid/non-creature versus => 1).
`GetLastKiller` returns the event's other object when it is a creature, else
`OBJECT_INVALID`. `GetLastDamager` reads the target's recorded last damager.

`GetCurrentHitPoints`/`GetMaxHitPoints` return combat-state HP for
sheet-less creatures that have combat state (0 otherwise).

## Boundaries / next integration

Effects (M2.4, `formats/effects.md`) populate the derived effect fields on
`CombatState`/`Character` (AC/attack/damage/save/skill/ability bonuses,
immunity mask, resistance/immunity tables, DR, temporary HP) and supply
`EffectDamage`/`EffectHeal`/`EffectDeath`/`EffectResurrection` through
`applyDamage`/`heal`/`killCreature`/`raiseCreature`. Temporary hit points
absorb damage before HP (`DamageResult.absorbed`). Items (M2.5, `formats/items.md`) resolve equipped weapons/armor/properties
into the separate `equip*` aggregate fields consumed by the same formulas.
