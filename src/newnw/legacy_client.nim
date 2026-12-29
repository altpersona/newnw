## Legacy NWN:EE stock-server client transport (M3.5 WP2).
##
## Drives the stock 8193.37.17 protocol against a real `nwserver`:
## BNK1..BNK4 Noise XX handshake, encrypted envelope, BNCS/BNCR/BNVS/BNVR
## login and framed CNWMessage exchange. Spec: `formats/legacy-protocol.md`.

import std/[net, options, posix, strutils, times]

import ./cdkey
import ./legacy_crypto
import ./legacy_frame

type
  LegacyClientError* = object of CatchableError

  LegacyClient* = object
    sock*: Socket
    target*: IpAddress
    targetPort*: Port
    kx*: KxClient
    sender*: FrameSender
    receiver*: FrameReceiver
    localPort*: uint16
    handshaken*: bool
    loggedIn*: bool

  LoginResult* = object
    buildNumber*: uint32
    revision*: uint32
    postfix*: uint32
    challenges*: int

  ProbeResult* = object
    ok*: bool
    login*: LoginResult
    charListMessages*: seq[string]  # CNWMessage bytes received after request

proc wallMs(): int64 =
  int64(epochTime() * 1000.0)

proc sendDatagram(c: LegacyClient; data: string) =
  c.sock.sendTo(c.target, c.targetPort, data)

proc recvDatagram(c: LegacyClient; timeoutMs: int): Option[string] =
  let deadline = wallMs() + int64(timeoutMs)
  while true:
    let remaining = int(deadline - wallMs())
    if remaining <= 0: return none(string)
    var fds = TPollfd(fd: cint(c.sock.getFd), events: POLLIN, revents: 0)
    let ready = posix.poll(addr fds, 1.Tnfds, remaining.cint)
    if ready > 0:
      var buf = newString(65535)
      var rip: IpAddress
      var rport: Port
      let n = c.sock.recvFrom(buf, buf.len, rip, rport)
      if n > 0:
        buf.setLen(n)
        return some(buf)

proc openLegacyClient*(host: string; port: int;
                       bindPort = 0): LegacyClient =
  result.sock = newSocket(Domain.AF_INET, SockType.SOCK_DGRAM,
                          Protocol.IPPROTO_UDP, buffered = false)
  result.sock.bindAddr(Port(bindPort))
  let (_, lport) = result.sock.getLocalAddr()
  result.localPort = uint16(lport.int)
  result.target = parseIpAddress(host)
  result.targetPort = Port(port)
  result.handshaken = false
  result.loggedIn = false

proc close*(c: LegacyClient) =
  try: c.sock.close()
  except CatchableError: discard

proc recvEnvelope(c: LegacyClient; timeoutMs: int): Option[string] =
  let deadline = wallMs() + int64(timeoutMs)
  while true:
    let remaining = max(1, int(deadline - wallMs()))
    let d = c.recvDatagram(remaining)
    if d.isNone: return none(string)
    let opened = c.kx.openEnvelope(d.get)
    if opened.isSome: return opened

proc handshake*(c: var LegacyClient; timeoutMs = 3000): bool =
  ## BNK1 -> BNK2 -> BNK3 -> BNK4; derives session keys + connection id.
  var (kx, pkt1) = startKx()
  c.kx = kx
  var sent = "BNK1"
  for b in pkt1: sent.add char(b)
  c.sendDatagram(sent)

  let d2 = c.recvDatagram(timeoutMs)
  if d2.isNone or d2.get.len != 4 + KxPacket2Len or
      d2.get[0 .. 3] != "BNK2":
    return false
  let p3 = c.kx.completeKx(d2.get.toOpenArrayByte(4, d2.get.len - 1))
  var sent3 = "BNK3"
  for b in p3: sent3.add char(b)
  c.sendDatagram(sent3)

  let d4 = c.recvDatagram(timeoutMs)
  if d4.isNone or d4.get.len != 4 + 4 or d4.get[0 .. 3] != "BNK4":
    return false
  c.kx.setConnId(d4.get.toOpenArrayByte(4, 7))
  c.handshaken = true
  c.sender = initFrameSender()
  c.receiver = initFrameReceiver()
  true

proc login*(c: var LegacyClient; name, privateKey, publicKey, password: string;
            timeoutMs = 3000): LoginResult =
  ## BNCS -> BNCR (3 challenges) -> BNVS -> BNVR.
  if not c.handshaken:
    raise newException(LegacyClientError, "handshake required before login")
  if name.len > 255 or publicKey.len > 255:
    raise newException(LegacyClientError, "name/public key too long")
  c.loggedIn = false
  let bncs = buildBncsMessage(name, publicKey, c.localPort)
  c.sendDatagram(c.kx.sealEnvelope(bncs))

  var bncr: Option[string] = none(string)
  let deadline = wallMs() + int64(timeoutMs)
  while wallMs() < deadline:
    let pt = c.recvEnvelope(max(1, int(deadline - wallMs())))
    if pt.isNone: break
    if pt.get.len >= 4 and pt.get[0 .. 3] == "BNCR":
      bncr = pt
      break
  if bncr.isNone:
    raise newException(LegacyClientError, "no BNCR response")
  let cr = parseBncr(bncr.get)
  if not cr.ok:
    raise newException(LegacyClientError,
      "BNCS rejected: BNCR marker 0x" & toHex(cr.marker) &
      " err " & $cr.errorCode)
  if cr.marker != 0x50 or cr.challenges.len < 3:
    raise newException(LegacyClientError,
      "BNCR marker 0x" & toHex(cr.marker) & " with " &
      $cr.challenges.len & " challenges (server needs a player password)")

  let bnvs = buildBnvsMessage(privateKey, publicKey, password, cr.challenges)
  c.sendDatagram(c.kx.sealEnvelope(bnvs))
  var bnvr: Option[string] = none(string)
  let deadline2 = wallMs() + int64(timeoutMs)
  while wallMs() < deadline2:
    let pt = c.recvEnvelope(max(1, int(deadline2 - wallMs())))
    if pt.isNone: break
    if pt.get.len >= 4 and pt.get[0 .. 3] == "BNVR":
      bnvr = pt
      break
  if bnvr.isNone:
    raise newException(LegacyClientError, "no BNVR response")
  let vr = parseBnvr(bnvr.get)
  if not vr.ok:
    raise newException(LegacyClientError,
      "BNVS rejected: BNVR error " & $vr.errorCode)
  c.loggedIn = true
  result = LoginResult(buildNumber: vr.build, revision: vr.revision,
                       postfix: vr.postfix, challenges: cr.challenges.len)

proc sendMessage*(c: var LegacyClient; cnw: string; compress = false) =
  ## Frames + encrypts one CNWMessage and sends it.
  let ack = c.receiver.lastAcked()
  let frames = c.sender.buildMessageFrames(ack, cnw, compress)
  for f in frames:
    c.sendDatagram(c.kx.sealEnvelope(f))

proc sendAck(c: var LegacyClient) =
  let ack = c.kx.sealEnvelope(encodeAckFrame(c.sender.sendSeq,
                                            c.receiver.lastAcked()))
  c.sendDatagram(ack)

proc pumpFrames*(c: var LegacyClient; timeoutMs: int): seq[string] =
  ## Reads for `timeoutMs`, acknowledges DATA frames and returns complete
  ## decompressed CNWMessage payloads.
  result = @[]
  let deadline = wallMs() + int64(timeoutMs)
  while wallMs() < deadline:
    let pt = c.recvEnvelope(max(1, int(deadline - wallMs())))
    if pt.isNone: break
    let fr = parseFrame(pt.get)
    if fr.isNone: continue          # non-frame envelope traffic (ignore)
    let frame = fr.get
    if frame.kind == FrameTypeData:
      let msgs = c.receiver.receiveFrame(frame)
      c.sendAck()
      result.add msgs
    elif frame.kind == FrameTypeAck:
      discard
    elif frame.kind == FrameTypeNak:
      discard

proc readCdKeyFile(path: string): tuple[privateKey, publicKey: string] =
  ## First enabled valid YourKey entry from cdkey.ini.
  let parsed = parseCdKeyIni(readFile(path))
  for e in parsed.entries:
    if e.enabled and e.valid and e.slot.toLowerAscii == "yourkey":
      return (e.key, e.publicPart)
  raise newException(LegacyClientError, "no valid enabled YourKey in " & path)

proc probeStockServer*(host: string; port: int; name, password: string;
                       cdkeyIniPath: string; timeoutMs = 3000;
                       requestCharList = true): ProbeResult =
  ## Full live probe: handshake, login, optional character-list request +
  ## response drain. Throws LegacyClientError on transport/login failure.
  let (privKey, pubKey) = readCdKeyFile(cdkeyIniPath)
  var c = openLegacyClient(host, port)
  defer: c.close()
  if not c.handshake(timeoutMs):
    raise newException(LegacyClientError, "BNK handshake failed")
  result.login = c.login(name, privKey, pubKey, password, timeoutMs)
  if requestCharList:
    # CNW empty tag requestServerCharacterList: 0x70 0x11 0x01.
    let request = "\x70\x11\x01"
    c.sendMessage(request)
    result.charListMessages = c.pumpFrames(max(timeoutMs, 1200))
  result.ok = true
