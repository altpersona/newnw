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
combat turns, effect expiries/ticks, temporary item-property expiries and
the next heartbeat), in ascending
time order. At one sim timestamp a **pass** runs in this newnw-defined
order:

1. `DelayCommand` events due at or before `simMs`, in schedule order.
2. Every object's action queue, in object-id order. Actions queued during a
   pass run in the *next* pass at the same timestamp.
3. Combat turns due (initiative descending, then object id).
4. Effect expiries and regeneration ticks due (expiries, then ticks, in
   application order), then temporary item-property expiries (handle order).
5. Heartbeats due, in object-id order (same pass as delayed work at that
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
