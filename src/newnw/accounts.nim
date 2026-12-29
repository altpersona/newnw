## Server-state store (M3.1): accounts with password verifiers, player
## vaults, legacy CD-key identities and bans in one SQLite DB, plus the
## pluggable authentication providers. Spec: formats/accounts.md.

import std/[base64, options, strutils, sysrand, times]

import db_connector/db_sqlite
import checksums/sha2
import checksums/sha2

import newnw/cdkey

const
  AccountsSchemaVersion* = 1
  VerifierKdf* = "pbkdf2-sha256"
  SaltLength* = 16
  NonceLength* = 32
  MinPasswordLength* = 8
  MaxAccountNameLength* = 32
  DefaultVerifierMs* = 250   # target cost of one password derivation
  AccountRoles* = ["player", "dm", "admin"]

const Schema = """
  CREATE TABLE IF NOT EXISTS server_meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS accounts (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    display_name TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'player',
    verifier TEXT NOT NULL,
    banned INTEGER NOT NULL DEFAULT 0,
    ban_reason TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    last_login_at TEXT NOT NULL DEFAULT ''
  );
  CREATE UNIQUE INDEX IF NOT EXISTS accounts_name ON accounts(name);
  CREATE TABLE IF NOT EXISTS identities (
    public_key TEXT PRIMARY KEY,
    product TEXT NOT NULL,
    slot TEXT NOT NULL,
    fingerprint TEXT NOT NULL,
    account_id INTEGER NOT NULL DEFAULT 0,
    enabled INTEGER NOT NULL DEFAULT 1,
    imported_at TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS key_bans (
    public_key TEXT PRIMARY KEY,
    reason TEXT NOT NULL DEFAULT '',
    banned_at TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS vault (
    account_id INTEGER NOT NULL,
    slot TEXT NOT NULL,
    payload TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (account_id, slot)
  )"""

type
  AccountStore* = ref object
    db*: DbConn
    path*: string

  Account* = object
    id*: int64
    name*: string            # canonical (lower-case) login name
    displayName*: string
    role*: string            # player | dm | admin
    banned*: bool
    banReason*: string
    createdAt*, lastLoginAt*: string

  VerifierRecord* = object
    kdf*: string
    iterations*: int
    salt*, verifier*: seq[byte]

  Identity* = object
    publicKey*, product*, slot*, fingerprint*, importedAt*: string
    accountId*: int64        # 0 = not linked to an account
    enabled*: bool

  KeyBan* = object
    publicKey*, reason*, bannedAt*: string

  VaultEntry* = object
    slot*, updatedAt*: string
    size*: int

  ImportSummary* = object
    imported*, skipped*, relinked*: int

  AuthRejectReason* = enum
    arNone, arNoSuchAccount, arBadCredentials, arAccountBanned, arKeyBanned,
    arVerifierUnavailable, arNotAllowed

  AuthDecision* = object
    account*: Option[Account]
    reason*: AuthRejectReason
    detail*: string

  Challenge* = object
    sessionId*: uint64
    salt*: seq[byte]
    iterations*: int
    serverNonce*: seq[byte]

  AuthRequest* = object
    accountName*: string
    clientNonce*: seq[byte]
    proof*: seq[byte]        # HMAC(verifier, transcript); empty for external auth
    publicKeys*: seq[string] # presented legacy public CD keys
    remoteAddress*: string

  AuthProvider* = ref object of RootObj

  LocalAuth* = ref object of AuthProvider

  ExternalAuth* = ref object of AuthProvider
    ## Optional ownership verifier (master-server key auth, store tickets).
    ## `none` means unreachable: `required` fails the login, otherwise the
    ## `fallback` provider decides.
    verify*: proc (req: AuthRequest): Option[AuthDecision]
    required*: bool
    fallback*: AuthProvider

proc nowStamp*(): string =
  times.format(now().utc, "yyyy-MM-dd'T'HH:mm:ss'Z'")

# ---- password verifiers ----

proc toString(a: array[32, char]): string =
  result = newString(a.len)
  for i, c in a: result[i] = c

proc hmacSha256(key: string, data: openArray[char]): array[32, char] =
  var k = key
  if k.len > 64:
    var h = initSha_256()
    h.update(k)
    k = toString(h.digest())
  if k.len < 64: k.add repeat('\0', 64 - k.len)
  var ipad = newString(64)
  var opad = newString(64)
  for i in 0 ..< 64:
    ipad[i] = chr(k[i].ord xor 0x36)
    opad[i] = chr(k[i].ord xor 0x5c)
  var inner = initSha_256()
  inner.update(ipad)
  var s = inner
  s.update(data)
  var outer = initSha_256()
  outer.update(opad)
  outer.update(s.digest())
  outer.digest()

proc computeVerifier*(password: string; salt: openArray[byte];
                      iterations: int): seq[byte] =
  ## PBKDF2-HMAC-SHA256, one 32-byte block.
  doAssert iterations > 0
  var msg = newString(salt.len + 4)
  for i, b in salt: msg[i] = chr(b)
  msg[salt.len + 3] = '\1'          # block index 1, big-endian
  var u = hmacSha256(password, msg)
  var t = u
  for _ in 1 ..< iterations:
    u = hmacSha256(password, u)
    for i in 0 ..< t.len: t[i] = chr(t[i].ord xor u[i].ord)
  result = newSeq[byte](t.len)
  for i, c in t: result[i] = c.ord.byte

proc be64(v: uint64): string =
  result = newString(8)
  for i in 0 ..< 8: result[7 - i] = chr((v shr (8 * i)) and 0xFF)

proc proofInput*(ch: Challenge; clientNonce: openArray[byte];
                 accountName: string): string =
  ## Transcript bound into a password proof: session, both nonces, account.
  result = be64(ch.sessionId)
  for b in ch.serverNonce: result.add chr(b)
  for b in clientNonce: result.add chr(b)
  result.add be64(uint64(accountName.len))
  result.add accountName

proc computeProof*(verifier: openArray[byte]; input: string): seq[byte] =
  var key = newString(verifier.len)
  for i, b in verifier: key[i] = chr(b)
  let m = hmacSha256(key, input)
  result = newSeq[byte](m.len)
  for i, c in m: result[i] = c.ord.byte

proc passwordProof*(password, accountName: string; ch: Challenge;
                    clientNonce: openArray[byte]): seq[byte] =
  computeProof(computeVerifier(password, ch.salt, ch.iterations),
               proofInput(ch, clientNonce, accountName))

proc randomBytes*(n: int): seq[byte] =
  urandom(n)

proc constantTimeEqual*(a, b: openArray[byte]): bool =
  if a.len != b.len: return false
  var d = 0'u8
  for i in 0 ..< a.len: d = d or (a[i] xor b[i])
  d == 0

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc encodeVerifier*(salt, verifier: seq[byte]; iterations: int): string =
  VerifierKdf & "$" & $iterations & "$" & base64.encode(salt) & "$" &
    base64.encode(verifier)

proc decodeVerifier*(s: string): Option[VerifierRecord] =
  let parts = s.split('$')
  if parts.len != 4: return none(VerifierRecord)
  let iters = parseInt(parts[1])
  if iters <= 0: return none(VerifierRecord)
  some(VerifierRecord(kdf: parts[0], iterations: iters,
    salt: base64.decode(parts[2]).toBytes, verifier: base64.decode(parts[3]).toBytes))

var cachedIterations = 0

proc calibratedIterations*(targetMs: int = DefaultVerifierMs): int =
  ## Iteration count that costs about `targetMs` on this machine.
  if cachedIterations == 0:
    const probe = 2000
    let t0 = epochTime()
    discard computeVerifier("newnw-calibration", newSeq[byte](SaltLength), probe)
    let perMs = max(1e-9, (epochTime() - t0) * 1000.0 / float(probe))
    cachedIterations = clamp(int(float(targetMs) / perMs), 10_000, 10_000_000)
  cachedIterations

# ---- store ----

proc openAccountStore*(path: string = ""): AccountStore =
  ## Opens (or creates) the server-state DB. Empty path = in-memory DB.
  let target = if path.len == 0: ":memory:" else: path
  let db = open(target, "", "", "")
  discard db.getValue(sql"PRAGMA journal_mode = WAL")
  # db_sqlite's exec prepares only the first statement of a multi-statement
  # string, so run the schema one statement at a time.
  for stmt in Schema.split(';'):
    let s = stmt.strip
    if s.len > 0: db.exec(sql(s))
  let found = db.getValue(sql"SELECT value FROM server_meta WHERE key = 'schema_version'")
  if found.len == 0:
    db.exec(sql"INSERT INTO server_meta (key, value) VALUES ('schema_version', ?)",
            $AccountsSchemaVersion)
  elif found != $AccountsSchemaVersion:
    close(db)
    raise newException(CatchableError, "server-state DB schema " & found &
      " is not supported (expected " & $AccountsSchemaVersion & "): " & path)
  AccountStore(db: db, path: path)

proc closeAccountStore*(s: AccountStore) =
  if s != nil and s.db != nil:
    close(s.db)
    s.db = nil

proc rowToAccount(r: Row): Account =
  Account(id: parseBiggestInt(r[0]), name: r[1], displayName: r[2], role: r[3],
    banned: r[4] == "1", banReason: r[5], createdAt: r[6], lastLoginAt: r[7])

proc findAccount*(s: AccountStore, name: string): Option[Account] =
  let r = s.db.getRow(sql"""
    SELECT id, name, display_name, role, banned, ban_reason, created_at, last_login_at
    FROM accounts WHERE name = ?""", name.strip.toLowerAscii)
  if r.len == 0 or r[0].len == 0: none(Account) else: some(rowToAccount(r))

proc getAccount*(s: AccountStore, id: int64): Option[Account] =
  let r = s.db.getRow(sql"""
    SELECT id, name, display_name, role, banned, ban_reason, created_at, last_login_at
    FROM accounts WHERE id = ?""", id)
  if r.len == 0 or r[0].len == 0: none(Account) else: some(rowToAccount(r))

proc listAccounts*(s: AccountStore): seq[Account] =
  for r in s.db.getAllRows(sql"""
    SELECT id, name, display_name, role, banned, ban_reason, created_at, last_login_at
    FROM accounts ORDER BY name"""):
    result.add rowToAccount(r)

proc accountError*(name, password, role: string): string =
  ## Why an account cannot be created; empty when the input is acceptable.
  if name.strip.len < 3 or name.strip.len > MaxAccountNameLength:
    return "account name must be 3.." & $MaxAccountNameLength & " characters"
  for ch in name.strip:
    if not (ch.isAlphaAscii or ch.isDigit or ch in {'_', '-', '.'}):
      return "account name may only use letters, digits, _ - ."
  if password.len < MinPasswordLength:
    return "password must be at least " & $MinPasswordLength & " characters"
  if password.len > 1024: return "password is too long"
  if role notin AccountRoles: return "unknown role: " & role
  ""

proc createAccount*(s: AccountStore, name, password: string;
                    displayName = "", role = "player",
                    iterations = 0): int64 =
  ## Creates an account and returns its id. Raises ValueError with the
  ## reason when the input is rejected or the name is taken.
  let err = accountError(name, password, role)
  if err.len > 0: raise newException(ValueError, err)
  let canonical = name.strip.toLowerAscii
  if findAccount(s, canonical).isSome:
    raise newException(ValueError, "account already exists: " & canonical)
  let iters = if iterations > 0: iterations else: calibratedIterations()
  let salt = randomBytes(SaltLength)
  s.db.tryInsertID(sql"""
    INSERT INTO accounts (name, display_name, role, verifier, created_at)
    VALUES (?, ?, ?, ?, ?)""", canonical,
    (if displayName.strip.len > 0: displayName.strip else: name.strip), role,
    encodeVerifier(salt, computeVerifier(password, salt, iters), iters),
    nowStamp())

proc setPassword*(s: AccountStore, name, password: string;
                  iterations = 0): bool =
  if password.len < MinPasswordLength:
    raise newException(ValueError, "password must be at least " &
                       $MinPasswordLength & " characters")
  let acc = findAccount(s, name)
  if acc.isNone: return false
  let iters = if iterations > 0: iterations else: calibratedIterations()
  let salt = randomBytes(SaltLength)
  s.db.exec(sql"UPDATE accounts SET verifier = ? WHERE id = ?",
            encodeVerifier(salt, computeVerifier(password, salt, iters), iters),
            acc.get.id)
  true

proc setRole*(s: AccountStore, name, role: string): bool =
  if role notin AccountRoles:
    raise newException(ValueError, "unknown role: " & role)
  s.db.execAffectedRows(sql"UPDATE accounts SET role = ? WHERE name = ?", role,
                        name.strip.toLowerAscii) > 0

proc setBan*(s: AccountStore, name: string, banned: bool;
             reason = ""): bool =
  s.db.execAffectedRows(sql"UPDATE accounts SET banned = ?, ban_reason = ? WHERE name = ?",
    (if banned: 1 else: 0), (if banned: reason else: ""),
    name.strip.toLowerAscii) > 0

proc deleteAccount*(s: AccountStore, name: string): bool =
  let acc = findAccount(s, name)
  if acc.isNone: return false
  s.db.exec(sql"DELETE FROM vault WHERE account_id = ?", acc.get.id)
  s.db.exec(sql"UPDATE identities SET account_id = 0 WHERE account_id = ?", acc.get.id)
  s.db.exec(sql"DELETE FROM accounts WHERE id = ?", acc.get.id)
  true

proc accountVerifier*(s: AccountStore, id: int64): Option[VerifierRecord] =
  let v = s.db.getValue(sql"SELECT verifier FROM accounts WHERE id = ?", id)
  if v.len == 0: none(VerifierRecord) else: decodeVerifier(v)

proc touchLogin*(s: AccountStore, id: int64) =
  s.db.exec(sql"UPDATE accounts SET last_login_at = ? WHERE id = ?", nowStamp(), id)

# ---- vault ----

proc vaultList*(s: AccountStore, accountId: int64): seq[VaultEntry] =
  for r in s.db.getAllRows(sql"""
    SELECT slot, updated_at, length(payload) FROM vault
    WHERE account_id = ? ORDER BY slot""", accountId):
    result.add VaultEntry(slot: r[0], updatedAt: r[1], size: parseInt(r[2]))

proc vaultGet*(s: AccountStore, accountId: int64, slot: string): Option[string] =
  let v = s.db.getValue(sql"SELECT payload FROM vault WHERE account_id = ? AND slot = ?",
                        accountId, slot)
  if v.len == 0: none(string) else: some(v)

proc vaultPut*(s: AccountStore, accountId: int64, slot, payload: string) =
  s.db.exec(sql"""
    INSERT INTO vault (account_id, slot, payload, updated_at) VALUES (?, ?, ?, ?)
    ON CONFLICT(account_id, slot) DO UPDATE SET
      payload = excluded.payload, updated_at = excluded.updated_at""",
    accountId, slot, payload, nowStamp())

proc vaultDelete*(s: AccountStore, accountId: int64, slot: string): bool =
  s.db.execAffectedRows(sql"DELETE FROM vault WHERE account_id = ? AND slot = ?",
                        accountId, slot) > 0

# ---- identities and key bans ----

proc importIdentity*(s: AccountStore; e: CdKeyEntry;
                     accountId = 0'i64): bool =
  ## Imports one valid, enabled `cdkey.ini` entry. Returns true when the key
  ## is new. A known public key is refreshed and relinked to `accountId`
  ## when one is given; its existing link is kept otherwise.
  if not e.valid or not e.enabled: return false
  let prev = s.db.getValue(sql"""
    SELECT account_id FROM identities WHERE public_key = ?""", e.publicPart)
  if prev.len == 0:
    s.db.exec(sql"""
      INSERT INTO identities (public_key, product, slot, fingerprint,
                              account_id, enabled, imported_at)
      VALUES (?, ?, ?, ?, ?, 1, ?)""",
      e.publicPart, e.product, e.slot, keyFingerprint(e.key), accountId,
      nowStamp())
    return true
  s.db.exec(sql"""
    UPDATE identities SET product = ?, slot = ?, fingerprint = ?,
      account_id = ? WHERE public_key = ?""",
    e.product, e.slot, keyFingerprint(e.key),
    (if accountId > 0: accountId else: parseBiggestInt(prev)), e.publicPart)
  false

proc importCdKeyFile*(s: AccountStore, cf: CdKeyFile;
                      accountId = 0'i64): ImportSummary =
  for e in cf.entries:
    if not e.valid or not e.enabled:
      inc result.skipped
      continue
    let before = s.db.getValue(sql"SELECT account_id FROM identities WHERE public_key = ?",
                               e.publicPart)
    if importIdentity(s, e, accountId):
      inc result.imported
    elif accountId > 0 and before.len > 0 and before != $accountId:
      inc result.relinked

proc findIdentity*(s: AccountStore, publicKey: string): Option[Identity] =
  let r = s.db.getRow(sql"""
    SELECT public_key, product, slot, fingerprint, account_id, enabled, imported_at
    FROM identities WHERE public_key = ?""", publicKey.toUpperAscii)
  if r.len == 0 or r[0].len == 0: none(Identity)
  else: some(Identity(publicKey: r[0], product: r[1], slot: r[2], fingerprint: r[3],
    accountId: parseBiggestInt(r[4]), enabled: r[5] == "1", importedAt: r[6]))

proc listIdentities*(s: AccountStore): seq[Identity] =
  for r in s.db.getAllRows(sql"""
    SELECT public_key, product, slot, fingerprint, account_id, enabled, imported_at
    FROM identities ORDER BY public_key"""):
    result.add Identity(publicKey: r[0], product: r[1], slot: r[2], fingerprint: r[3],
      accountId: parseBiggestInt(r[4]), enabled: r[5] == "1", importedAt: r[6])

proc banKey*(s: AccountStore, publicKey: string, reason = "") =
  s.db.exec(sql"""
    INSERT INTO key_bans (public_key, reason, banned_at) VALUES (?, ?, ?)
    ON CONFLICT(public_key) DO UPDATE SET reason = excluded.reason""",
    publicKey.toUpperAscii, reason, nowStamp())

proc unbanKey*(s: AccountStore, publicKey: string): bool =
  s.db.execAffectedRows(sql"DELETE FROM key_bans WHERE public_key = ?",
                        publicKey.toUpperAscii) > 0

proc isKeyBanned*(s: AccountStore, publicKey: string): bool =
  s.db.getValue(sql"SELECT 1 FROM key_bans WHERE public_key = ?",
                publicKey.toUpperAscii).len > 0

proc listKeyBans*(s: AccountStore): seq[KeyBan] =
  for r in s.db.getAllRows(sql"SELECT public_key, reason, banned_at FROM key_bans ORDER BY public_key"):
    result.add KeyBan(publicKey: r[0], reason: r[1], bannedAt: r[2])

# ---- authentication ----

proc accepted*(a: Account): AuthDecision =
  AuthDecision(account: some(a))

proc rejected*(reason: AuthRejectReason; detail = ""): AuthDecision =
  AuthDecision(reason: reason, detail: detail)

proc newChallenge*(sessionId: uint64; v: VerifierRecord): Challenge =
  Challenge(sessionId: sessionId, salt: v.salt, iterations: v.iterations,
            serverNonce: randomBytes(NonceLength))

proc dummyChallenge*(sessionId: uint64): Challenge =
  ## Challenge shape handed to unknown accounts, so a login attempt does
  ## not reveal whether the name exists before the proof is checked.
  Challenge(sessionId: sessionId, salt: randomBytes(SaltLength),
            iterations: calibratedIterations(), serverNonce: randomBytes(NonceLength))

proc newLocalAuth*(): LocalAuth = LocalAuth()

method authenticate*(p: AuthProvider; s: AccountStore; req: AuthRequest;
                     ch: Challenge): AuthDecision {.base.} =
  rejected(arNotAllowed)

method authenticate*(p: LocalAuth; s: AccountStore; req: AuthRequest;
                     ch: Challenge): AuthDecision =
  let acc = findAccount(s, req.accountName)
  if acc.isNone:
    discard computeVerifier("newnw-unknown-account", ch.salt, ch.iterations)
    return rejected(arNoSuchAccount)
  let a = acc.get
  if a.banned: return rejected(arAccountBanned, a.banReason)
  for k in req.publicKeys:
    if s.isKeyBanned(k): return rejected(arKeyBanned, k)
  let v = accountVerifier(s, a.id)
  if v.isNone or v.get.kdf != VerifierKdf:
    return rejected(arNotAllowed, "unsupported password verifier")
  let expected = computeProof(v.get.verifier,
    proofInput(ch, req.clientNonce, req.accountName))
  if req.proof.len != expected.len or
     not constantTimeEqual(req.proof, expected):
    return rejected(arBadCredentials)
  accepted(a)

method authenticate*(p: ExternalAuth; s: AccountStore; req: AuthRequest;
                     ch: Challenge): AuthDecision =
  if p.verify != nil:
    let d = p.verify(req)
    if d.isSome:
      let dec = d.get
      if dec.account.isSome:
        let a = dec.account.get
        if a.banned: return rejected(arAccountBanned, a.banReason)
        for k in req.publicKeys:
          if s.isKeyBanned(k): return rejected(arKeyBanned, k)
      return dec
  if p.required: return rejected(arVerifierUnavailable)
  if p.fallback != nil: return p.fallback.authenticate(s, req, ch)
  rejected(arNotAllowed)
