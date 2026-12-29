# newnw control protocol v1 (M3.1)

newnw's own client↔server protocol: server-authoritative UDP, same
architecture class as Aurora (clients send intents, the server owns state).
This is NOT the legacy NWN:EE wire protocol; the legacy bridge is M3.5,
spike-gated (see `ROADMAP.md`). Implementation: `src/newnw/protocol.nim`
(framing), `src/newnw/server.nim` (sessions/loop), `src/newnw/accounts.nim`
(auth). Tests: `tests/server_tests.nim`.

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
  instead of truncating. Payload fragmentation is deferred (see M3.2).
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
| 10 | `enter` | S→C | `{"slot", "module", "state": "in_world"}` |
| 11 | `bye` | C→S | `{}` |
| 12 | `byeAck` | S→C | `{}` |
| 13 | `error` | S→C | `{"code": "<code>", "message": "..."}` |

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
  are opaque strings; payload format is the M2.6 save JSON). `selectChar`
  requires an existing slot and moves the session to `in_world`. The server
  does not yet attach the character to a `World` object (`enter` has no
  object id); that binding and area replication are M3.2.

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

`bad_request` (malformed hello or auth payload), `server_full`,
`unknown_session`, `unexpected_type`, `bad_state`, `no_such_char`,
`reply_too_large`.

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
- The server loop is single-threaded: `pollOnce` waits up to a timeout for
  one datagram, runs `tick`, handles the packet and sends replies.
  `pollOnce` is also the test hook for loopback transport tests.

## CLI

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
```

`account create` creates the state DB (and parent directory) when missing;
other commands refuse a missing DB. `cdkey import` needs `--account` to link
imported valid identities to that account; without it identities are stored
unlinked. `server` refuses a missing state DB.
