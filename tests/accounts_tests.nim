import std/[os, options, strutils, unittest]
import db_connector/db_sqlite
import newnw/[accounts, cdkey]

# Synthetic keys accepted by the reference nwserver binary (formats/accounts.md).
const
  Vec1 = "UUAAN-NPPXX-TTFFW-WCQ9D-V9LAE-93KG7-YLJPH"  # public part UANPXTFW
  Vec2 = "G7Y4J-RH6KM-7949R-96MUA-NDPDX-HTGFY-WACDQ"  # public part 74R6M999
  Vec3 = "UMUMU-MUMUM-UMUMU-MUUUU-UDUVU-PUAUX-UYUNU"  # public part MMMMMMMM
  TestIterations = 1000

proc tmpDbPath(tag: string): string =
  result = getTempDir() / ("newnw_test_accounts_" & tag & "_" &
                           $getCurrentProcessId()) / "state.db"
  removeDir(result.parentDir)
  createDir(result.parentDir)

proc bytesOf(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc hexOf(b: openArray[byte]): string =
  const digits = "0123456789ABCDEF"
  for v in b:
    result.add digits[v shr 4]
    result.add digits[v and 0x0F]

proc login(s: AccountStore; auth: AuthProvider; name, password: string;
           keys: seq[string] = @[]; sessionId = 7'u64;
           mutate: proc (req: var AuthRequest) = nil): AuthDecision =
  let acc = s.findAccount(name)
  let ch = if acc.isSome: newChallenge(sessionId, s.accountVerifier(acc.get.id).get)
           else: dummyChallenge(sessionId)
  let nonce = randomBytes(NonceLength)
  var req = AuthRequest(accountName: name, clientNonce: nonce,
    proof: passwordProof(password, name, ch, nonce), publicKeys: keys,
    remoteAddress: "127.0.0.1")
  if mutate != nil: mutate(req)
  auth.authenticate(s, req, ch)

suite "password verifiers (PBKDF2-HMAC-SHA256)":
  test "published PBKDF2-HMAC-SHA256 test vectors (password/salt, 32 bytes)":
    check computeVerifier("password", bytesOf("salt"), 1).hexOf ==
      "120FB6CFFCF8B32C43E7225256C4F837A86548C92CCC35480805987CB70BE17B"
    check computeVerifier("password", bytesOf("salt"), 2).hexOf ==
      "AE4D0C95AF6B46D32D0ADFF928F06DD02A303F8EF3C251DFD6E2D85A95474C43"
    check computeVerifier("password", bytesOf("salt"), 4096).hexOf ==
      "C5E478D59288C841AA530DB6845C4C8D962893A001CE4E11A4963873AA98134A"

  test "verifier depends on password, salt and iteration count":
    let base = computeVerifier("secret", bytesOf("0123456789abcdef"), 50)
    check base != computeVerifier("Secret", bytesOf("0123456789abcdef"), 50)
    check base != computeVerifier("secret", bytesOf("0123456789abcdeg"), 50)
    check base != computeVerifier("secret", bytesOf("0123456789abcdef"), 60)
    check base.len == 32

  test "stored verifier format round-trips and tags the algorithm":
    let salt = bytesOf("0123456789abcdef")
    let v = computeVerifier("secret", salt, 50)
    let enc = encodeVerifier(salt, v, 50)
    check enc.startsWith("pbkdf2-sha256$50$")
    let back = decodeVerifier(enc).get
    check back.kdf == VerifierKdf
    check back.iterations == 50
    check back.salt == salt
    check back.verifier == v
    check decodeVerifier("scrypt$1$aa$bb").get.kdf == "scrypt"
    check decodeVerifier("garbage").isNone
    check decodeVerifier("pbkdf2-sha256$0$aa$bb").isNone

  test "constant-time compare":
    check constantTimeEqual(@[1'u8, 2, 3], @[1'u8, 2, 3])
    check not constantTimeEqual(@[1'u8, 2, 3], @[1'u8, 2, 4])
    check not constantTimeEqual(@[1'u8, 2], @[1'u8, 2, 3])

suite "server-state store: accounts":
  test "create, find case-insensitively, list, reject bad input":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    let id = createAccount(s, "Ada", "correct horse", displayName = "Ada L.",
                           iterations = TestIterations)
    check id == 1
    check createAccount(s, "bob", "password89", iterations = TestIterations) == 2
    let a = findAccount(s, "  ADA ").get
    check a.id == id
    check a.name == "ada"
    check a.displayName == "Ada L."
    check a.role == "player"
    check not a.banned
    check a.lastLoginAt == ""
    check listAccounts(s).len == 2
    check listAccounts(s)[0].name == "ada"
    check listAccounts(s)[1].displayName == "bob"
    expect ValueError: discard createAccount(s, "ADA", "password89", iterations = TestIterations)
    expect ValueError: discard createAccount(s, "x", "password89")
    expect ValueError: discard createAccount(s, "carol", "short")
    expect ValueError: discard createAccount(s, "carol", "password89", role = "root")
    expect ValueError: discard createAccount(s, "carol!", "password89")
    check findAccount(s, "nope").isNone
    check getAccount(s, 99).isNone

  test "password change, role, ban and delete":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    let id = createAccount(s, "ada", "password-one", iterations = TestIterations)
    let auth = newLocalAuth()
    check login(s, auth, "ada", "password-one").reason == arNone
    check login(s, auth, "ada", "password-two").reason == arBadCredentials
    check setPassword(s, "ada", "password-two", TestIterations)
    check login(s, auth, "ada", "password-one").reason == arBadCredentials
    check login(s, auth, "ada", "password-two").reason == arNone
    check not setPassword(s, "nope", "password-two", TestIterations)
    expect ValueError: discard setPassword(s, "ada", "short", TestIterations)
    check setRole(s, "ada", "dm")
    check findAccount(s, "ada").get.role == "dm"
    check not setRole(s, "nope", "dm")
    expect ValueError: discard setRole(s, "ada", "wizard")
    check setBan(s, "ada", true, "griefing")
    let banned = findAccount(s, "ada").get
    check banned.banned
    check banned.banReason == "griefing"
    check setBan(s, "ada", false)
    check not findAccount(s, "ada").get.banned
    check findAccount(s, "ada").get.banReason == ""
    check not deleteAccount(s, "nope")
    check deleteAccount(s, "ada")
    check findAccount(s, "ada").isNone

  test "file-backed store persists and a foreign schema version is refused":
    let path = tmpDbPath("persist")
    defer: removeDir(path.parentDir)
    let s = openAccountStore(path)
    discard createAccount(s, "ada", "password-one", role = "dm",
                          iterations = TestIterations)
    vaultPut(s, 1, "slot1", "{}")
    closeAccountStore(s)
    let again = openAccountStore(path)
    defer: closeAccountStore(again)
    check again.findAccount("ada").get.role == "dm"
    check again.vaultGet(1, "slot1").get == "{}"
    again.db.exec(sql"UPDATE server_meta SET value = '99' WHERE key = 'schema_version'")
    closeAccountStore(again)
    expect CatchableError: discard openAccountStore(path)

suite "server-state store: vault":
  test "put, get, list, overwrite and delete per account":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    let a = createAccount(s, "ada", "password-one", iterations = TestIterations)
    let b = createAccount(s, "bob", "password-one", iterations = TestIterations)
    vaultPut(s, a, "hero", "{\"v\":1}")
    vaultPut(s, a, "Wizard", "second")
    vaultPut(s, b, "hero", "other account")
    let entries = vaultList(s, a)
    check entries.len == 2
    check entries[0].slot == "Wizard"
    check entries[0].size == 6
    check entries[1].slot == "hero"
    check entries[1].size == 7
    check entries[0].updatedAt == nowStamp() or entries[0].updatedAt.len == 20
    check vaultGet(s, a, "hero").get == "{\"v\":1}"
    check vaultGet(s, b, "hero").get == "other account"
    vaultPut(s, a, "hero", "replaced")
    check vaultGet(s, a, "hero").get == "replaced"
    check vaultList(s, a).len == 2
    check vaultDelete(s, a, "Wizard")
    check vaultGet(s, a, "Wizard").isNone
    check not vaultDelete(s, a, "Wizard")
    check deleteAccount(s, "ada")
    check vaultList(s, a).len == 0
    check vaultList(s, b).len == 1

suite "server-state store: legacy CD-key identities":
  test "import keeps valid enabled keys, skips the rest, relinks known keys":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    let ada = createAccount(s, "ada", "password-one", iterations = TestIterations)
    let bob = createAccount(s, "bob", "password-one", iterations = TestIterations)
    let ini = "[NWN1]\nYourKey=" & Vec1 & "\n#YourKey=" & Vec2 & "\n" &
              "XP1Key=AAAAA-AAAAA-AAAAA-AAAAA-AAAAA-AAAAA-AAAAA\n[XP1]\nXP3Key=" & Vec3 & "\n"
    let r1 = importCdKeyFile(s, parseCdKeyIni(ini), ada)
    check r1 == ImportSummary(imported: 2, skipped: 2, relinked: 0)
    let ids = listIdentities(s)
    check ids.len == 2
    check findIdentity(s, "uanpxtfw").get.accountId == ada
    check findIdentity(s, "UANPXTFW").get.product == "NWN1"
    check findIdentity(s, "UANPXTFW").get.slot == "YourKey"
    check findIdentity(s, "UANPXTFW").get.fingerprint == keyFingerprint(Vec1)
    check findIdentity(s, "UANPXTFW").get.enabled
    check findIdentity(s, "MMMMMMMM").get.product == "XP1"
    check findIdentity(s, "MMMMMMMM").get.slot == "XP3Key"
    check findIdentity(s, "74R6M999").isNone
    # re-import into another account relinks; importing without an account keeps the link
    let r2 = importCdKeyFile(s, parseCdKeyIni("[NWN1]\nYourKey=" & Vec1 & "\n"), bob)
    check r2 == ImportSummary(imported: 0, skipped: 0, relinked: 1)
    check findIdentity(s, "UANPXTFW").get.accountId == bob
    let r3 = importCdKeyFile(s, parseCdKeyIni("[NWN1]\nYourKey=" & Vec1 & "\n"))
    check r3 == ImportSummary(imported: 0, skipped: 0, relinked: 0)
    check findIdentity(s, "UANPXTFW").get.accountId == bob
    check listIdentities(s).len == 2
    check deleteAccount(s, "bob")
    check findIdentity(s, "UANPXTFW").get.accountId == 0

  test "key bans are keyed by the public part and are case-insensitive":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    banKey(s, "uanpxtfw", "shared key")
    check isKeyBanned(s, "UANPXTFW")
    check not isKeyBanned(s, "74R6M999")
    banKey(s, "UANPXTFW", "updated reason")
    check listKeyBans(s) == @[KeyBan(publicKey: "UANPXTFW", reason: "updated reason",
                                     bannedAt: listKeyBans(s)[0].bannedAt)]
    check unbanKey(s, "uanpxtfw")
    check not isKeyBanned(s, "UANPXTFW")
    check not unbanKey(s, "UANPXTFW")

suite "authentication providers":
  test "local auth accepts the right password and nothing else":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    discard createAccount(s, "ada", "password-one", iterations = TestIterations)
    let auth = newLocalAuth()
    let ok = login(s, auth, "ada", "password-one")
    check ok.reason == arNone
    check ok.account.get.name == "ada"
    check login(s, auth, "ada", "password-two").reason == arBadCredentials
    check login(s, auth, "ada", "password-on").reason == arBadCredentials
    check login(s, auth, "ADA", "password-one").reason == arNone
    check login(s, auth, "nope", "password-one").reason == arNoSuchAccount
    check login(s, auth, "", "password-one").reason == arNoSuchAccount

  test "proof is bound to session, server nonce, client nonce and account":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    discard createAccount(s, "ada", "password-one", iterations = TestIterations)
    discard createAccount(s, "bob", "password-one", iterations = TestIterations)
    let auth = newLocalAuth()
    check login(s, auth, "ada", "password-one", sessionId = 8'u64).reason == arNone
    check login(s, auth, "ada", "password-one",
                mutate = proc (req: var AuthRequest) =
                  req.clientNonce[0] = req.clientNonce[0] xor 1'u8).reason ==
          arBadCredentials
    # a proof minted for one session/nonce must not carry to another challenge
    let acc = s.findAccount("ada").get
    let chA = newChallenge(7, s.accountVerifier(acc.id).get)
    let chB = newChallenge(7, s.accountVerifier(acc.id).get)
    let nonce = randomBytes(NonceLength)
    let replay = AuthRequest(accountName: "ada", clientNonce: nonce,
      proof: passwordProof("password-one", "ada", chA, nonce))
    check auth.authenticate(s, replay, chA).reason == arNone
    check auth.authenticate(s, replay, chB).reason == arBadCredentials
    let bobAcc = s.findAccount("bob").get
    let chBob = newChallenge(7, s.accountVerifier(bobAcc.id).get)
    let swapped = AuthRequest(accountName: "bob", clientNonce: nonce,
      proof: passwordProof("password-one", "ada", chBob, nonce))
    check auth.authenticate(s, swapped, chBob).reason == arBadCredentials

  test "account bans and key bans are enforced before credentials":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    discard createAccount(s, "ada", "password-one", iterations = TestIterations)
    banKey(s, "74R6M999")
    let auth = newLocalAuth()
    check login(s, auth, "ada", "password-one", keys = @["UANPXTFW"]).reason == arNone
    check login(s, auth, "ada", "password-one", keys = @["74R6M999"]).reason == arKeyBanned
    check login(s, auth, "ada", "wrong-password", keys = @["74R6M999"]).reason ==
          arKeyBanned
    check setBan(s, "ada", true, "banned by admin")
    let banned = login(s, auth, "ada", "password-one")
    check banned.reason == arAccountBanned
    check banned.detail == "banned by admin"
    check login(s, auth, "ada", "wrong-password").reason == arAccountBanned

  test "external verifier: fallback when unreachable, required, accept path":
    let s = openAccountStore("")
    defer: closeAccountStore(s)
    let id = createAccount(s, "ada", "password-one", iterations = TestIterations)
    discard createAccount(s, "vic", "password-one", iterations = TestIterations)
    discard setBan(s, "vic", true, "banned")
    banKey(s, "MMMMMMMM")
    var reachable = false
    var asked = 0
    let ext = ExternalAuth(
      verify: proc (req: AuthRequest): Option[AuthDecision] =
        inc asked
        if not reachable: return none(AuthDecision)
        if req.accountName == "vic": return some(accepted(s.getAccount(id).get))
        return some(rejected(arBadCredentials, "not a customer")),
      required: false,
      fallback: newLocalAuth())
    check login(s, ext, "ada", "password-one").reason == arNone   # fallback decides
    check asked == 1
    check login(s, ext, "ada", "wrong-password").reason == arBadCredentials
    reachable = true
    check login(s, ext, "ada", "anything").reason == arBadCredentials   # external says no, no fallback
    check login(s, ext, "vic", "anything").account.get.name == "ada"
    banKey(s, "MMMMMMMM")
    check login(s, ext, "vic", "anything", keys = @["MMMMMMMM"]).reason == arKeyBanned
    let strict = ExternalAuth(verify: ext.verify, required: true)
    reachable = false
    check login(s, strict, "ada", "password-one").reason == arVerifierUnavailable
    let noVerifier = ExternalAuth()
    check login(s, noVerifier, "ada", "password-one").reason == arNotAllowed
