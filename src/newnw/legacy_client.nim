## Legacy NWN:EE stock-server client transport (M3.5 WP2).
##
## Drives the stock 8193.37.17 protocol against a real `nwserver`:
## BNK1..BNK4 Noise XX handshake, encrypted envelope, BNCS/BNCR/BNVS/BNVR
## login and framed CNWMessage exchange. Spec: `formats/legacy-protocol.md`.

import std/[net, options, posix, strutils, times]

import ./cdkey
import ./legacy_crypto
import ./legacy_frame
import ./legacy_msg

const
  PinnedBuildNumber* = 8193'u32
  PinnedRevision* = 37'u32
  PinnedPostfix* = 17'u32

type
  LegacyClientError* = object of CatchableError

  LoginResult* = object
    buildNumber*: uint32
    revision*: uint32
    postfix*: uint32
    challenges*: int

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
    lastLogin*: LoginResult

  ProbeResult* = object
    ok*: bool
    login*: LoginResult
    charListMessages*: seq[string]  # CNWMessage bytes received after request

  EnterModuleResult* = object
    ok*: bool
    failError*: uint32
    confirmed*: bool
    moduleInfoSeen*: bool
    waypointRequested*: bool
    areaSeen*: bool
    areaLoadedSent*: bool
    runModuleSent*: bool
    area*: AreaSnapshot
    messages*: int

proc isPinnedServerVersion*(login: LoginResult): bool =
  ## Version-drift guard: the protocol mapping is pinned to build 8193
  ## revision 37 (postfix 17); other builds/revisions may drift.
  login.buildNumber == PinnedBuildNumber and login.revision == PinnedRevision

proc versionString*(login: LoginResult): string =
  "build=" & $login.buildNumber & " rev=" & $login.revision &
  " postfix=" & $login.postfix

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
            timeoutMs = 3000;
            connectType = ConnectTypePlayer): LoginResult =
  ## BNCS -> BNCR (3 challenges) -> BNVS -> BNVR. DM logins pass
  ## ConnectTypeGamemaster (the server skips master key-auth for them).
  if not c.handshaken:
    raise newException(LegacyClientError, "handshake required before login")
  if name.len > 255 or publicKey.len > 255:
    raise newException(LegacyClientError, "name/public key too long")
  c.loggedIn = false
  let bncs = buildBncsMessage(name, publicKey, c.localPort, connectType)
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
  let loginResult = LoginResult(buildNumber: vr.build, revision: vr.revision,
                                postfix: vr.postfix,
                                challenges: cr.challenges.len)
  if not isPinnedServerVersion(loginResult):
    raise newException(LegacyClientError,
      "unsupported server version " & versionString(loginResult) &
      " (pinned build=" & $PinnedBuildNumber & " rev=" & $PinnedRevision &
      "); protocol mapping may have drifted")
  c.loggedIn = true
  result = loginResult
  c.lastLogin = result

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
    let frames = parseFrames(pt.get)
    if frames.len == 0: continue    # non-frame envelope traffic (ignore)
    let frame = frames[0]
    if frame.kind == FrameTypeData:
      let msgs = c.receiver.receiveDatagram(frames)
      c.sendAck()
      result.add msgs
    elif frame.kind == FrameTypeAck:
      discard
    elif frame.kind == FrameTypeNak:
      discard

proc readCdKeyFile*(path: string): tuple[privateKey, publicKey: string] =
  ## First enabled valid YourKey entry from cdkey.ini.
  let parsed = parseCdKeyIni(readFile(path))
  for e in parsed.entries:
    if e.enabled and e.valid and e.slot.toLowerAscii == "yourkey":
      return (e.key, e.publicPart)
  raise newException(LegacyClientError, "no valid enabled YourKey in " & path)

proc loginWithCdKey*(c: var LegacyClient; name, password, cdkeyIniPath: string;
                     timeoutMs = 3000): LoginResult =
  let (privKey, pubKey) = readCdKeyFile(cdkeyIniPath)
  c.login(name, privKey, pubKey, password, timeoutMs)

proc connectLogin*(host: string; port: int; name, password,
                   cdkeyIniPath: string; timeoutMs = 3000;
                   bindPort = 0): LegacyClient =
  ## Opens the UDP client, runs the BNK handshake and BNCS..BNVR login,
  ## returning a live client ready for framed gameplay messages.
  result = openLegacyClient(host, port, bindPort)
  if not result.handshake(timeoutMs):
    result.close()
    raise newException(LegacyClientError, "BNK handshake failed")
  try:
    discard result.loginWithCdKey(name, password, cdkeyIniPath, timeoutMs)
  except CatchableError:
    result.close()
    raise

proc probeStockServer*(host: string; port: int; name, password: string;
                       cdkeyIniPath: string; timeoutMs = 3000;
                       requestCharList = true): ProbeResult =
  ## Full live probe: handshake, login, optional character-list request +
  ## response drain. Throws LegacyClientError on transport/login failure.
  var c = connectLogin(host, port, name, password, cdkeyIniPath, timeoutMs)
  defer: c.close()
  let loginRes = c.lastLogin
  result.login = loginRes
  if requestCharList:
    # CNW empty tag requestServerCharacterList: 0x70 0x11 0x01.
    c.sendMessage(emptyMessage(DirClientToServer, MajorCharList, 0x01))
    result.charListMessages = c.pumpFrames(max(timeoutMs, 1200))
  result.ok = true

proc requestCharacterList*(c: var LegacyClient;
                           timeoutMs = 1500): CharListResponse =
  ## Sends RequestServerCharacterList (0x70 0x11 0x01) and parses the
  ## CharList response message (0x50 0x11 0x02).
  c.sendMessage(emptyMessage(DirClientToServer, MajorCharList, 0x01))
  let deadline = wallMs() + int64(timeoutMs)
  while wallMs() < deadline:
    let msgs = c.pumpFrames(200)
    for m in msgs:
      if m.len >= 3 and byte(m[0].ord) == DirServerToClient and
          byte(m[1].ord) == MajorCharList and byte(m[2].ord) == 0x02:
        return parseCharListResponse(m)
  raise newException(LegacyClientError, "no character-list response")

proc enterModule*(c: var LegacyClient; resref: string;
                  timeoutMs = 5000): EnterModuleResult =
  ## Drives the character-select and enter-module handshake: sends
  ## LoginServerCharacter, answers Login_GetWaypoint with an empty
  ## waypoint response, sends Module_Loaded, parses Area_ClientArea,
  ## then sends Area_Loaded and Module_RunModule.
  c.sendMessage(loginServerCharacter(resref, 0))
  let deadline = wallMs() + int64(timeoutMs)
  var sentSetup = false
  while wallMs() < deadline:
    let msgs = c.pumpFrames(200)
    for m in msgs:
      inc result.messages
      if m.len < 3 or byte(m[0].ord) != DirServerToClient: continue
      let major = byte(m[1].ord)
      let minor = byte(m[2].ord)
      if major == MajorLogin and minor == 0x12:
        let fail = parseLoginServer(m)
        result.failError = fail.errorCode
        result.ok = false
        return
      if major == MajorLogin and minor == 0x05:
        result.confirmed = true
      elif major == MajorModule and minor == 0x01:
        result.moduleInfoSeen = true
      elif major == MajorLogin and minor == 0x0C:
        result.waypointRequested = true
      elif major == MajorArea and minor == 0x01:
        result.area = parseAreaClientArea(m)
        result.areaSeen = true
        if not result.areaLoadedSent:
          c.sendMessage(areaLoaded())
          result.areaLoadedSent = true
          c.sendMessage(runModule())
          result.runModuleSent = true
      if not sentSetup and result.confirmed and result.moduleInfoSeen:
        # Login_Confirm + Module_Info received: acknowledge the waypoint
        # query and tell the server the client module is loaded.
        c.sendMessage(loginWaypointResponse(""))
        c.sendMessage(moduleLoaded())
        sentSetup = true
    if result.areaSeen:
      result.ok = true
      return
  result.ok = result.areaSeen
