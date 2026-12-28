# newnw items, inventory, equipment and stores (M2.5)

newnw-defined item runtime semantics and the NWScript item natives.
Implementation: `src/newnw/items.nim` (item sheets, inventory/equipment,
item properties, `baseitems.2da` access, templates, stores, gold, natives),
`src/newnw/natives.nim` (`ItemProperty`/`ItemSheet`/`ItemStore`, `EngineCtx`
registries, `CombatState`/`Character` equipment aggregates), `src/newnw/nwvm.nim`
(`vkItemProperty`/`nkItemProperty`/`nrItemProperty` for
`ENGINE_STRUCTURE_4`), `src/newnw/combat.nim` (equipment stat integration),
`src/newnw/rules.nim` (item ability/skill/feat bonuses), `src/newnw/world.nim`
(event-loop property expiry). Native IDs and argument counts follow the
mined EE frequency table / `nwscript.nss`.

## Item objects and sheets

- An item is an `okItem` world object with a sheet in `EngineCtx.items[id]`
  holding `baseItem` (row in `baseitems.2da`), `identified`, `stackSize`,
  `charges`, `droppable`, `pickpocketable`, `cursed`, `cost`, `appearance`,
  `possessor`, `equippedSlot` (`-1` when unequipped) and attached
  `properties` (itemproperty handles in application order).
- `possessor` is the containing creature/placeable/item object; the
  possessor's inventory is `EngineCtx.inventory[possessor]` in insertion
  order (equipped items stay in that list). `GetFirstItemInInventory` /
  `GetNextItemInInventory` iterate it with a per-object cursor.
- `CreateItemOnObject` resolves `<template>.uti` through the world's
  `resources` resolver, parses the GFF root (`BaseItem`, `Tag`,
  `LocalizedName`, `Charges`, `StackSize`, `Cost`, `Droppable`,
  `Pickpocketable`, `ItemCursed`, `PropertiesList`), clamps the stack to the
  base item's `Stacking` column and adds the item to the target's inventory.
  Missing templates return `OBJECT_INVALID`.
- `destroyObject` removes the item from its possessor, drops attached
  properties and recomputes the possessor's equipment; destroying a container
  detaches its contents.
- `baseitems.2da` columns consumed: `NumDice`, `DieToRoll`, `CritThreat`,
  `CritHitMult`, `WeaponType`, `RangedWeapon` (`WeaponProfile`),
  `BaseAC`, `BaseCost`, `Stacking`, `TenthLBS`, `EquipableSlots` (bitmask,
  bit N = `INVENTORY_SLOT_N`; missing cell = any slot allowed).

## Item properties

- Script-visible `itemproperty` values are `uint32` handles into
  `EngineCtx.itemProps`. The value carries the six NWN fields: `propType`
  (`ITEM_PROPERTY_*`), `subtype`, `costTable`, `costTableValue`, `param1`,
  `param1Value`, plus newnw runtime fields `durationType` (`-1` template,
  `0` instant, `1` temporary, `2` permanent), `durationMs`, `expireMs`,
  `attachedItem` and `tag`.
- Constructors map their script arguments into those fields: the primary
  selector goes to `subtype` (ability, skill, damage type, saving-throw base
  type, alignment/race, spell, feat etc.) and the bonus/penalty/damage goes
  to `costTableValue`. Three-argument "vs" damage constructors keep the
  target in `subtype` and the damage type in `param1`. `OnHitProps` keeps
  property/DC/special in `subtype`/`param1`/`param1Value`.
- `AddItemProperty` binds an unattached template handle in place; applying
  an already-attached handle copies it to a fresh handle so one template can
  be applied to many items. `RemoveItemProperty` deletes the handle from that
  item only. `GetIsItemPropertyValid` is true for existing handles whose
  attached item still exists.
- Temporary properties with `fDuration > 0` expire at
  `simMs + round(fDuration*1000)`; `fDuration <= 0` and permanent properties
  never expire. `World.pass` runs property expiry after effect expiries and
  before heartbeats; `World.advance` stops at the next expiry. Expiry
  recomputes equipment on the affected possessor.
- Item properties are plain value data for M2.6 save/load.

## Equipment and derived statistics

Equipment slots are `INVENTORY_SLOT_*` 0..17 (head, chest, boots, arms,
right/left hand, cloak, rings, neck, belt, ammo, creature weapons, creature
armour). `equipItem` validates the slot, the base item's `EquipableSlots`
mask and ownership, unequips a previous occupant, and records
`lastEquipped`/`lastUnequipped` (and their `By` objects) for the
`GetPCItemLast*` natives. `ActionEquipItem`, `ActionUnequipItem`,
`ActionPutDownItem`, `ActionTakeItem`, `ActionEquipMostEffectiveArmor`,
`ActionEquipMostDamagingMelee` and `ActionEquipMostDamagingRanged` execute
immediately on `OBJECT_SELF`.

`recomputeEquipment` rebuilds `CombatState` equipment aggregates from the
equipped items' base stats and properties:

| Property / base stat | Aggregate effect |
|---|---|
| base `BaseAC` in chest/hand slots | `equipAc` |
| `AC_BONUS` / `DECREASED_AC` | `equipAc` ± value |
| `ENHANCEMENT_BONUS` on a weapon | weapon `attackBonus`, `enhancement` (power), `equipDamage` + value |
| `ENHANCEMENT_BONUS` on armour/shield | `equipAc` + value |
| `ENHANCEMENT_BONUS_VS_*` / `ATTACK_BONUS_VS_*` / `AC_BONUS_VS_*` | stored as properties; no aggregate yet |
| `ATTACK_BONUS` / `ATTACK_PENALTY` | `equipAttack` ± value |
| `DAMAGE_BONUS` | `equipDamage` + deterministic value (see below) |
| `DAMAGE_PENALTY` | `equipDamage` − value |
| `ABILITY_BONUS` / `DECREASE_ABILITY` | `Character.itemAbility[ability]` ± value |
| `SKILL_BONUS` / `DECREASE_SKILL` | `Character.itemSkills[skill]` ± value |
| `SAVING_THROW_BONUS` / `..._SPECIFIC` / decreased variants | `equipFort`/`equipWill`/`equipReflex` by subtype (1 Fort, 2 Will, 3 Reflex) |
| `BONUS_FEAT` | `Character.itemFeats` (raw value; `GetHasFeat` checks it) |
| `DAMAGE_RESISTANCE` | `equipResistance[type]` = max of applied values |
| `DAMAGE_IMMUNITY` | `equipDamageImmunity[type]` (summed, clamped 0..100) |
| `DAMAGE_REDUCTION` (subtype = power, costTableValue = soak) | best `equipDamageReduction`/`Power` (largest soak, then power) |
| `IMMUNITY_MISC` | `equipImmunityMask` bits (mind spells, poison, disease, fear, paralysis, critical hits, death magic) |
| `HASTE` | weapon attack bonus +1, `equipAc` +1 |
| `KEEN` | weapon crit range at least 19-20 (`critRange = 2`) |

`DAMAGE_BONUS` dice constants (`IP_CONST_DAMAGEBONUS_*` 6..15) are mapped to
a deterministic flat average (1d4=2, 1d6=3, 1d8=4, 1d10=5, 2d6=7, 2d8=9,
2d4=5, 2d10=11, 1d12=6, 2d12=13); flat constants 1..5 and 16..20 add
1..5 and 6..10 respectively.

Consumers:

- `effectiveWeapon` prefers the equipped right-hand weapon (else the left
  hand weapon), then `CombatState.weapon`, then the unarmed profile.
- `attackBonus` adds `equipAttack`; `armorClass` adds `equipAc`;
  `savingThrowTotal` adds `equipFort/Reflex/Will`; `abilityScore` adds
  `itemAbility`; `skillRank`/`skillTotal` add `itemSkills`.
- `applyDamage` includes equipment damage immunity, resistance and DR
  (bypassed by weapon enhancement power) alongside state and effect values;
  `GetIsImmune` and `GetIsWeaponEffective` include the equipment mask/DR.
- `GetWeaponRanged` reports whether the effective weapon is ranged.

## Weight, value and gold

- `GetWeight(target)` returns pounds (floor of tenths / 10): for a creature
  or placeable, the sum of inventory items; for an item, its own weight
  (`baseitems.TenthLBS` × stack size).
- `GetGoldPieceValue(item)` is the item's `cost` when set, otherwise
  `baseitems.BaseCost` × stack size.
- Creature gold lives in `EngineCtx.gold[id]`. `GiveGoldToCreature` adds
  (negative subtracts, clamped at 0); `TakeGoldFromCreature(amount, target,
  destroy)` fails unless the target has enough, or takes what is there when
  `destroy` is TRUE.

## Stores and merchants

- Store state (`EngineCtx.stores[placeable]`, `ItemStore`) holds `gold`
  (`-1` = does not buy), `maxBuyPrice` (`-1` unlimited), `identifyCost`
  (default 100), `markup`, `markdown` and `openFor`.
- `OpenStore(store, pc, bonusMarkup, bonusMarkdown)` opens a store for a
  player, adding the bonus percentages to its markup/markdown.
  `GetStoreGold` returns `-2` when no store state exists; `SetStoreGold`,
  `SetStoreMaxBuyPrice` configure it. `loadStoreTemplate` reads `.utm`
  `Gold`, `MaxBuyPrice`, `IdentifyPrice` (`identifyCost`), `MarkUp` and
  `MarkDown`; `StoreList` stock import is deferred.
- `buyPrice` = value × (100 + markup) div 100; `sellPrice` = value ×
  max(0, 100 − markdown) div 100. `buyFromStore` transfers an item from the
  store's inventory to the player for `buyPrice` (player pays; store gold
  rises when it uses gold). `sellToStore` transfers from player to store for
  `sellPrice`, respecting store gold (`< 0` refuses) and `maxBuyPrice`.
  The store's own coins live in its `ItemStore.gold`, not creature gold.

## Natives

Implemented (id, native): inventory/equipment 155 `GetItemInSlot`, 339/340
`GetFirst/NextItemInInventory`, 29 `GetItemPossessor`, 30
`GetItemPossessedBy`, 31 `CreateItemOnObject`, 32 `ActionEquipItem`, 33
`ActionUnequipItem`, 35 `ActionPutDownItem`, 136 `ActionTakeItem`, 399/400
`ActionEquipMostDamagingMelee/Ranged`, 404 `ActionEquipMostEffectiveArmor`;
item queries/setters 397 `GetBaseItemType`, 398 `GetItemHasItemProperty`,
401 `GetItemACValue`, 570 `GetHasInventory`, 475 `GetNumStackedItems`,
586/705 `Get/SetDroppableFlag`, 786/787 `Get/SetPickpocketableFlag`,
744/745 `Get/SetItemCursedFlag`, 605/606 `Get/SetItemStackSize`, 607/608
`Get/SetItemCharges`, 311 `GetGoldPieceValue`, 332/333
`Get/SetIdentified`, 706 `GetWeight`, 732 `GetItemAppearance`, 511
`GetWeaponRanged` (world/combat natives); gold 418 `GetGold`, 322
`GiveGoldToCreature`, 444 `TakeGoldFromCreature`; properties 609
`AddItemProperty`, 610 `RemoveItemProperty`, 611 `GetIsItemPropertyValid`,
612/613 `GetFirst/NextItemProperty`, 614 `GetItemPropertyType`, 734
`GetItemPropertySubType`, 615 `GetItemPropertyDurationType`, 769/770
`GetItemPropertyCostTable/Value`, 771/772
`GetItemPropertyParam1/Param1Value`, 854/855 `Get/TagItemProperty`; property
constructors 616–688, 733, 739, 758, 845–847, 954 (`ItemProperty*`);
last-equip events 727–730 `GetPCItemLast*`; stores 378 `OpenStore`, 759/760
`Get/SetStoreGold`, 762 `SetStoreMaxBuyPrice`.
