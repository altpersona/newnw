import std/[base64, json, net, options, strutils, tables, unittest]

import newnw/[accounts, protocol, server]

const
  TestIterations = 1000
  Pass = "password-one"

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc b64(data: openArray[byte]): string = base64.encode(data)

proc packet(kind: PacketKind; sessionId, seq: uint32;
            payload: JsonNode = nil): string =
  encodePacket(kind, sessionId, seq, payload)

proc onlyReply(replies: seq[string]): Packet =
  check replies.len == 1
  let p = decodePacket(replies[0])
  check p.isSome
  p.get

proc challengeFrom(sessionId: uint32; seq: uint32;
                   replies: seq[string]): Challenge =
  let p = onlyReply(replies)
  check p.kind == pkChallenge
  check p.sessionId == sessionId
  check p.seq == seq
  Challenge(sessionId: uint64(p.sessionId),
    salt: toBytes(base64.decode(p.payload["salt"].getStr)),
    iterations: p.payload["iterations"].getInt,
    serverNonce: toBytes(base64.decode(p.payload["serverNonce"].getStr)))

proc authPayload(account: string; ch: Challenge; password = Pass;
                 keys: seq[string] = @[]): JsonNode =
  let nonce = randomBytes(32)
  let proof = passwordProof(password, account, ch, nonce)
  %*{"account": account, "clientNonce": b64(nonce), "proof": b64(proof),
     "keys": keys}

proc makeStore(): AccountStore =
  result = openAccountStore("")
  discard createAccount(result, "ada", Pass, iterations = TestIterations)
  discard createAccount(result, "bob", Pass, iterations = TestIterations)
  let ada = result.findAccount("ada").get.id
  vaultPut(result, ada, "hero", "{\"v\":1}")
  vaultPut(result, ada, "Wizard", "{\"v\":2}")

proc hello(srv: var ServerCore; account: string; seq: uint32 = 1;
           remote = "127.0.0.1:40000"): (Packet, Challenge) =
  let r = srv.handleDatagram(
    packet(pkHello, 0, seq, %*{"account": account}), remote)
  let p = onlyReply(r)
  check p.kind == pkChallenge
  (p, challengeFrom(p.sessionId, seq, r))

proc authed(srv: var ServerCore; account = "ada"; remote = "127.0.0.1:40000";
            seq: var uint32): uint32 =
  let (chPkt, ch) = hello(srv, account, seq, remote)
  inc seq
  let r = srv.handleDatagram(
    packet(pkAuth, chPkt.sessionId, seq, authPayload(account, ch)), remote)
  inc seq
  let p = onlyReply(r)
  check p.kind == pkAuthResult
  check p.payload["ok"].getBool
  chPkt.sessionId

suite "protocol framing":
  test "encode/decode round-trip for control packets":
    let payload = %*{"account": "ada", "salt": "AAEC", "iterations": 1000,
                     "nested": %*{"k": [1, 2, 3]}}
    for kind in PacketKind:
      let raw = encodePacket(kind, 0xDEADBEEF'u32, 0x01020304'u32, payload,
                             FlagReply)
      check raw.len >= HeaderSize
      let p = decodePacket(raw).get
      check p.kind == kind
      check p.flags == FlagReply
      check p.sessionId == 0xDEADBEEF'u32
      check p.seq == 0x01020304'u32
      check p.payload == payload

  test "nil payload encodes as an empty object":
    let p = decodePacket(encodePacket(pkPing, 7, 1, nil)).get
    check p.payload == %*{}

  test "malformed datagrams are rejected":
    let good = encodePacket(pkPing, 1, 1, %*{"t": 5})
    check decodePacket("").isNone
    check decodePacket(good[0 ..< HeaderSize - 1]).isNone
    var bad = good
    bad[0] = 'X'
    check decodePacket(bad).isNone
    bad = good
    bad[4] = chr(ProtoVersion + 1)
    check decodePacket(bad).isNone
    bad = good
    bad[5] = chr(200)
    check decodePacket(bad).isNone
    check decodePacket(good & "x").isNone         # trailing byte / len mismatch
    check decodePacket(good[0 ..< good.len - 1]).isNone
    var nonObj = good[0 ..< HeaderSize] & "[1,2]"
    let hdr = encodePacket(pkPing, 1, 1, %*{})
    nonObj = hdr[0 ..< HeaderSize] & "[1,2]"
    nonObj[16] = chr(5)
    nonObj[17] = chr(0)
    check decodePacket(nonObj).isNone
    var brokenJson = hdr[0 ..< HeaderSize] & "{bad}"
    brokenJson[16] = chr(5)
    brokenJson[17] = chr(0)
    check decodePacket(brokenJson).isNone

  test "oversized payload is rejected on encode":
    let big = %*{"s": repeat('a', MaxPayload)}
    expect ValueError:
      discard encodePacket(pkPing, 1, 1, big)
    let edge = %*{"s": repeat('a', MaxPayload - 10)}
    check decodePacket(encodePacket(pkPing, 1, 1, edge)).isSome

suite "server sessions: handshake and auth":
  test "hello issues a challenge, auth succeeds and logs the login":
    let s = makeStore()
    defer: closeAccountStore(s)
    var srv = newServerCore(s)
    let (chPkt, ch) = hello(srv, "ADA")
    check chPkt.sessionId != 0
    check chPkt.payload["account"].getStr == "ada"
    check ch.iterations == TestIterations
    check ch.salt.len == SaltLength
    check ch.serverNonce.len == NonceLength
    check srv.sessions.len == 1
    var seq = 2'u32
    let r = srv.handleDatagram(
      packet(pkAuth, chPkt.sessionId, seq, authPayload("ada", ch)),
      "127.0.0.1:40000")
    let p = onlyReply(r)
    check p.kind == pkAuthResult
    check p.sessionId == chPkt.sessionId
    check p.seq == seq
    check p.payload["ok"].getBool
    check p.payload["account"].getStr == "ada"
    check p.payload["role"].getStr == "player"
    check p.payload["state"].getStr == "authenticated"
    check not p.payload["resumed"].getBool
    let sess = srv.sessions[chPkt.sessionId]
    check sess.state == ssAuthenticated
    check sess.accountName == "ada"
    check s.findAccount("ada").get.lastLoginAt.len == 20

  test "wrong password, unknown account, mismatched account are rejected":
    let s = makeStore()
    defer: closeAccountStore(s)
    var srv = newServerCore(s)
    # wrong password destroys the session
    let (chPkt, ch) = hello(srv, "ada", 1)
    let bad = onlyReply(srv.handleDatagram(
      packet(pkAuth, chPkt.sessionId, 2, authPayload("ada", ch, "wrong-pass")),
      "127.0.0.1:40000"))
    check bad.kind == pkAuthResult
    check not bad.payload["ok"].getBool
    check bad.payload["reason"].getStr == "bad_credentials"
    check not srv.sessions.hasKey(chPkt.sessionId)
    check srv.handleDatagram(
      packet(pkPing, chPkt.sessionId, 3, %*{}), "127.0.0.1:40000")[0]
      .decodePacket.get.kind == pkError
    # unknown account gets an indistinguishable challenge, then no_such_account
    let (unkPkt, unkCh) = hello(srv, "nobody", 1)
    check unkPkt.payload["account"].getStr == "nobody"
    check unkCh.salt.len == SaltLength
    let unk = onlyReply(srv.handleDatagram(
      packet(pkAuth, unkPkt.sessionId, 2, authPayload("nobody", unkCh)),
      "127.0.0.1:40000"))
    check unk.payload["ok"].getBool == false
    check unk.payload["reason"].getStr == "no_such_account"
    # challenge issued for ada cannot be answered as bob
    let (adaPkt, adaCh) = hello(srv, "ada", 1)
    let swapped = onlyReply(srv.handleDatagram(
      packet(pkAuth, adaPkt.sessionId, 2, authPayload("bob", adaCh)),
      "127.0.0.1:40000"))
    check swapped.payload["reason"].getStr == "not_allowed"

  test "bans and bad auth payloads":
    let s = makeStore()
    defer: closeAccountStore(s)
    banKey(s, "UANPXTFW")
    discard setBan(s, "bob", true, "griefing")
    var srv = newServerCore(s)
    let (chPkt, ch) = hello(srv, "ada", 1)
    let keyBanned = onlyReply(srv.handleDatagram(
      packet(pkAuth, chPkt.sessionId, 2,
             authPayload("ada", ch, keys = @["UANPXTFW"])), "127.0.0.1:40000"))
    check keyBanned.payload["reason"].getStr == "key_banned"
    let (bobPkt, bobCh) = hello(srv, "bob", 1)
    let accBanned = onlyReply(srv.handleDatagram(
      packet(pkAuth, bobPkt.sessionId, 2, authPayload("bob", bobCh)),
      "127.0.0.1:40000"))
    check accBanned.payload["reason"].getStr == "account_banned"
    check accBanned.payload["detail"].getStr == "griefing"
    let (badPkt, _) = hello(srv, "ada", 1)
    let badPayload = onlyReply(srv.handleDatagram(
      packet(pkAuth, badPkt.sessionId, 2, %*{"account": "ada", "proof": "%%%"}),
      "127.0.0.1:40000"))
    check badPayload.payload["reason"].getStr == "bad_request"

  test "state gating, char list, select char, ping and bye":
    let s = makeStore()
    defer: closeAccountStore(s)
    var srv = newServerCore(s, config = ServerConfig(
      moduleName: "PRC8_Tester", challengeTtlMs: 30000,
      idleTimeoutMs: 120000, resumeWindowMs: 60000, maxSessions: 64))
    let (chPkt, ch) = hello(srv, "ada", 1, "127.0.0.1:41000")
    let sid = chPkt.sessionId
    # challenged session: ping works, char ops do not
    let pong = onlyReply(srv.handleDatagram(
      packet(pkPing, sid, 2, %*{"t": 123}), "127.0.0.1:41000"))
    check pong.kind == pkPong
    check pong.payload["t"].getInt == 123
    check pong.payload["serverMs"].getInt > 0
    check onlyReply(srv.handleDatagram(
      packet(pkListChars, sid, 3, %*{}), "127.0.0.1:41000"))
      .payload["code"].getStr == "bad_state"
    # authenticate
    let ok = onlyReply(srv.handleDatagram(
      packet(pkAuth, sid, 4, authPayload("ada", ch)), "127.0.0.1:41000"))
    check ok.payload["ok"].getBool
    let chars = onlyReply(srv.handleDatagram(
      packet(pkListChars, sid, 5, %*{}), "127.0.0.1:41000"))
    check chars.kind == pkChars
    let slots = chars.payload["slots"]
    check slots.len == 2
    check slots[0]["slot"].getStr == "Wizard"
    check slots[1]["slot"].getStr == "hero"
    check slots[1]["size"].getInt == 7
    let missing = onlyReply(srv.handleDatagram(
      packet(pkSelectChar, sid, 6, %*{"slot": "nope"}), "127.0.0.1:41000"))
    check missing.kind == pkError
    check missing.payload["code"].getStr == "no_such_char"
    check srv.sessions[sid].state == ssAuthenticated
    let enter = onlyReply(srv.handleDatagram(
      packet(pkSelectChar, sid, 7, %*{"slot": "hero"}), "127.0.0.1:41000"))
    check enter.kind == pkEnter
    check enter.payload["slot"].getStr == "hero"
    check enter.payload["module"].getStr == "PRC8_Tester"
    check enter.payload["state"].getStr == "in_world"
    check srv.sessions[sid].state == ssInWorld
    check srv.sessions[sid].selectedSlot == "hero"
    # duplicate/older seq is ignored; the next seq is accepted
    check srv.handleDatagram(
      packet(pkPing, sid, 7, %*{}), "127.0.0.1:41000").len == 0
    check onlyReply(srv.handleDatagram(
      packet(pkPing, sid, 8, %*{}), "127.0.0.1:41000")).kind == pkPong
    # bye ends the session
    let bye = onlyReply(srv.handleDatagram(
      packet(pkBye, sid, 9, %*{}), "127.0.0.1:41000"))
    check bye.kind == pkByeAck
    check srv.sessions.len == 0

  test "remote binding and protocol misuse":
    let s = makeStore()
    defer: closeAccountStore(s)
    var srv = newServerCore(s)
    let (chPkt, _) = hello(srv, "ada", 1, "127.0.0.1:42000")
    check srv.handleDatagram(
      packet(pkPing, chPkt.sessionId, 2, %*{}), "127.0.0.1:42999").len == 0
    let wrongKind = onlyReply(srv.handleDatagram(
      packet(pkChallenge, chPkt.sessionId, 3, %*{}), "127.0.0.1:42000"))
    check wrongKind.kind == pkError
    check wrongKind.payload["code"].getStr == "unexpected_type"
    # malformed datagram is ignored
    check srv.handleDatagram("garbage", "127.0.0.1:42000").len == 0
    check srv.handleDatagram(
      packet(pkPing, 999, 1, %*{}), "127.0.0.1:42000")[0].decodePacket.get
      .payload["code"].getStr == "unknown_session"
    check onlyReply(srv.handleDatagram(
      packet(pkHello, 0, 1, %*{"account": ""}), "127.0.0.1:42000"))
      .payload["code"].getStr == "bad_request"

  test "challenge TTL and idle session tick":
    let s = makeStore()
    defer: closeAccountStore(s)
    var clock = 1_000_000'i64
    let clockProc = proc (): int64 = clock
    var srv = newServerCore(s, config = ServerConfig(moduleName: "m",
      challengeTtlMs: 30_000, idleTimeoutMs: 120_000, resumeWindowMs: 60_000,
      maxSessions: 2), nowMs = clockProc)
    let (chPkt, ch) = hello(srv, "ada", 1)
    clock += 30_001
    let expired = onlyReply(srv.handleDatagram(
      packet(pkAuth, chPkt.sessionId, 2, authPayload("ada", ch)),
      "127.0.0.1:40000"))
    check expired.kind == pkAuthResult
    check expired.payload["ok"].getBool == false
    check expired.payload["reason"].getStr == "challenge_expired"
    check srv.sessions.len == 0
    # idle authenticated session is dropped by tick
    var seq = 1'u32
    let sid = authed(srv, "ada", "127.0.0.1:40001", seq)
    clock += 60_000
    srv.tick()
    check srv.sessions.hasKey(sid)
    clock += 60_001
    srv.tick()
    check not srv.sessions.hasKey(sid)
    # maxSessions limit
    discard hello(srv, "ada", 1, "127.0.0.1:40002")
    discard hello(srv, "bob", 1, "127.0.0.1:40003")
    check onlyReply(srv.handleDatagram(
      packet(pkHello, 0, 1, %*{"account": "ada"}), "127.0.0.1:40004"))
      .payload["code"].getStr == "server_full"

  test "reconnect resumes an in-world session inside the resume window":
    let s = makeStore()
    defer: closeAccountStore(s)
    var clock = 5_000_000'i64
    var srv = newServerCore(s, nowMs = proc (): int64 = clock)
    var seq = 1'u32
    let oldSid = authed(srv, "ada", "127.0.0.1:43000", seq)
    discard onlyReply(srv.handleDatagram(
      packet(pkSelectChar, oldSid, seq, %*{"slot": "Wizard"}),
      "127.0.0.1:43000"))
    inc seq
    clock += 10_000
    # reconnect from a new endpoint
    let (chPkt, ch) = hello(srv, "ada", 1, "127.0.0.1:43001")
    let resumed = onlyReply(srv.handleDatagram(
      packet(pkAuth, chPkt.sessionId, 2, authPayload("ada", ch)),
      "127.0.0.1:43001"))
    check resumed.payload["ok"].getBool
    check resumed.payload["state"].getStr == "in_world"
    check resumed.payload["resumed"].getBool
    check resumed.payload["slot"].getStr == "Wizard"
    let sess = srv.sessions[chPkt.sessionId]
    check sess.state == ssInWorld
    check sess.selectedSlot == "Wizard"
    check sess.resumedFrom == oldSid
    check not srv.sessions.hasKey(oldSid)
    # after the resume window the new session starts authenticated only
    clock += 60_001
    let (latePkt, lateCh) = hello(srv, "ada", 1, "127.0.0.1:43002")
    let late = onlyReply(srv.handleDatagram(
      packet(pkAuth, latePkt.sessionId, 2, authPayload("ada", lateCh)),
      "127.0.0.1:43002"))
    check late.payload["ok"].getBool
    check late.payload["state"].getStr == "authenticated"
    check not late.payload["resumed"].getBool
    check not late.payload.hasKey("slot")

  test "external auth provider can accept a login":
    let s = makeStore()
    defer: closeAccountStore(s)
    let ext = ExternalAuth(verify: proc (req: AuthRequest): Option[AuthDecision] =
      if req.accountName == "ada":
        return some(accepted(s.findAccount("ada").get))
      none(AuthDecision), required: true)
    var srv = newServerCore(s, auth = ext)
    let (chPkt, ch) = hello(srv, "ada", 1)
    let ok = onlyReply(srv.handleDatagram(
      packet(pkAuth, chPkt.sessionId, 2, authPayload("ada", ch, "anything")),
      "127.0.0.1:40000"))
    check ok.payload["ok"].getBool
    check ok.payload["account"].getStr == "ada"

  test "vault selection reflects persisted slots after reconnect":
    let s = makeStore()
    defer: closeAccountStore(s)
    let ada = s.findAccount("ada").get.id
    vaultPut(s, ada, "fresh", "{}")
    var srv = newServerCore(s)
    var seq = 1'u32
    let sid = authed(srv, "ada", "127.0.0.1:44000", seq)
    let chars = onlyReply(srv.handleDatagram(
      packet(pkListChars, sid, seq, %*{}), "127.0.0.1:44000"))
    check chars.payload["slots"].len == 3

suite "server UDP transport":
  test "loopback handshake over real UDP sockets":
    let s = makeStore()
    defer: closeAccountStore(s)
    var srv = newServerCore(s)
    let srvSock = openUdpServer("127.0.0.1", Port(0))
    defer: srvSock.close()
    let (host, port) = srvSock.getLocalAddr()
    let cli = newSocket(Domain.AF_INET, SockType.SOCK_DGRAM, Protocol.IPPROTO_UDP, buffered = false)
    defer: cli.close()
    var seq = 1'u32
    cli.sendTo(host, port, packet(pkHello, 0, seq, %*{"account": "ada"}))
    check pollOnce(srvSock, srv, 500)
    var buf = newString(2048)
    var rip: IpAddress
    var rport: Port
    discard cli.recvFrom(buf, buf.len, rip, rport)
    let chPkt = decodePacket(buf).get
    check chPkt.kind == pkChallenge
    let ch = challengeFrom(chPkt.sessionId, 1, @[buf])
    inc seq
    cli.sendTo(host, port,
      packet(pkAuth, chPkt.sessionId, seq, authPayload("ada", ch)))
    check pollOnce(srvSock, srv, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    let authPkt = decodePacket(buf).get
    check authPkt.kind == pkAuthResult
    check authPkt.payload["ok"].getBool
    inc seq
    cli.sendTo(host, port,
      packet(pkSelectChar, chPkt.sessionId, seq, %*{"slot": "hero"}))
    check pollOnce(srvSock, srv, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    let enter = decodePacket(buf).get
    check enter.kind == pkEnter
    check enter.payload["slot"].getStr == "hero"
    inc seq
    cli.sendTo(host, port, packet(pkBye, chPkt.sessionId, seq, %*{}))
    check pollOnce(srvSock, srv, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    check decodePacket(buf).get.kind == pkByeAck
    check srv.sessions.len == 0
