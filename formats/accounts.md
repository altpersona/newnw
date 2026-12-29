# newnw server-state DB, accounts and legacy CD-key identity (M3.1)

newnw-defined server state: accounts, password verifiers, player vaults,
legacy `cdkey.ini` identities and bans live in one SQLite database (the
server-state DB; the content DB is separate and derived). Implementation:
`src/newnw/accounts.nim`, `src/newnw/cdkey.nim`; tests
`tests/accounts_tests.nim`, `tests/cdkey_tests.nim`.

## CD-key scheme (`cdkey.ini`)

Ported from nwserver's `CDUtil` (`ValidateKey`, `CalculateCRC`,
`ScrambleKey`), so a key the user already owns is accepted by legacy servers
and the public part matches what legacy scripts see.

- Normalization: strip surrounding whitespace, upper-case.
- Shape: 41 characters with the 8 dashes skipped wherever they sit; the
  remaining 35 characters form the body and use the 26-letter alphabet
  `UANPXTFWCQ9DVLE3GYJHK74R6M`. Dash placement is not checked; only the body
  matters.
- Body layout (0-based indices): **public part** = indices 1,3,5,7,9,11,13,15
  (8 chars — the only part servers/scripts see); **check** = indices
  21,23,25,27,29,31,33 (7 chars); **middle** = the other 20 indices.
- Check code: CRC-32 (reflected polynomial `0xEDB88320`, no initial value, no
  final xor) over `publicPart & middle`, rendered as 7 base-26 characters
  using the key alphabet (big-endian). The key is valid when the stored check
  equals the computed check.
- `keyFingerprint(key)` = `sha1:` + SHA-1 hex of the normalized key. It is a
  change-detection tag, not a secret.
- Reference vectors (synthetic; produced by the reference nwserver `CDUtil`
  and accepted by its `ValidateKey`, no real keys in the repo):

| key | public part | check |
|---|---|---|
| `UUAAN-NPPXX-TTFFW-WCQ9D-V9LAE-93KG7-YLJPH` | `UANPXTFW` | `9A9K7LP` |
| `G7Y4J-RH6KM-7949R-96MUA-NDPDX-HTGFY-WACDQ` | `74R6M999` | `DDHGYAD` |
| `UMUMU-MUMUM-UMUMU-MUUUU-UDUVU-PUAUX-UYUNU` | `MMMMMMMM` | `DVPAXYN` |
| `93979-39743-47434-76666-3X3V3-73A7X-747J7` | `37373737` | `XV7AX4J` |

### Parsing `cdkey.ini`

- Lines are stripped; empty lines and lines starting with `;` are ignored.
- `[Section]` sets the product (e.g. `NWN1`, `XP1`).
- `Name=Value` is an active entry; `#Name=Value` is a disabled duplicate
  kept for reference. Duplicate detection is case-insensitive on
  `section/name`: the first active entry wins and later active duplicates
  are kept with `enabled = false` plus a warning.
- A line without `=` or without a name is skipped with a warning.
- Each entry records product, slot, normalized key, validity, public part
  (empty when invalid) and enabled flag. Disabled lines still validate and
  expose their public part.

### Identity import rules

- Only valid, enabled entries are imported into `identities`; invalid or
  disabled entries count as `skipped`.
- The `public_key` (8-char public part, upper-case) is the identity key. A
  re-import of a known public key refreshes product/slot/fingerprint; it is
  relinked to a new account only when an account id is supplied, otherwise
  the existing link (including `0 = unlinked`) is kept. `ImportSummary`
  counts `imported` (new), `relinked` (existing key moved to the given
  account) and `skipped`.
- Both the private key and public part may be presented at login; servers
  match/ban by public part only. Private keys are never logged.

## Server-state DB (schema version 1)

Opened by `openAccountStore(path)`; an empty path opens an in-memory DB.
`schema_version` is stored in `server_meta`; opening a DB with another
version fails with `CatchableError` (no migrations — server state is
operational data; version mismatch means upgrade tooling or a new DB).
`PRAGMA journal_mode = WAL`; each schema statement is executed separately
(db_sqlite prepares only the first statement of a multi-statement string).

| table | columns |
|---|---|
| `server_meta` | `key` PK, `value` |
| `accounts` | `id` PK, `name` UNIQUE (canonical lower-case), `display_name`, `role` (`player`/`dm`/`admin`), `verifier`, `banned`, `ban_reason`, `created_at`, `last_login_at` |
| `identities` | `public_key` PK, `product`, `slot`, `fingerprint`, `account_id` (0 = unlinked), `enabled`, `imported_at` |
| `key_bans` | `public_key` PK, `reason`, `banned_at` |
| `vault` | `account_id`, `slot`, `payload`, `updated_at`, PK (`account_id`, `slot`) |

Timestamps are UTC `YYYY-MM-DDTHH:MM:SSZ`. Account names are 3..32
characters of letters, digits, `_ - .`; passwords are 8..1024 characters.
Vault slots are per-account opaque strings (one character file per slot in
the client's local vault). The payload is a versioned `newnw-character`
JSON document (`saveCharacter`/`importCharacter` in `src/newnw/save.nim`,
format `"newnw-character"`, version 1): one PC object plus its character
sheet, combat state, applied effects, inventory/items/item-properties, gold,
locals, referenced locations, quest log and `areaResref`. Re-importing
remaps every object/item/property/effect/location handle to fresh ids in
the target world; the PC returns to its saved area when that resref still
exists, otherwise to the module entry location. `createChar` writes these
documents; `bye` and idle disconnect save the live PC back into its slot.
Deleting an account deletes its vault rows and unlinks its identities (the
identities themselves stay, `account_id = 0`). Key bans are stored by
upper-cased public part and are checked against every public key presented
in a login; they are enforced before credentials are verified.

## Password verifiers

- `pbkdf2-sha256$<iterations>$<salt-b64>$<verifier-b64>`, 16-byte random
  salt, 32-byte output (PBKDF2-HMAC-SHA256, one block). KDF name is stored so
  the scheme can change; unknown KDFs reject the login (`arNotAllowed`).
- Iteration count is calibrated at account creation/password change to cost
  about 250 ms on the server machine (clamped to 10,000..10,000,000) and
  stored per account. Existing accounts keep their stored count.
- Verifier comparison is constant-time. Unknown account names get a dummy
  challenge with a calibration iteration count and a dummy password hash is
  computed, so timing does not reveal whether the name exists.

## Login proof

`Challenge` = `{sessionId: uint64, salt, iterations, serverNonce: 32 random
bytes}`. The server sends it for the requested account (or a dummy one).
The client computes:

1. `verifier = PBKDF2-HMAC-SHA256(password, salt, iterations)`
2. `input = be64(sessionId) || serverNonce || clientNonce || be64(len(name)) || name`
   where `sessionId` and the name length are 8-byte big-endian and the
   account name is the canonical lower-case login name used on the wire.
3. `proof = HMAC-SHA256(verifier, input)`

The client sends `{accountName, clientNonce (32 random bytes), proof,
publicKeys, remoteAddress}`. The proof is bound to the session id, both
nonces and the account name. The server recomputes it from the stored
verifier and accepts only on a constant-time match. The stored verifier
never crosses the wire.

`AuthRequest` → `AuthDecision{account: Option[Account], reason,
detail}` with reject reasons: `arNone` (accepted), `arNoSuchAccount`,
`arBadCredentials`, `arAccountBanned`, `arKeyBanned`, `arVerifierUnavailable`,
`arNotAllowed`. Bans (account and presented key) are checked before the
proof so banned identities cannot be probed through login errors.

## Pluggable auth providers

`AuthProvider` has one method: `authenticate(store, request, challenge) →
AuthDecision`.

- `LocalAuth` — the server-state DB baseline described above.
- `ExternalAuth` — optional ownership verifier (Beamdog master-server
  key-auth, Steam/GOG tickets) injected as a `verify(request) →
  Option[AuthDecision]` callback. `none` means the verifier is unreachable:
  if `required`, login fails with `arVerifierUnavailable`; otherwise the
  `fallback` provider decides. A decision returned by the verifier is final
  (no fallback) and still passes account/key-ban checks when it names an
  account. External auth is never a core-play dependency; a fresh
  server-local install works with `LocalAuth` alone.

## Protocol use

The UDP login handshake and session lifecycle that carry these messages are
specified in `formats/net-protocol.md` (M3.1/M3.2). When a session's first
`auth` presents `keys`, the first public part is remembered and exposed to
scripts on the attached PC via `GetPCPublicCDKey(oPC, bForDMCheck)` (native
369; the DM-check flag is accepted and ignored — the key is returned to
any caller for the PC, empty for offline/NPC objects).
