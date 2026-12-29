# newnw space model (M2.7)

Walkmesh parsing, area walkmesh composition, pathfinding, movement, area
objects (triggers, doors, placeables, waypoints, creatures) and transitions.
Implementation: `src/newnw/space.nim`, `src/newnw/world.nim`,
`src/newnw/natives.nim`, `src/newnw/save.nim`.
Tests: `tests/space_tests.nim`.

## Walkmesh files (WOK / PWK / DWK)

- newnw parses the ASCII walkmesh text produced by NWmax/CleanModels (the
  format in the shipped base data):
  `beginwalkmeshgeom <name>`, `node aabb|trimesh <name>`,
  `verts <n>` + `x y z` lines, `faces <m>` + `v0 v1 v2 ... <material>` lines.
  The face material is the last integer on the face line; vertex indices are
  the first three. PWK/DWK `node dummy` sections are skipped; dummy-only files
  give an empty walkmesh.
- **Binary `BMC ` walkmeshes are rejected** with a `ValueError`; no binary
  walkmesh exists in the current data set. A binary reader can be added when
  a real sample is available.
- Node `position`/`orientation` transforms are ignored: vertices are already
  in tile-local coordinates (spanning about -5..5 in x/y).
- Material ids follow the tileset palette: 0 Dirt, 1 Obscuring, 2 Grass,
  3 Stone, 4 Wood, 5 Water, 6 Nonwalk, 7 Transparent, 8 Carpet, 9 Metal,
  10 Puddles, 11 Swamp, 12 Mud, 13 Leaves, 14 Lava, 15 BottomlessPit,
  16 DeepWater, 17 Door, 18 Snow, 19 Sand. **Walkable** means any material
  except 6 (Nonwalk), 15 (BottomlessPit) and 16 (DeepWater); water and lava
  are walkable (surface penalties/damage are not modeled).

## Tileset and area walkmesh composition

- `parseTileset` reads the INI-style `*.set` text: `[GENERAL] Interior=0|1`
  plus each `[TILE<id>] Model=<resref>`.
- An area walkmesh is built from the ARE `Tile_List` (row-major:
  `index = row * Width + col`, row 0 at y = 0). Tile cell `(col,row)` is
  translated by `(col*10 + 5, row*10 + 5)` (`TileSize = 10`); its local
  vertices are rotated counter-clockwise by `Tile_Orientation * 90°` around
  the origin and lifted by `Tile_Height`. The tile's WOK comes from
  `[TILE<Tile_ID>] Model` + `.wok` resolved through the world resource
  resolver.
- `AreaSpace` carries the composed world-space triangles (`SpaceFace`) and
  per-face `links`. Adjacency links faces across shared **or partially
  collinear overlapping** edges (tile seams frequently split the same border
  differently on each side); a 10 m spatial grid limits pair checks.
  Pathfinding skips links whose target face is non-walkable.
- Tileset flags map to area queries: `GetIsAreaInterior` = tileset
  `Interior=1`; `GetIsAreaNatural` and `GetIsAreaAboveGround` are
  approximated as "not interior". `GetAreaSize` returns the ARE Width/Height.
- Dynamic blockers (closed doors, placeable PWK/DWK volumes) are not
  subtracted from the area walkmesh; pathfinding ignores them.

## Pathfinding

- `findPath(space, start, goal)` runs A* over walkable faces. Nodes are
  faces; links have a portal segment (shared edge overlap) and the move cost
  uses the portal midpoint. The heuristic is the face centroid to goal
  distance; ties break by face index (deterministic).
- Start/goal outside the walkable mesh snap to the nearest walkable point.
  Same-face paths return `[start, goal]`. Unreachable goals return an empty
  path.
- The face-chain path is simplified by line-of-sight: a segment is kept only
  when sampled points every 0.25 m stay on walkable faces.

## Movement and the event loop

- `ActionMoveToLocation` / `ActionMoveToObject` / `ActionMoveAwayFromObject` /
  `ActionMoveAwayFromLocation` (and the `ActionForceMoveTo*` variants; their
  timeout is not enforced) enqueue a command on `OBJECT_SELF`'s command queue
  (commandable creatures only). A queued command runs when the object is not
  already moving; movement commands occupy the object until arrival.
- Walk speed 1.5 m/s, run speed 4.0 m/s, movement simulation tick 100 ms
  (`MoveTickMs`). Each tick advances along the path, updates position and
  facing (`atan2` of the movement direction), then re-evaluates triggers.
- `JumpToLocation`/`JumpToObject` (and `ActionJumpTo*`) teleport immediately
  (queued for the Action form), cancel movement, snap to walkable mesh when
  the destination is off-mesh, and fire area/trigger exit and enter hooks.
- Event-loop pass order (see `formats/world.md`): delayed commands, action
  stacks, space command queues, movement ticks, combat turns, effect and
  item-property events, heartbeats. Space command/movement script hooks draw
  from the same per-timestamp burst budget.
- `ActionRandomWalk` currently completes without moving (deferred).

## GIT area objects

`loadAreaObjects` reads an area's `.git` GFF and creates objects in the area:
waypoints (`WaypointList`), triggers (`TriggerList`), doors (`Door List`),
placeables (`Placeable List`) and creatures (`Creature List`) in that order.
GIT instance fields override the corresponding template (`*.utw/.utt/.utd/
*.utp/.utc`) fields; templates are optional. Static `.gic` placeables are
not loaded (not script-visible). Creature objects get name, position, facing,
script slots and a full `Character` sheet plus equipped items via
`applyCreatureSheet` (shared with `spawnCreatureTemplateAt`): `HitPoints` /
`CurrentHitPoints` (fallback `HP` / `CurrentHP`), `Str/Dex/Con/Int/Wis/Cha`
(default 10), `Race`, `Gender`, `GoodEvil`/`LawfulChaotic` alignment,
`FeatList`, `ClassList`, size from the race's `appearance.2da`
`SIZECATEGORY` (fallback medium), and `Equip_ItemList` entries (struct id is
the inventory slot bitmask; the `EquippedRes` `.uti` is instantiated with
`createItemFromUti`, added to inventory and equipped, so weapons/armor feed
combat and AC aggregates).

Positions: doors/placeables use `X/Y/Z` + `Bearing` (radians); triggers,
waypoints and creatures use `XPosition/YPosition/ZPosition` + direction
vector `XOrientation/YOrientation` (`facing = atan2(Y, X)`); creature loading
also accepts `Bearing` or `X/Y/Z` fallbacks.

Object fields loaded:
- **Trigger**: `Type`, `LinkedTo`, `LinkedToFlags`,
  `ScriptOnEnter/ScriptOnExit/ScriptHeartbeat/OnClick/ScriptUserDefine`, and
  the `Geometry` point list (relative XY offsets from the trigger position;
  containment is a 2D point-in-polygon test with boundary inside, ignoring Z).
- **Door**: `OpenState`, `Locked`, `KeyRequired`, `KeyName`, `LinkedTo`,
  `LinkedToFlags`, `OnOpen/OnClosed/OnFailToOpen/OnClick/OnDamaged/OnDeath/
  OnHeartbeat/OnUserDefined`.
- **Placeable**: `Locked`, `KeyRequired`, `KeyName`, `Useable`, `Type`,
  `Appearance`, `OnUsed/OnClick/OnOpen/OnClosed/OnDamaged/OnDeath/
  OnHeartbeat/OnUserDefined`.
- **Waypoint**: position/facing.
- **Creature**: `HitPoints/CurrentHitPoints` (fallback `HP/CurrentHP`),
  `Str/Dex/Con/Int/Wis/Cha`, `Race`, `Gender`, `GoodEvil/LawfulChaotic`,
  `FeatList`, `ClassList`, `Equip_ItemList`, `Conversation`, and
  `ScriptHeartbeat/ScriptAttacked/ScriptDamaged/ScriptDeath/ScriptSpawn/
  ScriptUserDefine`.

`resolveTransitions` resolves each `LinkedTo` tag: `LinkedToFlags` 1 links
to a door, 2 to a waypoint; other values search any object kind. The resolved
id is `WorldObject.transitionTarget` (`GetTransitionTarget`). Note that the
module loader does not fire creature `OnSpawn` hooks at load (deferred).

## Triggers and area transitions

- Entering/exiting a trigger polygon while moving or jumping runs the
  trigger's `ScriptOnEnter` / `ScriptOnExit` with the trigger as
  `OBJECT_SELF` and the creature as `GetEnteringObject()` /
  `GetExitingObject()`. Trigger event kinds are `evTriggerEnter` /
  `evTriggerExit`.
- A trigger with a resolved `transitionTarget` automatically transition the
  entering creature after its OnEnter script: to a waypoint's area/position,
  or near a linked door (`facing = door.facing + PI`, 1 m in front). Area
  changes run trigger exits, the old area's `OnExit` (other = creature), the
  new area's `OnEnter` (other = creature), then re-evaluate triggers in the
  destination area.

## Doors, locks, placeables

- Doors start open when `OpenState != 0`. Opening a locked door succeeds only
  if the door has a `KeyName` and the acting creature carries an item whose
  tag or resref matches it; the key unlocks and opens the door. Failure runs
  `OnFailToOpen` (event kind `evDoorOpen`, other = actor). Opening runs
  `OnOpen` (`GetLastOpenedBy` = actor) and then transitions the acting
  creature when the door has a transition target; closing runs `OnClosed`.
- `DoDoorAction(door, nAction)`: 0 = open, 1 = unlock, others (bash, ignore,
  knock) are no-ops for now. Unlock succeeds when the door is not key-required
  or the actor holds the key. Lockpicking and bashing are not modeled.
- `GetIsDoorActionPossible(door, nAction)` reports whether open/unlock would
  succeed for `OBJECT_SELF`. `SetLocked`/`GetLocked` cover doors and
  placeables. `GetBlockingDoor` always returns `OBJECT_INVALID`.
- Placeables: `Useable` flag gates use; `ActionInteractObject` /
  `DoPlaceableObjectAction(p, 0)` run `OnUsed` with `GetLastUsedBy` = actor
  (`evUsed`). Locked or non-useable placeables cannot be used. Unlock/bash
  actions and `GetIsPlaceableObjectActionPossible` for them are not modeled.
  Inventory/stores use the M2.5 store natives from the OnUsed script.

## Natives (M2.7)

| ID | Native |
|---:|---|
| 10 / 143 | `SetFacing` / `SetFacingPoint` |
| 20 / 21 / 22 / 23 / 360 | `ActionRandomWalk` (no-op) / `ActionMoveToLocation` / `ActionMoveToObject` / `ActionMoveAwayFromObject` / `ActionMoveAwayFromLocation` |
| 382 / 383 | `ActionForceMoveToLocation` / `ActionForceMoveToObject` |
| 196 / 214 | `ActionJumpToObject` / `ActionJumpToLocation` |
| 385 / 313 | `JumpToObject` / `JumpToLocation` |
| 43 / 44 / 329 | `ActionOpenDoor` / `ActionCloseDoor` / `ActionInteractObject` |
| 337 / 338 | `GetIsDoorActionPossible` / `DoDoorAction` |
| 324 / 325 / 336 | `SetLocked` / `GetLocked` / `GetBlockingDoor` |
| 197 / 198 / 863 | `GetWaypointByTag` / `GetTransitionTarget` / `SetTransitionTarget` |
| 411 | `GetStartingLocation` (module.ifo `Mod_Entry_*`) |
| 587 / 835 | `GetUseableFlag` / `SetUseableFlag` |
| 546 / 547 | `GetIsPlaceableObjectActionPossible` / `DoPlaceableObjectAction` |
| 326 / 330 / 826 | `GetClickingObject` / `GetLastUsedBy` / `GetPlaceableLastClickedBy` |
| 716 / 725 / 726 / 829 | `GetIsAreaInterior` / `GetIsAreaNatural` / `GetIsAreaAboveGround` / `GetAreaSize` |
| 227 / 228 / 229 | `GetNearestObject` / `GetNearestObjectToLocation` / `GetNearestObjectByTag` |
| 38 / 226 | `GetNearestCreature` / `GetNearestCreatureToLocation` |
| 243 / 600 | `CreateObject` / `CopyObject` |

Existing event arg natives (`GetEnteringObject`, `GetExitingObject`,
`GetLastOpenedBy`, `GetLastClosedBy`) read the event's other object, so trigger
and door hooks report the acting creature. Nearest-object queries search the
origin's area, exclude the reference object, sort by squared distance then
object id, and treat `nNth` as 1-based.

`CreateObject` (243) builds one object from its template at a location:
CREATURE(1) `.utc` (sheet + `OnSpawn` script fired), ITEM(2) `.uti`,
TRIGGER(4) `.utt`, DOOR(8) `.utd`, WAYPOINT(32) `.utw`, PLACEABLE(64) `.utp`;
other `OBJECT_TYPE_*` values (store/encounter/AOE/VFX) return
`OBJECT_INVALID`. `CopyObject` (600) duplicates the live object, optionally
into a valid item owner's inventory or with a new tag; local variables copy
only when `bCopyLocalState` is set (effects/action queues are not copied).

`GetNearestCreature` (38) / `GetNearestCreatureToLocation` (226) evaluate up
to three `(CREATURE_TYPE_*, value)` pairs over creatures in the origin's
area sorted by distance then object id: racial type (0), player char (1),
class (2), is-alive (4), has/does-not-have spell effect (5/6). REPUTATION(3)
and PERCEPTION(7) are not modeled yet and never match.

## Persistence and deferred items

- `formats/save.md` covers the persisted space fields (door lock/open/transition,
  trigger polygon/type, placeable flags, scripts, module start location).
  Walkmesh `AreaSpace` data is derived from area/tileset resources and is not
  stored; `cmdQueues`, `moves` and `triggersInside` are transient.
- Deferred: binary BMC walkmesh reading; PWK/DWK obstacle volumes in area
  pathfinding; `ActionRandomWalk`; door bash/knock/lockpick and timed door
  open/close animations; trigger Z bounds; static GIC objects; creature
  `OnSpawn` firing at module load; full `.utc` character data; CreateObject
  STORE/ENCOUNTER/AREA_OF_EFFECT/VFX types; CopyObject effect/inventory
  contents; GetNearestCreature REPUTATION/PERCEPTION criteria (needs a
  faction/reputation model).
