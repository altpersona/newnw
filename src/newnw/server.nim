## newnw server loop and sessions (M3.1): UDP transport over the newnw
## control protocol, handshake/auth sessions backed by the server-state DB.
## Spec: formats/net-protocol.md, formats/accounts.md.

import std/[base64, json, net, options, posix, strutils, tables, times]

import newnw/[accounts, protocol]

const
  DefaultChallengeTtlMs* = 30_000
  DefaultIdleTimeoutMs* = 120_000
  DefaultResumeWindowMs* = 60_000
  DefaultMaxSessions* = 64

type
  SessionState* = enum
    ssChallenged, ssAuthenticated, ssInWorld

  Session* = object
    id*: uint32
    state*: SessionState
    challenge*: Challenge
    requestedAccount*: string   # canonical login name the challenge was issued for
    accountId*: int64
    accountName*: string        # canonical account name after auth
    role*: string
    createdAtMs*, lastSeenMs*: int64
    lastSeq*: uint32
    selectedSlot*: string
    resumedFrom*: uint32        # previous session id when a reconnect resumed state
    remote*: string             # "ip:port" bound to the session

  ServerConfig* = object
    moduleName*: string
    challengeTtlMs*: int64
    idleTimeoutMs*: int64
    resumeWindowMs*: int64
    maxSessions*: int

  ServerCore* = object
    store*: AccountStore
    auth*: AuthProvider
    config*: ServerConfig
    sessions*: Table[uint32, Session]
    nowMs*: proc (): int64

proc defaultServerConfig*(): ServerConfig =
  ServerConfig(moduleName: "", challengeTtlMs: DefaultChallengeTtlMs,
    idleTimeoutMs: DefaultIdleTimeoutMs, resumeWindowMs: DefaultResumeWindowMs,
    maxSessions: DefaultMaxSessions)

proc epochMs(): int64 = int64(epochTime() * 1000.0)

proc newServerCore*(store: AccountStore; auth: AuthProvider = nil;
                    config = defaultServerConfig();
                    nowMs: proc (): int64 = nil): ServerCore =
  ## `auth = nil` selects the server-local provider. `nowMs` is injectable
  ## for deterministic expiry tests; nil = wall clock.
  result.store = store
  result.auth = if auth != nil: auth else: newLocalAuth()
  result.config = config
  result.sessions = initTable[uint32, Session]()
  result.nowMs = if nowMs != nil: nowMs else: epochMs

proc b64(data: openArray[byte]): string =
  base64.encode(data)

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc b64Option(s: string): Option[seq[byte]] =
  try:
    some(toBytes(base64.decode(s)))
  except CatchableError:
    none(seq[byte])

proc jstr(p: JsonNode; key: string; default = ""): string =
  if p.kind == JObject and p.hasKey(key) and p[key].kind == JString:
    p[key].getStr
  else:
    default

proc jstrArray(p: JsonNode; key: string): seq[string] =
  if p.kind == JObject and p.hasKey(key) and p[key].kind == JArray:
    for x in p[key]:
      if x.kind == JString: result.add x.getStr

proc reasonName(r: AuthRejectReason): string =
  case r
  of arNone: "ok"
  of arNoSuchAccount: "no_such_account"
  of arBadCredentials: "bad_credentials"
  of arAccountBanned: "account_banned"
  of arKeyBanned: "key_banned"
  of arVerifierUnavailable: "verifier_unavailable"
  of arNotAllowed: "not_allowed"

proc stateName(s: SessionState): string =
  case s
  of ssChallenged: "challenged"
  of ssAuthenticated: "authenticated"
  of ssInWorld: "in_world"

proc newSessionId(srv: var ServerCore): uint32 =
  while true:
    let b = randomBytes(4)
    var v = 0'u32
    for i in 0 ..< 4: v = v or (uint32(b[i]) shl (8 * i))
    if v != 0 and not srv.sessions.hasKey(v): return v

proc reply(kind: PacketKind; sessionId, seq: uint32;
           payload: JsonNode): seq[string] =
  let body = $payload
  if body.len > MaxPayload:
    let err = %*{"code": "reply_too_large", "message": "payload exceeds " &
                 $MaxPayload & " bytes"}
    return @[encodePacket(pkError, sessionId, seq, err, FlagReply)]
  @[encodePacket(kind, sessionId, seq, payload, FlagReply)]

proc errorReply(sessionId, seq: uint32; code: string, message = ""): seq[string] =
  reply(pkError, sessionId, seq, %*{"code": code, "message": message})

proc rejectedAuth(reason: AuthRejectReason): bool =
  reason != arNone

proc handleAuth(srv: var ServerCore; sess: var Session; pkt: Packet;
                now: int64; removeSession: var bool): seq[string] =
  let cfg = srv.config
  if sess.state != ssChallenged:
    return errorReply(sess.id, pkt.seq, "bad_state", "session is not awaiting auth")
  if now - sess.createdAtMs > cfg.challengeTtlMs:
    removeSession = true
    return reply(pkAuthResult, sess.id, pkt.seq,
      %*{"ok": false, "reason": "challenge_expired"})
  let p = pkt.payload
  let accName = jstr(p, "account").strip.toLowerAscii
  if accName.len == 0:
    removeSession = true
    return reply(pkAuthResult, sess.id, pkt.seq,
      %*{"ok": false, "reason": "bad_request", "detail": "account required"})
  let nonceOpt = b64Option(jstr(p, "clientNonce"))
  let proofOpt = b64Option(jstr(p, "proof"))
  if nonceOpt.isNone or proofOpt.isNone:
    removeSession = true
    return reply(pkAuthResult, sess.id, pkt.seq,
      %*{"ok": false, "reason": "bad_request", "detail": "bad base64"})
  var decision: AuthDecision
  if accName != sess.requestedAccount:
    decision = rejected(arNotAllowed, "account does not match challenge")
  else:
    let req = AuthRequest(accountName: accName, clientNonce: nonceOpt.get,
      proof: proofOpt.get, publicKeys: jstrArray(p, "keys"), remoteAddress: sess.remote)
    decision = srv.auth.authenticate(srv.store, req, sess.challenge)
  if rejectedAuth(decision.reason) or decision.account.isNone:
    removeSession = true
    return reply(pkAuthResult, sess.id, pkt.seq,
      %*{"ok": false, "reason": reasonName(decision.reason),
         "detail": decision.detail})
  let acc = decision.account.get
  # One active session per account. A reconnect inside the resume window
  # carries an in-world session's selected character and state over.
  var oldIds: seq[uint32]
  for oid, osess in srv.sessions.pairs:
    if oid != sess.id and osess.accountId == acc.id and
       osess.state in {ssAuthenticated, ssInWorld}:
      oldIds.add oid
  var resumed = false
  for oid in oldIds:
    let old = srv.sessions[oid]
    if old.state == ssInWorld and now - old.lastSeenMs <= cfg.resumeWindowMs and
       old.accountName == acc.name:
      sess.state = ssInWorld
      sess.selectedSlot = old.selectedSlot
      sess.resumedFrom = oid
      resumed = true
    srv.sessions.del(oid)
  sess.accountId = acc.id
  sess.accountName = acc.name
  sess.role = acc.role
  if sess.state == ssChallenged: sess.state = ssAuthenticated
  srv.store.touchLogin(acc.id)
  var resultPayload = %*{"ok": true, "account": acc.name,
    "displayName": acc.displayName, "role": acc.role,
    "state": stateName(sess.state), "resumed": resumed}
  if sess.selectedSlot.len > 0: resultPayload["slot"] = %sess.selectedSlot
  reply(pkAuthResult, sess.id, pkt.seq, resultPayload)

proc handleDatagram*(srv: var ServerCore; data, remote: string): seq[string] =
  ## Processes one client datagram, updates session state and returns the
  ## reply datagrams (empty for malformed or ignored packets).
  let pktOpt = decodePacket(data)
  if pktOpt.isNone: return @[]
  let pkt = pktOpt.get
  let now = srv.nowMs()
  if pkt.kind == pkHello:
    let requested = jstr(pkt.payload, "account").strip.toLowerAscii
    if requested.len == 0 or requested.len > MaxAccountNameLength:
      return errorReply(0, pkt.seq, "bad_request", "account required")
    if srv.sessions.len >= srv.config.maxSessions:
      return errorReply(0, pkt.seq, "server_full")
    let id = srv.newSessionId()
    let acc = srv.store.findAccount(requested)
    var ch: Challenge
    if acc.isSome:
      let v = srv.store.accountVerifier(acc.get.id)
      ch = if v.isSome: newChallenge(uint64(id), v.get)
           else: dummyChallenge(uint64(id))
    else:
      ch = dummyChallenge(uint64(id))
    let sess = Session(id: id, state: ssChallenged, challenge: ch,
      requestedAccount: requested, createdAtMs: now, lastSeenMs: now,
      lastSeq: pkt.seq, remote: remote)
    srv.sessions[id] = sess
    return reply(pkChallenge, id, pkt.seq, %*{
      "account": requested, "salt": b64(ch.salt),
      "iterations": ch.iterations, "serverNonce": b64(ch.serverNonce)})

  if not srv.sessions.hasKey(pkt.sessionId):
    return errorReply(pkt.sessionId, pkt.seq, "unknown_session")
  if srv.sessions[pkt.sessionId].remote != remote:
    return @[]
  if pkt.seq <= srv.sessions[pkt.sessionId].lastSeq:
    return @[]                       # duplicate / replayed sequence
  var sess = srv.sessions[pkt.sessionId]
  sess.lastSeq = pkt.seq
  sess.lastSeenMs = now
  var removeSession = false
  var replies: seq[string] = @[]

  case pkt.kind
  of pkAuth:
    replies = srv.handleAuth(sess, pkt, now, removeSession)
  of pkListChars:
    if sess.state notin {ssAuthenticated, ssInWorld}:
      replies = errorReply(sess.id, pkt.seq, "bad_state")
    else:
      var slots = newJArray()
      for e in srv.store.vaultList(sess.accountId):
        slots.add %*{"slot": e.slot, "size": e.size, "updatedAt": e.updatedAt}
      replies = reply(pkChars, sess.id, pkt.seq, %*{"slots": slots})
  of pkSelectChar:
    if sess.state notin {ssAuthenticated, ssInWorld}:
      replies = errorReply(sess.id, pkt.seq, "bad_state")
    else:
      let slot = jstr(pkt.payload, "slot")
      if slot.len == 0 or srv.store.vaultGet(sess.accountId, slot).isNone:
        replies = errorReply(sess.id, pkt.seq, "no_such_char", slot)
      else:
        sess.selectedSlot = slot
        sess.state = ssInWorld
        replies = reply(pkEnter, sess.id, pkt.seq, %*{
          "slot": slot, "module": srv.config.moduleName, "state": "in_world"})
  of pkPing:
    var p = newJObject()
    p["t"] = if pkt.payload.hasKey("t"): pkt.payload["t"] else: %0
    p["serverMs"] = %now
    replies = reply(pkPong, sess.id, pkt.seq, p)
  of pkBye:
    removeSession = true
    replies = reply(pkByeAck, sess.id, pkt.seq, %*{})
  of pkChallenge, pkAuthResult, pkPong, pkChars, pkEnter, pkByeAck, pkError,
     pkMove, pkState, pkChat, pkChatMsg, pkDm, pkDmResult, pkArea,
     pkCreateChar, pkCharCreated:
    replies = errorReply(sess.id, pkt.seq, "unexpected_type")
  of pkHello:
    discard                          # handled above

  if removeSession:
    srv.sessions.del(sess.id)
  else:
    srv.sessions[sess.id] = sess
  replies

proc tick*(srv: var ServerCore) =
  ## Drops expired challenges and idle sessions.
  let now = srv.nowMs()
  var expired: seq[uint32]
  for id, sess in srv.sessions.pairs:
    if sess.state == ssChallenged:
      if now - sess.createdAtMs > srv.config.challengeTtlMs: expired.add id
    elif now - sess.lastSeenMs > srv.config.idleTimeoutMs:
      expired.add id
  for id in expired: srv.sessions.del(id)

# ---- UDP transport ----

proc openUdpServer*(bindAddr: string; port: Port): Socket =
  ## Binds a UDP socket for the server loop.
  result = newSocket(Domain.AF_INET, SockType.SOCK_DGRAM, Protocol.IPPROTO_UDP, buffered = false)
  result.bindAddr(port, bindAddr)

proc pollOnce*(sock: Socket; srv: var ServerCore; timeoutMs: int;
               log: proc (msg: string) = nil): bool =
  ## Waits up to `timeoutMs` for one datagram, handles it and sends replies.
  ## Returns true when a datagram was processed.
  var fds = TPollfd(fd: cint(sock.getFd), events: POLLIN, revents: 0)
  let ready = posix.poll(addr fds, 1.Tnfds, timeoutMs.cint)
  if ready <= 0: return false
  var data = newString(2048)
  var ip: IpAddress
  var port: Port
  var n: int
  try:
    n = sock.recvFrom(data, data.len, ip, port)
  except CatchableError as e:
    if log != nil: log("recv error: " & e.msg)
    return false
  if n <= 0: return false
  let remote = $ip & ":" & $port
  srv.tick()
  for r in srv.handleDatagram(data, remote):
    try:
      sock.sendTo(ip, port, r)
    except CatchableError as e:
      if log != nil: log("send error: " & e.msg)
  true
