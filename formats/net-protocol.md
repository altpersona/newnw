# newnw control protocol v1 (M3.1/M3.2)

newnw's own client↔server protocol: server-authoritative UDP, same
architecture class as Aurora (clients send intents, the server owns state).
This is NOT the legacy NWN:EE wire protocol; the legacy bridge is M3.5,
spike-gated (see `ROADMAP.md`). Implementation: `src/newnw/protocol.nim`
(framing), `src/newnw/server.nim` (sessions/loop), `src/newnw/accounts.nim`
(auth), `src/newnw/worldserver.nim` (world attach, area replication,
movement/chat/DM/char-create, UDP world loop). Tests:
`tests/server_tests.nim`, `tests/worldserver_tests.nim`.

## Transport and framing

- UDP, default port **27000** (`newnw server --bind 127.0.0.1 --port 27000`,
  default state DB `data/db/server-state.sqlite`).
- One datagram = one packet = **18-byte header + payload**. All multi-byte
  header fields are little-endian.

| offset | size | field |
|---:|---:|---|
| 0 | 4 | magic `NNWP` |
| 4 | 1 | protocol version (`1`) |
| 5 | 1 | kind (table below) |
| 6 | 2 | flags (bit 0 = reply) |
| 8 | 4 | session id (0 before the server assigns one) |
| 12 | 4 | seq (client request sequence; the server echoes it) |
| 16 | 2 | payload length |
| 18 | n | payload: UTF-8 JSON object |

- Max datagram 1200 bytes, max payload **1182** bytes. `encodePacket` refuses
  a larger payload; the server answers with `pkError` `reply_too_large`
  instead of truncating. Area snapshots and state deltas are split across
  multiple `pkArea`/`pkState` packets at the application layer; generic
  payload fragmentation for arbitrary packets is still deferred.
- Payloads are JSON objects (`null` is encoded as `{}`). Unknown/missing
  JSON fields are treated as absent; a payload that is not valid JSON object
  or whose length does not match makes the datagram malformed.
- Malformed datagrams (bad magic/version/kind, wrong length, invalid JSON)
  are dropped silently.

## Message kinds

| kind | name | direction | payload |
|---:|---|---|---|
| 1 | `hello` | C→S | `{"account": "<name>"}` |
| 2 | `challenge` | S→C | `{"account": "<canonical-name>", "salt": "<b64>", "iterations": N, "serverNonce": "<b64>"}` |
| 3 | `auth` | C→S | `{"account": "<name>", "clientNonce": "<b64>", "proof": "<b64>", "keys": ["<public-part>", ...]}` |
| 4 | `authResult` | S→C | ok: `{"ok": true, "account", "displayName", "role", "state", "resumed", "slot"?}`; fail: `{"ok": false, "reason", "detail"?}` |
| 5 | `ping` | C→S | `{"t": <any>}` |
| 6 | `pong` | S→C | `{"t": <echoed>, "serverMs": <epoch ms>}` |
| 7 | `listChars` | C→S | `{}` |
| 8 | `chars` | S→C | `{"slots": [{"slot", "size", "updatedAt"}, ...]}` |
| 9 | `selectChar` | C→S | `{"slot": "<vault slot>"}` |
| 10 | `enter` | S→C | `{"slot", "module", "state": "in_world", "pc": {"id", "name", "tag", "area", "x", "y", "z", "facing", "hp", "maxHp"}}` |
| 11 | `bye` | C→S | `{}` |
| 12 | `byeAck` | S→C | `{}` |
| 13 | `error` | S→C | `{"code": "<code>", "message": "..."}` |
| 14 | `move` | C→S | `{"x": <float>, "y": <float>, "run"?: bool}` (in-world) |
| 15 | `state` | S→C | world/PC state: move ack, area deltas, resume payload |
| 16 | `chat` | C→S | `{"text": "<1..256 chars>"}` (in-world) |
| 17 | `chatMsg` | S→C | `{"channel": "say"\|"dm", "from", "name", "text", "area"?}` |
| 18 | `dm` | C→S | `{"cmd": "...", ...args}` (dm/admin role) |
| 19 | `dmResult` | S→C | ok: `{"ok": true, "cmd", "data"?}`; fail: `{"ok": false, "code", "message"}` |
| 20 | `area` | S→C | area snapshot chunk `{"area", "part", "total", "simMs", "round", "time", "objects": [...]}` |
| 21 | `createChar` | C→S | `{"slot", "name"?, "race"?, "class"?, "gender"?, "abilities"?}` |
| 22 | `charCreated` | S→C | `{"ok": true, "slot", "name", "class", "race", "level", "hp"}` |

- Client `seq` starts at 1 per session and increments per request. The
  server echoes the request's `seq` and flags bit 0 on every reply.
- `hello` always starts a new session: the server assigns a random non-zero
  `sessionId`, sends `challenge` with that id, and ignores any incoming
  `sessionId`.
- `challenge` and `auth` carry the login values from `formats/accounts.md`:
  the client computes `proof = HMAC-SHA256(PBKDF2(password, salt,
  iterations), proofInput(challenge, clientNonce, accountName))`. For an
  unknown or verifier-less account the server issues a dummy challenge of
  the same shape (random salt/nonce, calibrated iteration count) and still
  hashes a dummy password on `auth`, so the challenge does not reveal
  whether the account exists. The proof is bound to the session id, server
  nonce, client nonce and account name.
- `authResult.ok = true` carries the canonical account name, display name,
  role and resulting session state (`authenticated` or `in_world` when a
  reconnect resumed a session; `slot` is present then). Failure reasons are
  `no_such_account`, `bad_credentials`, `account_banned`, `key_banned`,
  `verifier_unavailable`, `not_allowed`, `challenge_expired`,
  `bad_request`. Every failed auth removes the session; a retry needs a new
  `hello`/`challenge`.
- `chars` comes from the account's vault rows in the server-state DB (slots
  are opaque strings; payload format is the `newnw-character` document in
  `formats/accounts.md`). `selectChar` requires an existing slot, spawns or
  reattaches the PC in the `World` and moves the session to `in_world`.
  `enter` carries the spawned PC summary (`id` is the world object handle).
  The first `auth` that presents a CD-key public part is remembered for
  that session's PC (`GetPCPublicCDKey`).
- `authResult` with `resumed: true` is followed by a `state` packet
  (`{"pc", "resumed": true, "simMs", "round", "time"}`) and `area` snapshot
  chunks for the reattached PC.

## World attach, replication and intents (M3.2)

- **PC spawn**: `selectChar` loads the slot's `newnw-character` vault
  document (`saveCharacter`/`importCharacter` in `save.nim`) into the
  world; the saved area is kept when its resref still exists, otherwise the
  module entry location/fallback area is used, with pos snapped onto the
  walkmesh. A PC kept alive across a non-deliberate disconnect is
  reattached with the same object id; otherwise the saved document is
  re-imported (fresh handles, item/effect/location references remapped).
- **Area snapshot** (`area`): sent in chunks right after `enter` and when
  the PC's area changes. Each payload carries `area: {"id", "resref",
  "tag", "name"}`, `part`/`total` (`0..total-1`), `simMs`, `round`,
  `time` and an `objects` array; concatenating `objects` in `part` order
  gives the area's residents. Object fields: `id`, `kind`, `tag`, `name`,
  `resref`, `x`, `y`, `z`, `facing`; creatures add `pc`, `appearance`,
  `hp`/`maxHp`; doors add `open`, `locked`, `useable`; placeables add
  `appearance`, `locked`, `useable`; triggers add `poly` ([x,y] offsets)
  and `type`. Walkmesh geometry is not sent (the client reads area
  content).
- **Dynamic deltas** (`state`): as the world advances (or after a move
  request), changed/added/removed objects in areas with bound sessions are
  queued as `state` packets: `{"simMs", "round", "time", "updates": [...]}`
  where an update is `{"id", "x", "y", "z", "facing", "open", "locked",
  "hp"?, "maxHp"?, "dead"?}` or `{"id", "removed": true}`. Deltas are
  chunked to fit the payload cap and broadcast to every bound session in
  that area.
- **Movement** (`move`): `{"x", "y"}` (optional `run`, default false)
  path-moves the bound PC in its current area via the M2.7 walkmesh A*
  (goal snapped to the nearest walkable point), replying `state
  {"simMs", "round", "time", "accepted": <pcId>, "x", "y", "z"}`. Position
  changes arrive in subsequent `state` deltas. A goal the PC already stands
  on is an accepted no-op (it cancels a move in progress). `error` `no_path`
  only when the goal is unreachable; `bad_request` when `x`/`y` are missing or
  not numeric; `bad_state` when the session is not attached to a PC.
- **Chat** (`chat`): trimmed 1..256 characters; invalid lengths get
  `bad_request`. The line is appended to the world log as
  `"<PC name>: <text>"` and delivered as `chatMsg` `{"channel": "say",
  "from": <pcId>, "name", "text", "area"}` to the sender and every bound
  session in the same area. New world script log lines (`SpeakString`,
  `PrintString`, `SendMessageToPC`) are forwarded to all in-world
  sessions as `chatMsg` `{"channel": "say", "from": 0, "name": "",
  "text": <line>}`.
- **DM commands** (`dm`): require session `role` `dm` or `admin` (otherwise
  `error` `forbidden`). Commands: `where` (PC position/area in `data`),
  `goto {"x","y","z"?}` (jump within the current area, walkmesh-snapped,
  cancels current movement), `spawn {"resref", "x"?, "y"?, "z"?}` (`.utc`
  template at the position, default 1.5 m east of the PC; `spawn_failed`),
  `announce {"text"}` (`chatMsg` channel `"dm"` to all bound sessions),
  `heal` (restore HP). Unknown commands return `dmResult` `ok: false`,
  `code: "unknown_cmd"`; missing args `bad_request`.
- **Character creation** (`createChar`): allowed in `authenticated` or
  `in_world`. `slot` is 1..32 characters without `/`, `\`, `..` or NUL;
  existing slots return `slot_exists`. `race` defaults to 6 (human),
  `class` to 0 (fighter), `gender` 0, `abilities` defaults to
  `DefaultAbilities` (six ints), `name` defaults to the slot. Uses
  `Rules.newCharacter` + `addClassLevel` (level 1), serializes a
  `newnw-character` document and writes it to the account's vault without
  placing it in the world. Errors: `bad_request` (bad slot/race/class),
  `no_rules` (no content rules loaded), `no_area`, `save_failed`.
- **Disconnect and reconnect**: `bye` immediately saves the PC to its vault
  slot and removes it from the world (`byeAck`). Idle timeout (`tick`)
  saves the PC but keeps the object alive for the resume window
  (`resumeWindowMs`); a reconnect inside the window reattaches the same
  object (same `id`, state intact), otherwise the kept PC is destroyed when
  the window expires. `auth` resume inside the window carries the binding
  to the new session id and endpoint; the next `selectChar` or the resume
  state push rebinds it. Sessions are single-world-bound: world packets
  before `selectChar`/attach get `bad_state`.

## Session state machine

```
        hello            auth ok              selectChar
 (new) --------> challenged ------> authenticated ----------> in_world
                     |                    |                      |
                     +-- auth fail -------+--- bye --------------+
                     |  / TTL expiry      |  / idle timeout      |
                     v                    v                      v
                   removed              removed                removed
```

- Sessions live in the server table keyed by `sessionId`; one active
  session per account. A successful `auth` replaces any existing session for
  the same account. If the old session was `in_world` and was last seen
  within the resume window (default **60 s**), the new session resumes its
  state (`in_world`, selected slot, `resumed: true`, `slot`, `resumedFrom`
  set to the old session id). Otherwise the new session starts
  `authenticated`.
- A session is bound to the client endpoint (`ip:port`) that sent `hello`.
  Packets for that session from another endpoint are ignored. `bye` from the
  bound endpoint removes the session and is acknowledged.
- Per-session duplicate suppression: a packet with `seq` less than or equal
  to the last accepted `seq` is ignored (no reply). Clients retry by
  incrementing `seq`.
- Timeouts (tunable in `ServerConfig`): challenge TTL default **30 s**
  (auth after expiry returns `challenge_expired` and removes the session),
  idle timeout default **120 s** (`tick` removes sessions idle that long),
  resume window default **60 s**, max sessions default **64** (new `hello`
  beyond that gets `error` `server_full`).
- `ping` is accepted in every session state and refreshes liveness;
  `listChars`/`selectChar` require `authenticated` or `in_world`
  (`error` `bad_state` otherwise); server-only kinds sent by clients get
  `error` `unexpected_type`; packets for an unknown session id get `error`
  `unknown_session`.

## Error codes

`bad_request` (malformed hello/auth/world payload), `server_full`,
`unknown_session`, `unexpected_type`, `bad_state`, `no_such_char`,
`bad_save`, `no_path`, `forbidden`, `slot_exists`, `no_rules`, `no_area`,
`save_failed`, `reply_too_large`. DM results also use `unknown_cmd` and
`spawn_failed` with `dmResult.ok = false`.

## Versioning and security notes

- Bump the protocol version in the header for any wire-incompatible change;
  unknown versions are dropped. JSON payloads may gain optional fields
  within a version; clients ignore unknown fields.
- v0 trust model: `sessionId` plus source-endpoint binding is a bearer
  token on a trusted LAN. There is no transport encryption, no packet
  authentication and no rate limiting yet; logins are password proofs over
  plaintext UDP (the password itself never crosses the wire). Put the server
  behind WireGuard/LAN until the M5 security pass or M3.5 transport work
  adds crypto; do not expose it to the public internet.
- The server loop is single-threaded: `pollOnce` (core-only) or
  `pollWorldOnce` (world-backed `GameServer`) waits up to a timeout for one
  datagram, runs `tick`, handles the packet, sends replies/broadcasts and
  advances the world by elapsed wall time scaled by `simSpeed`. Both are
  also the test hooks for loopback transport tests.

## CLI and headless Docker deploy

```
newnw account create <name> [--role player|dm|admin] [--db <path>]  # password on stdin
newnw account list [--db <path>]
newnw account passwd <name> [--db <path>]                           # password on stdin
newnw account set-role <name> <role> [--db <path>]
newnw account ban <name> [--reason <text>] [--db <path>]
newnw account unban <name> [--db <path>]
newnw account delete <name> [--db <path>]
newnw cdkey import <cdkey.ini> [--account <name>] [--db <path>]
newnw cdkey list [--db <path>]
newnw cdkey ban <public-key> [--reason <text>] [--db <path>]
newnw cdkey unban <public-key> [--db <path>]
newnw server [--db <path>] [--bind 127.0.0.1] [--port 27000] [--module <name>]
             [--root data/base] [--hak <path>]... [--module-file <path>]
             [--user-dir <dir>] [--speed <float>]
```

`account create` creates the state DB (and parent directory) when missing;
other commands refuse a missing DB. `cdkey import` needs `--account` to link
imported valid identities to that account; without it identities are stored
unlinked. `server` refuses a missing state DB. With `--root` present (default
`data/base`) it builds the resman stack (base + `--hak` + `--module-file` +
user override/development dirs) and creates a `World` with rules from the
stack; `--module <name>` and/or `--module-file` load `module.ifo` and areas.
`--speed` scales sim time per real second (default 1.0). Without a content
root/module the server still runs auth/session-only.

Headless container: `Dockerfile` + `docker-compose.yml` at the repo root
(build context is the repo; the vendored `../nwn/vendor` is passed as the
`nwn-vendor` named build context). Compose mounts `${NWN_DATA_DIR:-./data}`
at `/data` and runs `newnw server` as an unprivileged user with env
`NWN_PORT`, `NWN_STATE_DB` (default `/data/db/server-state.sqlite`),
`NWN_ROOT` (default `/data/base`), `NWN_MODULE`, `NWN_MODULE_FILE`,
`NWN_HAKS` (space-separated paths) and `NWN_SPEED`. Passing arguments to the
container runs the CLI instead (`docker compose run --rm server account
create ...`). Build verified: `docker build --build-context
nwn-vendor=../nwn/vendor -t newnw-server:test .`; run smoke-tested inside the
image (auth-only server listen line + account CLI).

## Metrics, structured logs and soak harness (M3.3)

`GameServer.metrics` counts server activity; `metrics.snapshot` serializes a
JSONL record. `newnw server` writes one snapshot at startup, every
`--metrics-interval` seconds (default 60, `0` disables), and on clean
shutdown (`SIGINT`/`SIGTERM`). `--metrics-file <path>` appends the JSONL
records to a file; the same line goes to the server log sink.

Fields: `type=metrics`, `ts`, `uptimeMs`, `rssKb` (current resident set on
Linux, 0 elsewhere), gauges `sessions`, `inWorld`, `worldObjects`, `areas`,
counters `packetsIn`, `packetsOut`, `malformed`, `sessionsOpened`, `authOk`,
`authFail`, `enters`, `resumes`, `byes`, `disconnects`, `createChars`,
`worldMsgs`, `moveReqs`, `chatMsgs`, `dmCmds`, `errors` (error replies and
DM errors), `sendErrors`, `worldTicks`, `worldSimMs`, `pcSaves`,
`pcSaveFails`. Counters are cumulative since server start; gauges are
sampled at snapshot time.

Structured server events are JSONL records
`{"ts":<ms>,"event":<name>,...fields}`. Events: `auth_ok`, `auth_fail`,
`char_create`, `enter` (with `resumed`), `enter_failed`, `leave` (with
`deliberate`), `bye`, `pc_save` (failure detail), `move_rejected` (a
`no_path` reply, with the requested `x`/`y` and the PC position
`px`/`py`/`pz`), `malformed`, `send_error`,
`recv_error`, plus `log` for loop messages. `--log-file <path>` appends
event records; `--log-json` makes the stderr log JSONL instead of text.
The listen banner (`newnw server listening on udp://...`) stays on stdout.

`newnw soak` is the headless client driver: it runs a co-op phase with all
clients in world together (cross-client chat delivery check + simultaneous
moves), then per-client cycles of connect (`hello`/`auth`/`listChars`/
`charCreate` when missing/`selectChar`) -> move/chat actions -> `bye`. Every
`--reconnect-every N` cycles a client drops without `bye` and the next
connect must resume the same PC inside the resume window; each cycle checks
the area snapshot arrived. It emits a JSON report
(`type=soak_report`, `ok`, `elapsedMs`, `stats`, `failures`) to stdout and
exits 0/1; `--progress` writes one `soak_progress` JSONL line per finished
cycle to stderr. `--cycles N` sets cycles per client; otherwise
`--duration-s S` sets the total wall-clock budget (split evenly across
clients, which step sequentially after the co-op phase). `--client
account:password[:slot]` is repeatable (two or more for co-op). Passwords on
the command line are test-only; use throwaway soak accounts.

`tools/soak/run_soak.sh` wraps a local run: creates two soak accounts in a
fresh state DB under the report dir, starts `newnw server` with
`--metrics-file`/`--log-file`/`--log-json`, waits for the listen banner, runs
`newnw soak`, sends SIGTERM, and prints the report/metrics paths. Example for
the 72 h soak (in `tmux`/`screen` or a systemd unit):

```
tools/soak/run_soak.sh --duration-s 259200 --reconnect-every 50 \
  --report-dir reports/soak-72h
```

Baseline (30 s local loopback, PRC8_Tester module, 2 clients) is recorded in
`reports/soak-baseline.md`.
