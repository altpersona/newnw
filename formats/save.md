# newnw save/load and BIC import (M2.6)

Implementation: `src/newnw/save.nim`, `src/newnw/campaign.nim`,
`src/newnw/world.nim`, `src/newnw/natives.nim`.
Fixtures: `tests/fixtures/save_v1.json` (golden save),
`tests/fixtures/char_sample.bic` (synthetic BIC). Tests:
`tests/save_tests.nim`, `tests/bridge_tests.nim`.

## Save document

The save file is a single UTF-8 JSON object with `"format": "newnw-save"` and
`"version": 1`. Newnw-invented format: the original engine's save format is
not reused. Load rejects a different format or version with `ValueError`.

Top-level fields:

| Field | Contents |
|---|---|
| `simMs`, `round`, `maxBurst`, `rng` | event-loop clock anchor and deterministic RNG state (`rng` is the 64-bit state stored as a signed JSON integer bit-pattern) |
| `clock` | `GameClock` fields (`hoursPerDay`, `daysPerMonth`, `monthsPerYear`, `dawnHour`, `duskHour`, `minPerHour`, `gameMs`, `simMs`, `baseSimMs`, `baseGameMs`) |
| `nextId`, `moduleId`, `areaId`, `nextEffectId`, `nextEffectSeq`, `nextItemPropId`, `nextLocId` | object/effect/item-property/location handle counters |
| `objects` | array in object-id order: `id`, `kind` (enum name), `tag`, `name`, `resref`, `areaId`, `isPC`, `commandable`, script slots (`onHeartbeat`, `onAttacked`, `onDamaged`, `onDeath`, `onUserDefined`, plus M2.7 `onOpen`, `onClosed`, `onUsed`, `onFailToOpen`, `onEnter`, `onExit`, `onConversation`, `onSpawn`, `onClick`), `eventScripts` (slot id string keys), M2.7 space state (`doorOpen`, `locked`, `keyRequired`, `keyTag`, `useable`, `transitionFlags`, `transitionTo`, `transitionTarget`, `triggerType`, `triggerPoly`, `placeableType`, `appearance`), M2.8 `plot`, `masterId`, `associateType`, position/facing, `nextHeartbeatMs` (new fields are optional when loading older saves) |
| `locals` | object id → `{name: {kind, v}}`; kinds `int`, `float`, `string`, `object`, `location`, `vector` (actions are not persisted) |
| `chars` | object id → `Character` (race, subRace, gender, alignment[2], baseAbilities[6], abilityBonuses[6], xp, current/max HP, baseSkills, feats, sizeCategory, effect/item aggregates, classes `[{classId, level}]`) |
| `combat` | object id → full `CombatState` including AC, bonuses, targets, dead/combat flags, weapon and equip weapon profiles, immunity mask, resistance/immunity/damage-taken maps, effect and equipment aggregates, temp HP |
| `effects` | effect handle → complete `Effect` value data (type, subtype, durations, expire/tick times, creator, spell, tag, int/float/string/object segment arrays, icon, vs-* filters, links/children/parent, applied target, link id, sequence) |
| `appliedEffects` | `[{target, handles}]` — target → applied effect handles in application order |
| `items`, `itemProps`, `inventory`, `gold`, `stores` | item sheets, six-field item properties (with duration/expiry/tag), possessor → item handle list in order, gold per object, merchant store state |
| `locations` | location handle → `{areaId, x, y, z, facing}` |
| `startLocation` | module entry location (`Mod_Entry_*`, optional) |
| `questLogs` | object id → `{states: {plotID: state}, xpAwarded: [plotID...]}` (M2.8 journal state) |
| `maxHenchmen` | `SetMaxHenchmen` value (default 1) |
| `moduleEvents` | `{death, dying, rest, respawn}` module player-event script slots read from `module.ifo` (M2.8) |
| `campaign` | `{databases: [[row...], ...]}` snapshot of in-memory campaign variables (see below) |

### Persistence boundaries

- Plain value data only: everything needed to keep rules/combat/effects/items
  behavior after reload is stored, including derived aggregates.
- **Not persisted** (rebuilt or transient): delayed commands (`World.delayed`),
  assigned action queues, queued space commands (`World.cmdQueues`), active
  movement paths (`World.moves`), trigger containment sets
  (`World.triggersInside`), area walkmesh spaces (`World.spaces`, derived from
  area/tileset `.set`/`.wok` resources), VM programs/actions captured in
  locals, cursor positions for enumeration natives, visual events,
  `host.errors`, and `lastEquipped`/`lastUnequipped`/`lastLocation` scratch
  fields. M2.8 interaction transients are also not persisted: active
  conversations (`World.convs`), the dialogue transcript/`lastConversation`,
  parsed dialogue cache, pending rests (`World.restDue`), follower rules
  (`World.followers`), `lastSpeakerId`/`lastPCRested`/`lastRestEventType`/
  `lastPlayerDied`/`lastRespawnPresser`, and the `module.jrl` journal
  definitions (derived from the module resource). Associate links survive
  through the object `masterId`/`associateType` fields.
- On load, derived indexes (`areas`, `pcs`, `residents`, `tags`, `hbIds`,
  `nextHbMs`) are rebuilt in object-id order. Heartbeat scheduling resumes
  from each saved object's `nextHeartbeatMs`.
- Campaign variables are embedded only when the store is in-memory (the
  default for tests and the CLI). A file-backed campaign DB is authoritative
  and is not copied into every save; `loadWorld(..., campaignPath = path)`
  reattaches it instead of overwriting it.
- `formats/world.md` "M2.6 script bridge" lists the runtime locals, location,
  event and campaign natives whose values this save covers.

## Campaign DB (server-state SQLite)

`src/newnw/campaign.nim` stores campaign variables in SQLite, either a file
(server-state DB) or `:memory:` (lazy default in `World.campaign`). Table:

```sql
CREATE TABLE campaign_variables (
  database_tag TEXT NOT NULL, name TEXT NOT NULL, vtype INTEGER NOT NULL,
  int_val INTEGER, float_val REAL, str_val TEXT,
  loc_area INTEGER, loc_x REAL, loc_y REAL, loc_z REAL, loc_facing REAL,
  PRIMARY KEY (database_tag, name));
```

`vtype`: 1 int, 2 float, 3 string, 4 location, 6 JSON. Setting a variable
replaces its type (other value columns reset). Reading with the wrong type
returns the neutral default (0 / 0.0 / "" / "null" / empty location).
`DeleteCampaignVariable` removes one variable; `DestroyCampaignDatabase`
removes every variable in a database tag.

| ID | Native | Notes |
|---:|---|---|
| 590/596 | `SetCampaignInt` / `GetCampaignInt` | 3rd/4th `player` argument is accepted and ignored (global campaign DB) |
| 589/595 | `SetCampaignFloat` / `GetCampaignFloat` | same |
| 593/599 | `SetCampaignString` / `GetCampaignString` | same |
| 592/598 | `SetCampaignLocation` / `GetCampaignLocation` | locations stored as area handle + position + facing |
| 1002/1003 | `SetCampaignJson` / `GetCampaignJson` | JSON text stored verbatim; missing returns `"null"` |
| 601 | `DeleteCampaignVariable` | |
| 594 | `DestroyCampaignDatabase` | |

Deferred: `StoreCampaignObject` (602) / `RetrieveCampaignObject` (603) — the
EE compiler arity (5/6 arguments) could not be confirmed from installed
corpora; revisit when a script needs serialized objects.

## BIC import

`importBic(world, bytes, areaId = 0)` reads an NWN `.bic` GFF root and creates
a PC creature object (`okCreature`, `isPC = true`) in the world:

| BIC field | newnw mapping |
|---|---|
| `FirstName`, `LastName`, `Tag`, `TemplateResRef` | object name (`"First Last"`, trimmed), tag, resref |
| `Race`, `Gender`, `Subrace` | `Character.race/subRace/gender` |
| `Str`, `Dex`, `Con`, `Int`, `Wis`, `Cha` | `baseAbilities` |
| `GoodEvil`, `LawfulChaotic` | `alignment = [GoodEvil, LawfulChaotic]` |
| `ClassList[].Class/ClassLevel` | `classes` in list order |
| `Experience`, `CurrentHitPoints`, `MaxHitPoints` | `xp`, `currentHp`, `maxHp` |
| `FeatList[].Feat` | `feats` |
| `SkillList` row index / `Rank` | `baseSkills[index] = rank` when > 0 |
| `CreatureSize` | `sizeCategory` (default 3 medium) |
| `ScriptHeartbeat/Attacked/Damaged/Death/UserDefine` | object script slots |
| `XPosition/YPosition/ZPosition/XOrientation` | object position/facing |
| `Gold` | `ctx.gold[objectId]` |
| `ItemList` | inventory items (base item, tag, name, stack size, charges, flags, cost, `PropertiesList` as permanent item properties) |
| `Equip_ItemList` | items created into inventory and equipped into the GFF struct id slot (equip validation retried without base-item mask when rules are absent) |

BIC spell memorization, quickslots, appearance/body parts, factions and
per-level history (`LvlStatList`) are not imported yet; they are deferred
until the gameplay/visual milestones need them. `newnw bic import <file.bic>
[--out <save.json>]` runs the importer and writes a `newnw-save` document.
