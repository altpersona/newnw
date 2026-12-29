## Legacy NWN:EE transport crypto and login messages (M3.5 WP2).
##
## Binds the vendored LibHydrogen pinned to commit 471b749 (2019-01-23, the
## variant in stock `nwserver`/`nwmain` 8193.37.17): Noise XX handshake
## (BNK1..BNK4), `0x49`+conn-id secretbox envelope, platform identifier and
## the BNCS/BNCR/BNVS/BNVR login fields. See `formats/legacy-protocol.md`.

import std/[options, strutils]
import checksums/md5

import ../../vendor/libhydrogen/hydrogen_shim

const
  KxPacket1Len* = 32
  KxPacket2Len* = 80
  KxPacket3Len* = 48
  KxStateLen* = 160
  KxKeypairLen* = 64
  KxSessionLen* = 64
  KxPublicKeyLen* = 32

  EnvelopeTag* = 0x49'u8
  SecretboxOverhead* = 36

  DefaultPlatformId* = 0x0b'u8      # Linux (CAppManager::GetPlatformId)
  ConnectTypePlayer* = 0x10'u8
  ConnectTypeGamemaster* = 0x20'u8
  ConnectTypeServerAdmin* = 0x40'u8

  StockBuildNumber* = 8193'u32
  StockBuildRevision* = 37'u32
  StockBuildPostfix* = 17'u32
  StockGitCommit* = "26c6e573"

  CtxPlayer* = "player\0\0"
  CtxPlatformId* = "pisd\0\0\0\0"

type
  LegacyCryptoError* = object of CatchableError

  KxClient* = object
    state*: array[KxStateLen, byte]
    staticKp*: array[KxKeypairLen, byte]
    sessionKp*: array[KxSessionLen, byte]
    peerStaticPk*: array[KxPublicKeyLen, byte]
    connId*: array[4, byte]
    connected*: bool

  BncrReply* = object
    ok*: bool
    errorCode*: byte
    port*: uint16
    marker*: byte               # 0x50 success, 0x56 alternate success, 0x52 fail
    challenges*: seq[string]

  BnvrReply* = object
    ok*: bool
    errorCode*: uint32
    build*: uint32
    revision*: uint32
    postfix*: uint32

proc ensureHydro() =
  once:
    discard hydro_init()

proc ptrOf(data: openArray[byte]): pointer =
  if data.len == 0: nil
  else: unsafeAddr data[0]

proc bytesOf(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i in 0 ..< s.len: result[i] = byte(s[i].ord)

proc strOf(data: openArray[byte]): string =
  result = newString(data.len)
  for i in 0 ..< data.len: result[i] = char(data[i])

# ---------------------------------------------------------------------------
# KX handshake (BNK1..BNK4 payloads, tags added by the transport)

proc startKx*(): tuple[kx: KxClient, packet1: array[KxPacket1Len, byte]] =
  ## Fresh ephemeral static keypair + XX packet 1 (32 bytes).
  ensureHydro()
  var kx: KxClient
  hydro_kx_keygen(addr kx.staticKp[0])
  let rc = hydro_kx_xx_1(addr kx.state[0], addr result.packet1[0], nil)
  if rc != 0:
    raise newException(LegacyCryptoError, "hydro_kx_xx_1 failed: " & $rc)
  result.kx = kx

proc completeKx*(kx: var KxClient;
                 packet2: openArray[byte]): array[KxPacket3Len, byte] =
  ## Consume server BNK2 payload (80 bytes), produce BNK3 packet (48 bytes)
  ## and derive the session rx/tx keys (`sessionKp[0..31]` rx, `[32..63]` tx).
  if packet2.len != KxPacket2Len:
    raise newException(LegacyCryptoError,
      "BNK2 payload length " & $packet2.len & ", expected " & $KxPacket2Len)
  let rc = hydro_kx_xx_3(addr kx.state[0], addr kx.sessionKp[0],
                         addr result[0], addr kx.peerStaticPk[0],
                         unsafeAddr packet2[0], nil, addr kx.staticKp[0])
  if rc != 0:
    raise newException(LegacyCryptoError, "hydro_kx_xx_3 failed: " & $rc)
  kx.connected = true

proc setConnId*(kx: var KxClient; connId: openArray[byte]) =
  if connId.len != 4:
    raise newException(LegacyCryptoError, "BNK4 conn id must be 4 bytes")
  for i in 0 ..< 4: kx.connId[i] = connId[i]

proc rxKey(kx: KxClient): seq[byte] =
  result = newSeq[byte](32)
  for i in 0 ..< 32: result[i] = kx.sessionKp[i]

proc txKey(kx: KxClient): seq[byte] =
  result = newSeq[byte](32)
  for i in 0 ..< 32: result[i] = kx.sessionKp[32 + i]

# ---------------------------------------------------------------------------
# Encrypted envelope: 0x49 + conn id (4) + secretbox(msg_id=0, ctx="player")

proc sealEnvelope*(kx: KxClient; plain: string): string =
  let key = kx.txKey()
  var pb = bytesOf(plain)
  result = newString(1 + 4 + plain.len + SecretboxOverhead)
  result[0] = char(EnvelopeTag)
  for i in 0 ..< 4: result[1 + i] = char(kx.connId[i])
  let rc = hydro_secretbox_encrypt(addr result[5], ptrOf(pb),
                                   csize_t(plain.len), 0'u64,
                                   cstring(CtxPlayer), addr key[0])
  if rc != 0:
    raise newException(LegacyCryptoError, "secretbox encrypt failed: " & $rc)

proc openEnvelope*(kx: KxClient; packet: string): Option[string] =
  ## None when the packet is not for this connection, too short, or fails
  ## authentication.
  if packet.len < 5 + SecretboxOverhead: return none(string)
  if byte(packet[0].ord) != EnvelopeTag: return none(string)
  for i in 0 ..< 4:
    if byte(packet[1 + i].ord) != kx.connId[i]: return none(string)
  let ctLen = packet.len - 5
  let key = kx.rxKey()
  let outLen = ctLen - SecretboxOverhead
  var plain = newSeq[byte](max(outLen, 1))
  let rc = hydro_secretbox_decrypt(addr plain[0], unsafeAddr packet[5],
                                   csize_t(ctLen), 0'u64,
                                   cstring(CtxPlayer), addr key[0])
  if rc != 0: return none(string)
  if outLen == 0: return some("")
  some(strOf(plain.toOpenArray(0, outLen - 1)))

# ---------------------------------------------------------------------------
# Platform-specific identifier ("pisd" secretbox with an all-zero key)

proc platformIdentifier*(platformId = DefaultPlatformId): string =
  ## Stock `CConnectionLib::GetPlatformSpecificIdentifier`: secretbox of an
  ## empty message with msg_id = platform id, context "pisd", key = 32 zero
  ## bytes, hex-encoded (72 chars). The 20-byte header is random per call.
  ensureHydro()
  var key: array[32, byte]
  var ct: array[SecretboxOverhead, byte]
  let rc = hydro_secretbox_encrypt(addr ct[0], nil, csize_t(0),
                                   uint64(platformId),
                                   cstring(CtxPlatformId), addr key[0])
  if rc != 0:
    raise newException(LegacyCryptoError, "platform secretbox failed: " & $rc)
  result = ""
  const hexChars = "0123456789abcdef"
  for b in ct:
    result.add hexChars[int(b shr 4)]
    result.add hexChars[int(b and 0x0f)]

proc verifyPlatformIdentifier*(ident: string;
                               platformId = DefaultPlatformId): bool =
  ## Matches `CConnectionLib::ValidatePlatformSpec`: hex decode and decrypt
  ## with the zero key / "pisd" context / platform id msg_id.
  if ident.len < 36 or (ident.len mod 2) != 0: return false
  var ct = newSeq[byte](ident.len div 2)
  for i in 0 ..< ct.len:
    let hi = ident[2 * i].toLowerAscii
    let lo = ident[2 * i + 1].toLowerAscii
    if hi notin HexDigits or lo notin HexDigits: return false
    ct[i] = byte(parseHexInt($hi & $lo))
  if ct.len < SecretboxOverhead: return false
  var key: array[32, byte]
  var plain: array[1, byte]
  hydro_secretbox_decrypt(addr plain[0], addr ct[0], csize_t(ct.len),
                          uint64(platformId), cstring(CtxPlatformId),
                          addr key[0]) == 0

# ---------------------------------------------------------------------------
# Login messages (BNCS / BNCR / BNVS / BNVR)

proc putLe16(dest: var string; pos: int; v: uint16) =
  dest[pos] = char(v and 0xFF)
  dest[pos + 1] = char((v shr 8) and 0xFF)

proc putLe32(dest: var string; pos: int; v: uint32) =
  for i in 0 ..< 4:
    dest[pos + i] = char((v shr (8 * i)) and 0xFF)

proc lp(s: string): string =
  result.add char(s.len)
  result.add s

proc buildBncsMessage*(name, publicCdKey: string; localUdpPort: uint16;
                       connectType = ConnectTypePlayer;
                       buildNumber = StockBuildNumber;
                       revision = StockBuildRevision;
                       gitCommit = StockGitCommit;
                       buildPostfix = StockBuildPostfix;
                       platformId = DefaultPlatformId;
                       clientSessionId = 0'u32;
                       thirdString = "";
                       platformIdentifierOverride = ""): string =
  ## Exact 129-byte player BNCS layout from `SendBNCSMessage`:
  ## "BNCS", source UDP port LE16, connect type, build number LE32,
  ## constant word 3, byte 0, client/session id LE32, name, public CD key,
  ## third string (empty for players), platform id, platform identifier,
  ## revision LE32, git commit string, build postfix LE32.
  ## The old spike misread the identifier's 0x48 length byte as a literal
  ## 'H'; the real "blob" is the 72-hex-char platform identifier above.
  let platId = if platformIdentifierOverride.len > 0:
                 platformIdentifierOverride
               else: platformIdentifier(platformId)
  result = "BNCS"
  result.add newString(2)  # placeholder port
  result.putLe16(4, localUdpPort)
  result.add char(connectType)
  let buildPos = result.len
  result.add newString(4)
  result.putLe32(buildPos, buildNumber)
  result.add "\x03\x00"
  result.add "\x00"
  let sidPos = result.len
  result.add newString(4)
  result.putLe32(sidPos, clientSessionId)
  result.add lp(name)
  result.add lp(publicCdKey)
  result.add lp(thirdString)
  result.add char(platformId)
  result.add lp(platId)
  let revPos = result.len
  result.add newString(4)
  result.putLe32(revPos, revision)
  result.add lp(gitCommit)
  let postPos = result.len
  result.add newString(4)
  result.putLe32(postPos, buildPostfix)

proc parseBncr*(msg: string): BncrReply =
  ## Parses BNCR: "BNCR" + port LE16 + marker byte.
  ## 0x52 is a failure followed by one error byte. 0x50 (3 challenges) and
  ## 0x56 (2 challenges, server without a player password) carry
  ## length-prefixed 32-hex challenge strings.
  if msg.len < 7 or msg[0 .. 3] != "BNCR":
    return BncrReply(ok: false, errorCode: 0xff, marker: 0)
  result.port = uint16(msg[4].ord) or (uint16(msg[5].ord) shl 8)
  result.marker = byte(msg[6].ord)
  if result.marker == 0x52:
    result.ok = false
    if msg.len >= 8: result.errorCode = byte(msg[7].ord)
    return
  result.ok = true
  var off = 7
  while off < msg.len:
    let n = byte(msg[off].ord).int
    inc off
    if off + n > msg.len: break
    result.challenges.add msg[off ..< off + n]
    off += n

proc buildBnvsMessage*(privateKey, publicCdKey, password: string;
                       challenges: seq[string]): string =
  ## "BNVS" + 0x50 + 0x01 + field1 + field2 + field3.
  ## field1 = public key (8) + MD5(private key + challenge[1])
  ## field2 = MD5(private key + challenge[2])
  ## field3 = MD5(player password + challenge[0])
  if challenges.len < 3:
    raise newException(LegacyCryptoError,
      "BNVS needs 3 challenges, got " & $challenges.len)
  let f1 = publicCdKey & getMD5(privateKey & challenges[1])
  let f2 = getMD5(privateKey & challenges[2])
  let f3 = getMD5(password & challenges[0])
  result = "BNVS"
  result.add "\x50\x01"
  result.add lp(f1)
  result.add lp(f2)
  result.add lp(f3)

proc parseBnvr*(msg: string): BnvrReply =
  ## BNVR success: "BNVR" + 'A' + session id LE32 + build LE32 + revision
  ## LE32 + postfix LE32 (21 bytes). Failure: "BNVR" + 'R' + error code.
  if msg.len < 5 or msg[0 .. 3] != "BNVR":
    return BnvrReply(ok: false, errorCode: 0xff)
  if msg[4] == 'R':
    result.errorCode = if msg.len >= 6: uint32(msg[5].ord) else: 0xff'u32
    return
  if msg[4] != 'A' or msg.len < 21:
    result.errorCode = 0xff
    return
  result.ok = true
  result.build = uint32(msg[9].ord) or (uint32(msg[10].ord) shl 8) or
                 (uint32(msg[11].ord) shl 16) or (uint32(msg[12].ord) shl 24)
  result.revision = uint32(msg[13].ord) or (uint32(msg[14].ord) shl 8) or
                    (uint32(msg[15].ord) shl 16) or
                    (uint32(msg[16].ord) shl 24)
  result.postfix = uint32(msg[17].ord) or (uint32(msg[18].ord) shl 8) or
                   (uint32(msg[19].ord) shl 16) or
                   (uint32(msg[20].ord) shl 24)
