# newnw world/time model (M2.1)

newnw-defined runtime semantics for the world object model, game clock,
event loop and action stacks. NWScript bytecode and native IDs stay
NWN-compatible; only the engine-side scheduling rules are documented here.
Implementation: `src/newnw/world.nim`, `src/newnw/natives.nim`, `src/newnw/nwvm.nim`.

## Sim time and game clock

- **Sim time** is monotonically increasing milliseconds since module start
  (`World.simMs`). Everything is deterministic from it.
- Game clock is derived from sim time at `Mod_MinPerHour` (default 2 real
  minutes per game hour; 0 = real time). Absolute anchors keep the mapping
  exact for rates that do not divide evenly.
- Calendar defaults: 24-hour days, 28-day months, 12-month years, start
  0/1/1 00:00. `Mod_StartYear/Month/Day/Hour`, `Mod_DawnHour` (5) and
  `Mod_DuskHour` (18) come from `module.ifo`.
- `SetCalendar`/`SetTime` only move forward; overflow wraps into the next
  field, and a time earlier than now lands on the next day.

## Rounds and heartbeats

- One combat round = 6,000 sim ms (`RoundMs`). `World.round = simMs div 6000`.
- An object's heartbeat script runs once per round, starting one round after
  registration (`nextHeartbeatMs = simMs + 6000`); heartbeat objects are
  visited in object-id order.

## Event loop (`advance`)

Advancing sim time stops at every scheduled event time (delayed commands,
space commands, movement ticks, rest completions, combat turns, effect
expiries/ticks, temporary item-property expiries and the next heartbeat),
in ascending time order. At one sim timestamp a **pass** runs in this
newnw-defined order:

1. `DelayCommand` events due at or before `simMs`, in schedule order.
2. Every object's action queue, in object-id order. Actions queued during a
   pass run in the *next* pass at the same timestamp.
3. Queued space commands (`Action*` movement/door/jump commands) for idle
   objects, in object-id order.
4. Movement ticks due (100 ms steps), in object-id order; trigger enter/exit
   and area transition hooks run from here.
5. Followers (`ActionForceFollowObject`) and due rest completions
   (`ActionRest`), in object-id order (M2.8).
6. Combat turns due (initiative descending, then object id).
7. Effect expiries and regeneration ticks due (expiries, then ticks, in
   application order), then temporary item-property expiries (handle order).
8. Heartbeats due, in object-id order (same pass as delayed work at that
   timestamp).

A pass drops all work once a per-timestamp burst budget (`maxBurst`,
default 10,000 script runs) is exhausted and records an error; the advance
stops at that timestamp.

## Actions and STORE_STATE

- An action site is `STORE_STATE` (aux `0x10`, body at offset + 0x10)
  followed by a `JMP` over the inline body, matching the official compiler.
- Action values are **not** stack values: `STORE_STATE` saves the action
  frame (entry offset plus a snapshot of the script stack and base pointer)
  in the VM, and the next native call declaring an `nkAction` parameter
  consumes it. The data stack is untouched.
- When a delayed or assigned action runs, OBJECT_SELF is the action's owner
  (the delaying object, or the `AssignCommand` subject); event arguments do
  not carry over, the event kind does.
- `AssignCommand(subject, action)` and `ActionDoCommand(action)` push to the
  front of a commandable creature/placeable/door/trigger/waypoint stack;
  modules, areas and items have no stack. `SetCommandable(0, obj)` drops
  assignments while off.

## Module load

`loadModule` reads `module.ifo`: module name/tag, `Mod_OnHeartbeat`, clock
settings, the `Mod_Area_list` (each area's `.are` supplies tag and name),
and module `VarTable` int/string locals. A module name that is only a TLK
strref keeps the existing name until a talk table is loaded.

## M2.6 script bridge

### Locals

Object locals live in `EngineCtx.locals[objectId]` keyed by variable name;
valid object handles are required for get/set/delete (invalid handles are
no-ops / neutral defaults). Types: int, float, string, object, location.
JSON locals read/write opaque JSON text through the string slot; a missing
JSON local reads as `"null"`.

| ID | Native |
|---:|---|
| 51-54 / 55-58 | `GetLocalInt/Float/String/Object` / `SetLocalInt/Float/String/Object` |
| 152/153 | `SetLocalLocation` / `GetLocalLocation` |
| 265-269 | `DeleteLocalInt/Float/String/Object/Location` |
| 997/998/999 | `GetLocalJson` / `SetLocalJson` / `DeleteLocalJson` |

### Locations and positions

A location is a handle into `EngineCtx.locations` (`areaId`, `x`, `y`, `z`,
`facing`); handle 0 is the empty location. Objects carry `posX/posY/posZ/
facing` (M2.7 spatial model in `formats/space.md`). Natives: `GetLocation`
(213), `Location` (215, vector + area + facing), `GetPosition` (27),
`GetFacing` (28), `GetPositionFromLocation` (223), `GetAreaFromLocation`
(224), `GetFacingFromLocation` (225), `GetDistanceBetween` (151),
`GetDistanceBetweenLocations` (298), `GetDistanceToObject` (41).

### Events

- `EventUserDefined(n)` (132) returns the opaque event cookie `n`;
  `SignalEvent(obj, ev)` (131) dispatches `obj`'s `onUserDefined` script with
  `GetUserDefinedEventNumber()` (247) = `n` and event kind `evUserDefined`.
- `GetCurrentlyRunningEvent(obj)` (938) returns the internal `EventKind`
  ordinal when `obj` is the running event's `OBJECT_SELF`, else 0.
- `GetEventScript(obj, slot)` (885) / `SetEventScript(obj, slot, script)`
  (886) read/write a per-object opaque slot table (`WorldObject.eventScripts`,
  script resrefs normalized to lowercase; empty string removes the slot).
  On the module, slot 0 mirrors the heartbeat and slot 1 mirrors the
  OnUserDefined script.
- Existing event plumbing: module load/heartbeat, combat hooks
  (`onAttacked`/`onDamaged`/`onDeath`), area residency helpers.

### Engine queries and object destruction

- `GetGameDifficulty()` (513) returns `EngineCtx.gameDifficulty`, default 2
  (`GAME_DIFFICULTY_NORMAL`). `NWNXGetIsAvailable()` (1151) returns 0
  (no NWNX plugin surface).
- `FeetToMeters(f)` (218) multiplies by 0.3048.
- `DestroyObject(o, fDelay)` (241) is deferred: delay <= 0 removes the object
  at the end of the current event-loop pass (still valid for the rest of the
  script); larger delays schedule on the sim clock (`World.pendingDestroy`).
  Modules and areas are never destroyed. `ExecuteScript` on a missing script
  is a silent no-op (engine behavior; optional hook scripts may be absent).

### Campaign variables and save/load

Campaign variables are SQLite-backed (`campaign.nim`, lazy in-memory store
on `World.campaign` or a file via `newWorld(..., campaignPath = path)`) and
native IDs 589-601/1002-1003 map to the schema. Campaign objects
(`StoreCampaignObject` 602 / `RetrieveCampaignObject` 603) are stored as
JSON records (kind, template resref, tag, name, optional locals) under
vtype 5 in the same variable namespace; retrieval rebuilds the object from
its template at the given location, puts items into a valid owner's
inventory, and applies locals only when `bLoadObjectState` is true. Effects
and action queues are not stored with campaign objects. The full save
document, BIC import mapping, and persistence boundaries are specified in
`formats/save.md` (`save.nim`: `saveWorld` / `loadWorld` / `importBic`;
`tests/save_tests.nim`, `tests/bridge_tests.nim`).

## M2.7 space

`space.nim` parses WOK/PWK/DWK ASCII walkmeshes and tileset `.set` files,
composes area walkmeshes from the ARE tile grid, pathfinds over walkmesh
faces, and loads area GIT objects (triggers, doors, placeables, waypoints,
creatures). Module load (`loadModule`) records `Mod_Entry_*` as
`EngineCtx.startLocation`, loads each area's `.git` objects, resolves
transitions, and registers area heartbeat scripts. Movement, trigger
enter/exit, door/placeable actions, transitions and area queries are
specified in `formats/space.md`; the event-loop space phases are listed
above.

## M2.8 interaction

`interact.nim` parses DLG and JRL GFF documents; `world.nim` integrates
the dialogue runtime (`World.convs`, `chooseReply`, pause/resume, journal
hooks), per-creature journal state (`World.questLogs`), rest scheduling
(`World.restDue`), PC death/respawn module events (`Mod_OnPlrDying`,
`Mod_OnPlrDeath`, `Mod_OnPlrRest`, `Mod_OnPlrRespawn`), associates
(`WorldObject.masterId`/`associateType`), followers
(`World.followers`) and plot flags. `loadModule` additionally reads module
player-event scripts and `module.jrl` (into `World.journal`) and stores the
resource resolver on `World.resources` for later dialog/template loads.
New event kinds: `evConversation`, `evPlayerDying`, `evPlayerDeath`,
`evPlayerRespawn`, `evPlayerRest`. Non-combat deaths (effect damage/death,
negative regeneration ticks) notify the same `handleCreatureDeath` handler
through `EngineCtx.onCreatureDied`. Full semantics and the native table are
in `formats/interact.md`.
