import std/[base64, json, net, options, posix, sequtils, strutils, tables, unittest]

import newnw/[accounts, metrics, natives, protocol, rules, server, soak,
              world, worldserver]

const
  TestIterations = 1000
  Pass = "password-one"
  RemoteA = "127.0.0.1:40000"

proc mk2da(cols: openArray[string], rows: openArray[seq[string]]): string =
  result = "2DA V2.0\n\n" & cols.join(" ") & "\n"
  for i, row in rows:
    result.add $i
    for j in 0 ..< cols.len:
      let v = if j < row.len and row[j].len > 0: row[j] else: "****"
      result.add " " & v
    result.add "\n"

proc synthTables(): Table[string, string] =
  result = initTable[string, string]()
  let classCols = ["Label", "HitDie", "AttackBonusTable", "FeatsTable",
    "SavingThrowTable", "SkillsTable", "BonusFeatsTable", "SkillPointBase",
    "SpellGainTable", "SpellKnownTable", "PlayerClass", "SpellCaster",
    "PrimaryAbil"]
  var classRows: seq[seq[string]] = @[]
  classRows.add @["Fighter", "10", "cls_atk_1", "", "cls_sav_1", "", "", "2",
                  "", "", "1", "0", "STR"]
  result["classes"] = mk2da(classCols, classRows)
  let raceCols = ["Label", "Appearance", "StrAdjust", "DexAdjust", "ConAdjust",
    "IntAdjust", "WisAdjust", "ChaAdjust", "FeatsTable",
    "ExtraFeatsAtFirstLevel", "ExtraSkillPointsPerLevel",
    "FirstLevelSkillPointsMultiplier", "NormalFeatEveryNthLevel",
    "NumberNormalFeatsEveryNthLevel", "SkillPointModifierAbility"]
  var raceRows: seq[seq[string]] = @[]
  for i in 0 .. 6:
    raceRows.add @[(if i == 6: "Human" else: "Race" & $i), "0", "0", "0",
                   "0", "0", "0", "0", "", "0", "0", "4", "3", "1", "INT"]
  result["racialtypes"] = mk2da(raceCols, raceRows)

proc newTestWorld(): World =
  let tables = synthTables()
  let rules = newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))
  result = newWorld(proc (name: string): Option[string] = none(string),
                    moduleName = "Soak Module", rules = rules)
  let ctx = result.host.ctx
  let area = ctx.addObject(okArea, "area1", "Test Area", "area1")
  ctx.startLocation = Location(areaId: area, x: 1.0'f32, y: 2.0'f32,
                               z: 0.0'f32, facing: 0.0'f32)
  let guard = ctx.addObject(okCreature, "guard", "Guard", "guard",
                            areaId = area)
  var go = ctx.objects[guard]
  go.posX = 4.0'f32
  go.posY = 2.0'f32
  ctx.objects[guard] = go

proc makeStore(): AccountStore =
  result = openAccountStore("")
  discard createAccount(result, "ada", Pass, iterations = TestIterations)
  discard createAccount(result, "bob", Pass, iterations = TestIterations)

proc packet(kind: PacketKind; sessionId, seq: uint32;
            payload: JsonNode = nil): string =
  encodePacket(kind, sessionId, seq, payload)

proc decoded(replies: seq[string]): seq[Packet] =
  for r in replies:
    let p = decodePacket(r)
    if p.isSome: result.add p.get

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc challengeFrom(sid: uint32; replies: seq[string]): Challenge =
  let p = decoded(replies)[0]
  Challenge(sessionId: uint64(sid),
    salt: toBytes(base64.decode(p.payload["salt"].getStr)),
    iterations: p.payload["iterations"].getInt,
    serverNonce: toBytes(base64.decode(p.payload["serverNonce"].getStr)))

proc authPayload(account: string; ch: Challenge;
                 password = Pass): JsonNode =
  let nonce = randomBytes(32)
  let proof = passwordProof(password, account, ch, nonce)
  %*{"account": account, "clientNonce": base64.encode(nonce),
     "proof": base64.encode(proof)}

proc authenticate(gs: var GameServer; account: string; seq: var uint32;
                  password = Pass): uint32 =
  inc seq
  let r0 = gs.handleDatagram(
    packet(pkHello, 0, seq, %*{"account": account}), RemoteA)
  let chPkt = decoded(r0)[0]
  check chPkt.kind == pkChallenge
  let ch = challengeFrom(chPkt.sessionId, r0)
  inc seq
  let r1 = gs.handleDatagram(
    packet(pkAuth, chPkt.sessionId, seq, authPayload(account, ch, password)),
    RemoteA)
  check decoded(r1)[0].kind == pkAuthResult
  chPkt.sessionId

proc enterWorld(gs: var GameServer; sid: uint32; slot, name: string;
                seq: var uint32): uint32 =
  inc seq
  let rc = gs.handleDatagram(packet(pkCreateChar, sid, seq,
    %*{"slot": slot, "name": name, "class": 0}), RemoteA)
  check decoded(rc)[0].kind == pkCharCreated
  inc seq
  let re = gs.handleDatagram(
    packet(pkSelectChar, sid, seq, %*{"slot": slot}), RemoteA)
  let enter = decoded(re).filterIt(it.kind == pkEnter)
  check enter.len == 1
  uint32(enter[0].payload["pc"]["id"].getBiggestInt())

proc newClientSpecs(): seq[ClientSpec] =
  @[ClientSpec(account: "ada", password: Pass, slot: "hero"),
    ClientSpec(account: "bob", password: Pass, slot: "hero")]

suite "M3.3 metrics and structured logs":
  test "counters track sessions, world traffic, saves and errors":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    var gs = newGameServer(store, w)
    var events: seq[string] = @[]
    gs.onEvent = proc (event: string; fields: JsonNode) =
      events.add event
    var seq = 0'u32
    let sid = authenticate(gs, "ada", seq)
    let pcId = enterWorld(gs, sid, "hero", "Aria", seq)
    check pcId != 0
    # malformed datagram is dropped
    check gs.handleDatagram("garbage", RemoteA).len == 0
    # world moves, chat and a bad payload producing an error reply
    inc seq
    let mv = decoded(gs.handleDatagram(
      packet(pkMove, sid, seq, %*{"x": 3.0, "y": 2.0}), RemoteA))
    check mv[0].kind == pkState
    inc seq
    let ch = decoded(gs.handleDatagram(
      packet(pkChat, sid, seq, %*{"text": "hello soak"}), RemoteA))
    check ch[0].kind == pkChatMsg
    inc seq
    let bad = decoded(gs.handleDatagram(
      packet(pkMove, sid, seq, %*{"x": "nope"}), RemoteA))
    check bad[0].kind == pkError
    inc seq
    let bye = decoded(gs.handleDatagram(packet(pkBye, sid, seq, %*{}), RemoteA))
    check bye[0].kind == pkByeAck
    let m = gs.metrics
    check m.packetsIn == 9'u64
    check m.packetsOut >= 7'u64
    check m.malformed == 1'u64
    check m.sessionsOpened == 1'u64
    check m.authOk == 1'u64
    check m.authFail == 0'u64
    check m.enters == 1'u64
    check m.byes == 1'u64
    check m.createChars == 1'u64
    check m.worldMsgs == 3'u64
    check m.moveReqs == 2'u64
    check m.chatMsgs == 1'u64
    check m.errors == 1'u64
    check m.pcSaves >= 1'u64
    check m.pcSaveFails == 0'u64
    check m.disconnects == 0'u64
    # structured events for the lifecycle
    for ev in ["auth_ok", "char_create", "enter", "malformed", "bye", "leave"]:
      check ev in events
    # snapshot serializes as a metrics record with gauges
    let snap = gs.metricsSnapshot()
    check snap["type"].getStr == "metrics"
    check snap["packetsIn"].getBiggestInt == 9
    check snap["inWorld"].getInt == 0
    check snap["sessions"].getInt == 0
    check snap["areas"].getInt == 1
    let line = $snap
    let parsed = parseJson(line)
    check parsed["type"].getStr == "metrics"

  test "auth failures are counted and logged":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    var gs = newGameServer(store, w)
    var events: seq[string] = @[]
    gs.onEvent = proc (event: string; fields: JsonNode) =
      events.add event
    var seq = 0'u32
    inc seq
    let r0 = gs.handleDatagram(
      packet(pkHello, 0, seq, %*{"account": "ada"}), RemoteA)
    let chPkt = decoded(r0)[0]
    let ch = challengeFrom(chPkt.sessionId, r0)
    inc seq
    let r1 = gs.handleDatagram(packet(pkAuth, chPkt.sessionId, seq,
      authPayload("ada", ch, password = "wrong-password")), RemoteA)
    let res = decoded(r1)[0]
    check res.kind == pkAuthResult
    check not res.payload["ok"].getBool
    check gs.metrics.authFail == 1'u64
    check gs.metrics.authOk == 0'u64
    check "auth_fail" in events

  test "eventLine emits parseable JSONL without clobbering ts/event":
    let line = eventLine("enter", %*{"slot": "hero", "ts": 1})
    let o = parseJson(line)
    check o["event"].getStr == "enter"
    check o["slot"].getStr == "hero"
    check o["ts"].getInt != 1

suite "M3.3 soak harness":
  test "in-process soak: two-client co-op, cycles, reconnect resume":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    var gs = newGameServer(store, w)
    var opts = defaultSoakOptions(newClientSpecs())
    opts.cycles = 3
    opts.movesPerCycle = 2
    opts.chatsPerCycle = 2
    opts.reconnectEvery = 2
    opts.timeoutMs = 1000
    let report = runInProcessSoak(gs, opts)
    if not report.ok:
      echo "SOAK FAILURES: ", report.failures
    check report.ok
    check report.failures.len == 0
    check report.stats.creates == 2'u64
    check report.stats.sessions == 8'u64     # 2 co-op + 3 cycles x 2 clients
    check report.stats.enters == 6'u64       # 2 co-op + 2 normal cycles x 2
    check report.stats.resumes == 2'u64      # one per client, cycle 3
    check report.stats.reconnects == 2'u64
    check report.stats.moves == 14'u64       # 2 co-op + 3x2 per client
    check report.stats.chats == 14'u64       # 2 co-op + 3x2 per client
    check report.stats.byes == 6'u64         # 2 co-op + 2 per client
    check report.stats.timeouts == 0'u64
    check report.stats.errors == 0'u64
    check report.stats.cycles == 6'u64
    check report.stats.areaParts > 0'u64
    check gs.metrics.authOk == 8'u64
    check gs.metrics.resumes == 2'u64
    check gs.metrics.pcSaves > 0'u64
    check gs.metrics.errors == 0'u64
    # JSON report shape
    let j = reportJson(report)
    check j["ok"].getBool
    check j["stats"]["cycles"].getBiggestInt == 6

  test "UDP soak: two clients co-op, cycles and reconnect over sockets":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    var gs = newGameServer(store, w)
    let srvSock = openUdpServer("127.0.0.1", Port(0))
    defer: srvSock.close()
    let (host, port) = srvSock.getLocalAddr()
    type GSBox = ref object
      gs: GameServer
    let box = GSBox(gs: gs)
    let pump = proc () =
      discard pollWorldOnce(srvSock, box.gs, 0)
    var wires: seq[Wire] = @[]
    for k in 0 .. 1:
      wires.add newUdpWire($host, port, pump)
    var opts = defaultSoakOptions(newClientSpecs())
    opts.cycles = 3
    opts.movesPerCycle = 1
    opts.chatsPerCycle = 1
    opts.reconnectEvery = 2
    opts.timeoutMs = 2000
    var progressLines: seq[string] = @[]
    let progress = proc (line: string) = progressLines.add line
    let report = runSoak(opts, wires, progress)
    check report.ok
    if not report.ok:
      echo "SOAK FAILURES: ", report.failures
    check report.failures.len == 0
    check report.stats.sessions == 8'u64
    check report.stats.enters == 6'u64
    check report.stats.resumes == 2'u64
    check report.stats.cycles == 6'u64
    check report.stats.timeouts == 0'u64
    check report.stats.errors == 0'u64
    check progressLines.len == 6
    check parseJson(progressLines[0])["event"].getStr == "soak_progress"
    check gs.metrics.authOk == 8'u64
    check gs.metrics.resumes == 2'u64

  test "UDP request skips unsolicited state deltas until correlated reply":
    # Regression for the 53-min M3 soak failure: the server pushes
    # area-delta pkState packets (no `accepted`) while a PC moves, and one
    # arriving ahead of the move reply must not satisfy the request.
    let peer = openUdpServer("127.0.0.1", Port(0))
    defer: peer.close()
    let (host, port) = peer.getLocalAddr()
    let sid = 42'u32
    let pcId = 777'u32
    let delta = encodePacket(pkState, sid, 0'u32, %*{"updates": newJArray()})
    let reply = encodePacket(pkState, sid, 1'u32, %*{"accepted": pcId})
    var responded = false
    let pump = proc () =
      if responded: return
      var fds = TPollfd(fd: cint(peer.getFd), events: POLLIN, revents: 0)
      if posix.poll(addr fds, 1.Tnfds, 0) > 0:
        var buf = newString(2048)
        var rip: IpAddress
        var rport: Port
        let n = peer.recvFrom(buf, buf.len, rip, rport)
        if n > 0:
          responded = true
          peer.sendTo(rip, rport, delta)
          peer.sendTo(rip, rport, reply)
    let wire = newUdpWire($host, port, pump)
    defer: wire.close()
    let accept: AcceptProc = proc (p: Packet): bool =
      p.kind == pkState and p.payload.hasKey("accepted") and
        uint32(p.payload["accepted"].getBiggestInt()) == pcId
    let res = wire.request(
      encodePacket(pkMove, sid, 1'u32, %*{"x": 1.0, "y": 1.0}),
      {pkState, pkError}, 1000, accept)
    check not res.timedOut
    var sawAccepted = false
    for p in res.packets:
      if accept(p): sawAccepted = true
    check sawAccepted
