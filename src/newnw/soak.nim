## M3.3 soak harness: headless client driver that repeats login / enter /
## move / chat / bye cycles (with reconnect-resume cycles) over the newnw
## control protocol. Transport-agnostic: tests drive it in-process through
## `GameServer.handleDatagram`, the CLI drives it over real UDP sockets.
## Spec: formats/net-protocol.md.

import std/[base64, json, net, options, os, posix, tables]

import newnw/[accounts, metrics, protocol, worldserver]

type
  ClientSpec* = object
    account*: string
    password*: string
    slot*: string

  SoakOptions* = object
    clients*: seq[ClientSpec]
    cycles*: int            # connect/enter cycles per client (0 = until duration)
    durationMs*: int64      # 0 = use cycles
    movesPerCycle*: int
    chatsPerCycle*: int
    reconnectEvery*: int    # 0 = never; drop without bye every Nth cycle
    gapMs*: int             # pause between cycles
    timeoutMs*: int         # per-request reply timeout
    createSlot*: bool       # create the vault character when missing

  SoakStats* = object
    cycles*, sessions*, enters*, resumes*, creates*, moves*, chats*,
      byes*, reconnects*, errors*, timeouts*, areaParts*: uint64

  SoakReport* = object
    ok*: bool
    elapsedMs*: int64
    stats*: SoakStats
    failures*: seq[string]

  ExchangeResult* = object
    packets*: seq[Packet]
    timedOut*: bool

  AcceptProc* = proc (p: Packet): bool {.closure.}

  RequestProc* = proc (data: string; want: set[PacketKind];
                       timeoutMs: int; accept: AcceptProc): ExchangeResult {.closure.}

  Wire* = object
    request*: RequestProc
    close*: proc ()
    pump*: proc ()          # optional server pump for single-threaded tests

  InProcRouter* = ref object
    gs: GameServer
    inbox: Table[string, seq[Packet]]

  ClientState = object
    account: string
    password: string
    slot: string
    sid: uint32
    seq: uint32
    pcId: uint32
    resumed: bool
    inWorld: bool
    sawArea: bool

  RunCtx = object
    opts: SoakOptions
    stats: SoakStats
    failures: seq[string]
    progress: proc (line: string)

proc defaultSoakOptions*(clients: seq[ClientSpec]): SoakOptions =
  SoakOptions(clients: clients, cycles: 1, durationMs: 0, movesPerCycle: 2,
    chatsPerCycle: 2, reconnectEvery: 0, gapMs: 0, timeoutMs: 3000,
    createSlot: true)

proc jstr(p: JsonNode; key: string; default = ""): string =
  if p.kind == JObject and p.hasKey(key) and p[key].kind == JString:
    p[key].getStr
  else:
    default

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc addFailure(ctx: var RunCtx; tag, msg: string) =
  inc ctx.stats.errors
  if ctx.failures.len < 50:
    ctx.failures.add(tag & ": " & msg)

proc scanPackets(ctx: var RunCtx; st: var ClientState; pkts: seq[Packet]) =
  for p in pkts:
    if p.kind == pkArea:
      st.sawArea = true
      inc ctx.stats.areaParts
    elif p.kind == pkState and p.payload.hasKey("resumed") and
         p.payload["resumed"].kind == JBool and p.payload["resumed"].getBool:
      if p.payload.hasKey("pc") and p.payload["pc"].kind == JObject and
         p.payload["pc"].hasKey("id"):
        st.pcId = uint32(p.payload["pc"]["id"].getBiggestInt)

# ---- in-process transport ----

proc newInProcRouter*(gs: GameServer): InProcRouter =
  InProcRouter(gs: gs, inbox: initTable[string, seq[Packet]]())

proc newInProcWire*(router: InProcRouter; remote: string): Wire =
  let request: RequestProc = proc (data: string; want: set[PacketKind];
                                   timeoutMs: int; accept: AcceptProc): ExchangeResult =
    discard want
    discard timeoutMs
    var direct: seq[Packet] = @[]
    for raw in router.gs.handleDatagram(data, remote):
      let p = decodePacket(raw)
      if p.isSome: direct.add p.get
    var queued: seq[Packet] = @[]
    var i = 0
    while i < router.gs.outbox.len:
      var o = move(router.gs.outbox[i])
      router.gs.outbox.delete(i)
      let p = decodePacket(o.data)
      if p.isSome:
        if o.remote == remote: queued.add p.get
        else: router.inbox.mgetOrPut(o.remote, @[]).add p.get
    var pending: seq[Packet] = @[]
    if router.inbox.hasKey(remote):
      pending = router.inbox[remote]
      router.inbox[remote] = @[]
    result.packets = pending & direct & queued
    result.timedOut = false
  Wire(request: request)

# ---- UDP transport ----

proc udpRequest(sock: Socket; ip: IpAddress; port: Port; data: string;
                want: set[PacketKind]; timeoutMs: int; accept: AcceptProc;
                pump: proc () = nil): ExchangeResult =
  sock.sendTo(ip, port, data)
  let deadline = wallNowMs() + int64(timeoutMs)
  while true:
    if pump != nil: pump()
    let remaining = int(deadline - wallNowMs())
    if remaining <= 0: break
    let slice = min(remaining, 5)
    var fds = TPollfd(fd: cint(sock.getFd), events: POLLIN, revents: 0)
    let ready = posix.poll(addr fds, 1.Tnfds, slice.cint)
    if ready > 0:
      var buf = newString(2048)
      var rip: IpAddress
      var rport: Port
      let n = sock.recvFrom(buf, buf.len, rip, rport)
      if n > 0:
        buf.setLen(n)
        let p = decodePacket(buf)
        if p.isSome:
          result.packets.add p.get
          # Unsolicited area-delta pkState packets can arrive while waiting
          # for a reply; only stop on a packet the caller correlates with its
          # request (`accept`), otherwise keep draining until the deadline.
          if p.get.kind in want and (accept == nil or accept(p.get)):
            result.timedOut = false
            return
  result.timedOut = true

proc newUdpWire*(host: string; port: Port; pump: proc () = nil): Wire =
  let sock = newSocket(Domain.AF_INET, SockType.SOCK_DGRAM,
                       Protocol.IPPROTO_UDP, buffered = false)
  let ip = parseIpAddress(host)
  let request: RequestProc = proc (data: string; want: set[PacketKind];
                                   timeoutMs: int; accept: AcceptProc): ExchangeResult =
    sock.udpRequest(ip, port, data, want, timeoutMs, accept, pump)
  let closer = proc () =
    try: sock.close()
    except CatchableError: discard
  Wire(request: request, close: closer, pump: pump)

# ---- client flow helpers ----

proc exchange(wire: Wire; ctx: var RunCtx; tag: string;
              kind: PacketKind; sid: uint32; seq: var uint32;
              payload: JsonNode; want: set[PacketKind];
              accept: AcceptProc = nil): seq[Packet] =
  inc seq
  let res = wire.request(encodePacket(kind, sid, seq, payload), want,
                         ctx.opts.timeoutMs, accept)
  result = res.packets
  if res.timedOut:
    inc ctx.stats.timeouts
    addFailure(ctx, tag, $kind & ": timeout")

proc connectClient(wire: Wire; ctx: var RunCtx; st: var ClientState;
                   expectResume: bool; allowCreate: bool): bool =
  let tag = st.account & "/" & st.slot
  st.sid = 0
  st.pcId = 0
  st.resumed = false
  st.inWorld = false
  st.sawArea = false

  let r0 = exchange(wire, ctx, tag, pkHello, 0, st.seq,
                    %*{"account": st.account}, {pkChallenge, pkError})
  var chPkt: Packet
  var haveCh = false
  for p in r0:
    if p.kind == pkChallenge:
      chPkt = p
      haveCh = true
    elif p.kind == pkError:
      addFailure(ctx, tag, "hello error: " & jstr(p.payload, "code"))
      return false
  if not haveCh:
    addFailure(ctx, tag, "hello: no challenge")
    return false
  st.sid = chPkt.sessionId
  var ch: Challenge
  try:
    ch = Challenge(sessionId: uint64(st.sid),
      salt: toBytes(base64.decode(chPkt.payload["salt"].getStr)),
      iterations: chPkt.payload["iterations"].getInt,
      serverNonce: toBytes(base64.decode(chPkt.payload["serverNonce"].getStr)))
  except CatchableError as e:
    addFailure(ctx, tag, "challenge decode: " & e.msg)
    return false

  let nonce = randomBytes(32)
  let proof = passwordProof(st.password, st.account, ch, nonce)
  let authPayload = %*{
    "account": st.account,
    "clientNonce": base64.encode(nonce),
    "proof": base64.encode(proof)}
  let r1 = exchange(wire, ctx, tag, pkAuth, st.sid, st.seq, authPayload,
                    {pkAuthResult, pkError})
  var authPk: Packet
  var haveAuth = false
  for p in r1:
    if p.kind == pkAuthResult:
      authPk = p
      haveAuth = true
    elif p.kind == pkError:
      addFailure(ctx, tag, "auth error: " & jstr(p.payload, "code"))
      return false
  if not haveAuth:
    addFailure(ctx, tag, "auth: no result")
    return false
  let authOk = authPk.payload.hasKey("ok") and
               authPk.payload["ok"].kind == JBool and
               authPk.payload["ok"].getBool
  if not authOk:
    addFailure(ctx, tag, "auth rejected: " & jstr(authPk.payload, "reason"))
    return false
  inc ctx.stats.sessions

  let resumed = authPk.payload.hasKey("resumed") and
                authPk.payload["resumed"].kind == JBool and
                authPk.payload["resumed"].getBool
  if resumed:
    st.resumed = true
    inc ctx.stats.resumes
    scanPackets(ctx, st, r1)
    if st.pcId == 0:
      let rp = exchange(wire, ctx, tag, pkPing, st.sid, st.seq,
                        %*{"t": wallNowMs()}, {pkPong, pkError})
      scanPackets(ctx, st, rp)
    if st.pcId == 0:
      addFailure(ctx, tag, "resumed session: no PC state")
      return false
    if not expectResume:
      addFailure(ctx, tag, "unexpected resume")
      return false
    if not st.sawArea:
      addFailure(ctx, tag, "resumed session: no area snapshot")
      return false
    st.inWorld = true
    return true

  # fresh authenticated session: list characters, optionally create, select
  let rl = exchange(wire, ctx, tag, pkListChars, st.sid, st.seq, %*{},
                    {pkChars, pkError})
  var hasSlot = false
  for p in rl:
    if p.kind == pkChars and p.payload.hasKey("slots") and
       p.payload["slots"].kind == JArray:
      for s in p.payload["slots"]:
        if s.kind == JObject and jstr(s, "slot") == st.slot: hasSlot = true
    elif p.kind == pkError:
      addFailure(ctx, tag, "listChars error: " & jstr(p.payload, "code"))
      return false
  if not hasSlot:
    if not allowCreate:
      addFailure(ctx, tag, "no such character slot: " & st.slot)
      return false
    let rc = exchange(wire, ctx, tag, pkCreateChar, st.sid, st.seq,
      %*{"slot": st.slot, "name": st.account & "-" & st.slot},
      {pkCharCreated, pkError})
    for p in rc:
      if p.kind == pkCharCreated:
        inc ctx.stats.creates
      elif p.kind == pkError:
        let code = jstr(p.payload, "code")
        if code != "slot_exists":
          addFailure(ctx, tag, "createChar error: " & code)
          return false
  let re = exchange(wire, ctx, tag, pkSelectChar, st.sid, st.seq,
                    %*{"slot": st.slot}, {pkEnter, pkError})
  var enterPk: Packet
  var haveEnter = false
  for p in re:
    if p.kind == pkEnter:
      enterPk = p
      haveEnter = true
    elif p.kind == pkError:
      addFailure(ctx, tag, "selectChar error: " & jstr(p.payload, "code"))
      return false
  if not haveEnter:
    addFailure(ctx, tag, "enter: no reply")
    return false
  if not enterPk.payload.hasKey("pc") or
     enterPk.payload["pc"].kind != JObject:
    addFailure(ctx, tag, "enter: missing pc")
    return false
  st.pcId = uint32(enterPk.payload["pc"]["id"].getBiggestInt())
  inc ctx.stats.enters
  scanPackets(ctx, st, re)
  if not st.sawArea:
    # area snapshot chunks follow the enter reply; one ping drains them
    let rp = exchange(wire, ctx, tag, pkPing, st.sid, st.seq,
                      %*{"t": wallNowMs()}, {pkPong, pkError})
    scanPackets(ctx, st, rp)
  if not st.sawArea:
    addFailure(ctx, tag, "enter: no area snapshot")
    return false
  st.inWorld = true
  true

proc doPing(wire: Wire; ctx: var RunCtx; st: var ClientState): seq[Packet] =
  let tag = st.account & "/" & st.slot
  result = exchange(wire, ctx, tag, pkPing, st.sid, st.seq,
                    %*{"t": wallNowMs()}, {pkPong, pkError})
  scanPackets(ctx, st, result)

proc doMove(wire: Wire; ctx: var RunCtx; st: var ClientState;
            x, y: float32): bool =
  let tag = st.account & "/" & st.slot
  let pcId = st.pcId
  let accept: AcceptProc = proc (p: Packet): bool =
    p.kind == pkError or
      (p.kind == pkState and p.payload.hasKey("accepted") and
       p.payload["accepted"].kind in {JInt, JFloat} and
       uint32(p.payload["accepted"].getBiggestInt()) == pcId)
  let r = exchange(wire, ctx, tag, pkMove, st.sid, st.seq,
                   %*{"x": float64(x), "y": float64(y)},
                   {pkState, pkError}, accept)
  scanPackets(ctx, st, r)
  for p in r:
    if p.kind == pkState and p.payload.hasKey("accepted") and
       uint32(p.payload["accepted"].getBiggestInt()) == st.pcId:
      inc ctx.stats.moves
      return true
    elif p.kind == pkError:
      addFailure(ctx, tag, "move error: " & jstr(p.payload, "code"))
      return false
  addFailure(ctx, tag, "move: no accepted state reply")
  false

proc doChat(wire: Wire; ctx: var RunCtx; st: var ClientState;
            text: string): bool =
  let tag = st.account & "/" & st.slot
  let accept: AcceptProc = proc (p: Packet): bool =
    p.kind == pkError or
      (p.kind == pkChatMsg and jstr(p.payload, "text") == text)
  let r = exchange(wire, ctx, tag, pkChat, st.sid, st.seq,
                   %*{"text": text}, {pkChatMsg, pkError}, accept)
  scanPackets(ctx, st, r)
  for p in r:
    if p.kind == pkChatMsg and jstr(p.payload, "text") == text:
      inc ctx.stats.chats
      return true
    elif p.kind == pkError:
      addFailure(ctx, tag, "chat error: " & jstr(p.payload, "code"))
      return false
  addFailure(ctx, tag, "chat: no echo for '" & text & "'")
  false

proc closeSession(wire: Wire; ctx: var RunCtx; st: var ClientState): bool =
  let tag = st.account & "/" & st.slot
  let r = exchange(wire, ctx, tag, pkBye, st.sid, st.seq, %*{},
                   {pkByeAck, pkError})
  st.inWorld = false
  st.sid = 0
  for p in r:
    if p.kind == pkByeAck:
      inc ctx.stats.byes
      return true
    elif p.kind == pkError:
      addFailure(ctx, tag, "bye error: " & jstr(p.payload, "code"))
      return false
  addFailure(ctx, tag, "bye: no ack")
  false

# ---- reports ----

proc soakStatsJson*(s: SoakStats): JsonNode =
  %*{
    "cycles": s.cycles, "sessions": s.sessions, "enters": s.enters,
    "resumes": s.resumes, "creates": s.creates, "moves": s.moves,
    "chats": s.chats, "byes": s.byes, "reconnects": s.reconnects,
    "errors": s.errors, "timeouts": s.timeouts, "areaParts": s.areaParts
  }

proc reportJson*(r: SoakReport): JsonNode =
  var failures = newJArray()
  for f in r.failures: failures.add %f
  %*{
    "type": "soak_report",
    "ok": r.ok,
    "elapsedMs": r.elapsedMs,
    "stats": soakStatsJson(r.stats),
    "failures": failures
  }

# ---- co-op phase and cycle soak ----

proc runCoop(wires: seq[Wire]; clients: seq[ClientSpec];
             ctx: var RunCtx): bool =
  let n = clients.len
  var states = newSeq[ClientState](n)
  for i, c in clients:
    states[i] = ClientState(account: c.account, password: c.password,
                            slot: c.slot)
  var live: seq[int] = @[]
  for i in 0 ..< n:
    if connectClient(wires[i], ctx, states[i], expectResume = false,
                     allowCreate = ctx.opts.createSlot):
      live.add i
    else:
      return false
  # chat reaches every other in-world client in the area
  for a in live:
    let text = "coop-" & clients[a].account & "-" & $wallNowMs()
    if not doChat(wires[a], ctx, states[a], text): return false
    for b in live:
      if b == a: continue
      let r = doPing(wires[b], ctx, states[b])
      var got = false
      for p in r:
        if p.kind == pkChatMsg and jstr(p.payload, "text") == text:
          got = true
      if not got:
        addFailure(ctx, clients[b].account,
                   "coop chat from " & clients[a].account & " not delivered")
        return false
  # movement stays accepted with co-op sessions attached
  for a in live:
    if not doMove(wires[a], ctx, states[a], 2.5'f32, 1.5'f32):
      return false
  for a in live:
    if not closeSession(wires[a], ctx, states[a]): return false
  true

proc runCycles(wire: Wire; spec: ClientSpec; ctx: var RunCtx;
               durationMs: int64) =
  var st = ClientState(account: spec.account, password: spec.password,
                       slot: spec.slot)
  let opts = ctx.opts
  let startMs = wallNowMs()
  var cycle = 0
  var prevAbrupt = false
  while true:
    if opts.cycles > 0 and cycle >= opts.cycles: break
    if durationMs > 0 and wallNowMs() - startMs >= durationMs: break
    if not connectClient(wire, ctx, st, expectResume = prevAbrupt,
                         allowCreate = opts.createSlot):
      break
    inc ctx.stats.cycles
    var stepOk = true
    for m in 0 ..< opts.movesPerCycle:
      let x = 2.0'f32 + float32((cycle + m) mod 4)
      let y = 1.5'f32 + float32((cycle + m) mod 3)
      if not doMove(wire, ctx, st, x, y):
        stepOk = false
        break
    if stepOk:
      for c in 0 ..< opts.chatsPerCycle:
        let text = "soak-" & spec.account & "-c" & $cycle & "-" & $c
        if not doChat(wire, ctx, st, text):
          stepOk = false
          break
    if not stepOk:
      break
    inc cycle
    if ctx.progress != nil:
      ctx.progress($(%*{"event": "soak_progress", "account": spec.account,
        "cycle": cycle, "stats": soakStatsJson(ctx.stats)}))
    let isLast = (opts.cycles > 0 and cycle >= opts.cycles) or
                 (durationMs > 0 and wallNowMs() - startMs >= durationMs)
    let dropNow = not isLast and opts.reconnectEvery > 0 and
                  (cycle mod opts.reconnectEvery == 0)
    if dropNow:
      inc ctx.stats.reconnects
      st.inWorld = false
      st.sid = 0
      prevAbrupt = true
    else:
      prevAbrupt = false
      if not closeSession(wire, ctx, st): break
      if not isLast and opts.gapMs > 0:
        sleep(opts.gapMs)

proc runSoak*(opts: SoakOptions; wires: seq[Wire];
              progress: proc (line: string) = nil): SoakReport =
  ## Drives one co-op phase (all clients in world together: cross-client
  ## chat + moves) followed by repeated per-client cycles. `wires` must match
  ## `opts.clients` in length and order; the caller closes/wires are closed
  ## here if a close hook is set.
  let t0 = wallNowMs()
  var ctx = RunCtx(opts: opts, stats: SoakStats(), failures: @[],
                   progress: progress)
  defer:
    for w in wires:
      if w.close != nil:
        try: w.close()
        except CatchableError: discard
  if wires.len != opts.clients.len:
    addFailure(ctx, "soak", "wire count does not match client count")
  elif opts.clients.len == 0:
    addFailure(ctx, "soak", "no clients")
  else:
    # two or more clients run the co-op phase first (all in world together);
    # a single client still exercises connect/enter/move/chat/bye cycles.
    if opts.clients.len == 1 or runCoop(wires, opts.clients, ctx):
      # durationMs is the total wall-clock budget; in-process/CLI cycles run
      # for one client at a time so each client gets an equal share.
      var perClientMs = 0'i64
      if opts.durationMs > 0:
        perClientMs = max(1'i64, opts.durationMs div max(1, opts.clients.len))
      for i, c in opts.clients:
        runCycles(wires[i], c, ctx, perClientMs)
  result.ok = ctx.failures.len == 0
  result.elapsedMs = wallNowMs() - t0
  result.stats = ctx.stats
  result.failures = ctx.failures

proc runInProcessSoak*(gs: GameServer; opts: SoakOptions):
    SoakReport =
  let router = newInProcRouter(gs)
  var wires: seq[Wire] = @[]
  for i in 0 ..< opts.clients.len:
    wires.add newInProcWire(router, "soak-remote-" & $i)
  runSoak(opts, wires)
