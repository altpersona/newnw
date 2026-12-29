## newnw's own UDP control protocol (M3.1). Spec: formats/net-protocol.md.
## One datagram = one packet: 18-byte binary header + JSON object payload.

import std/[json, options]

const
  ProtoMagic* = "NNWP"
  ProtoVersion* = 1
  HeaderSize* = 18
  MaxDatagram* = 1200
  MaxPayload* = MaxDatagram - HeaderSize
  FlagReply* = 0x0001'u16

type
  PacketKind* = enum
    pkHello = 1        # client -> server
    pkChallenge = 2    # server -> client
    pkAuth = 3         # client -> server
    pkAuthResult = 4   # server -> client
    pkPing = 5         # client -> server
    pkPong = 6         # server -> client
    pkListChars = 7    # client -> server
    pkChars = 8        # server -> client
    pkSelectChar = 9   # client -> server
    pkEnter = 10       # server -> client
    pkBye = 11         # client -> server
    pkByeAck = 12      # server -> client
    pkError = 13       # server -> client
    # M3.2 world traffic (valid only on an in-world session)
    pkMove = 14        # client -> server: destination in the PC's area
    pkState = 15       # server -> client: dynamic object state/deltas
    pkChat = 16        # client -> server: say
    pkChatMsg = 17     # server -> client: chat/script line
    pkDm = 18          # client -> server: DM command (dm/admin role)
    pkDmResult = 19    # server -> client: DM command result
    pkArea = 20        # server -> client: area snapshot chunk
    pkCreateChar = 21  # client -> server: create a vault character
    pkCharCreated = 22 # server -> client: character created

  Packet* = object
    kind*: PacketKind
    flags*: uint16
    sessionId*: uint32
    seq*: uint32
    payload*: JsonNode

proc kindFromOrd(o: int): Option[PacketKind] =
  for k in PacketKind:
    if ord(k) == o: return some(k)
  none(PacketKind)

proc putLe16(dest: var string; pos: int; v: uint16) =
  dest[pos] = chr(v and 0xFF)
  dest[pos + 1] = chr((v shr 8) and 0xFF)

proc putLe32(dest: var string; pos: int; v: uint32) =
  for i in 0 ..< 4:
    dest[pos + i] = chr((v shr (8 * i)) and 0xFF)

proc getLe16(s: string; pos: int): uint16 =
  uint16(s[pos].ord) or (uint16(s[pos + 1].ord) shl 8)

proc getLe32(s: string; pos: int): uint32 =
  for i in 0 ..< 4:
    result = result or (uint32(s[pos + i].ord) shl (8 * i))

proc encodePacket*(kind: PacketKind; sessionId, seq: uint32;
                   payload: JsonNode; flags = 0'u16): string =
  ## Serializes one datagram. Raises ValueError when the payload is too big.
  let body = if payload == nil: "{}" else: $payload
  if body.len > MaxPayload:
    raise newException(ValueError,
      "payload of " & $body.len & " bytes exceeds " & $MaxPayload)
  result = newString(HeaderSize)
  result[0] = ProtoMagic[0]
  result[1] = ProtoMagic[1]
  result[2] = ProtoMagic[2]
  result[3] = ProtoMagic[3]
  result[4] = chr(ProtoVersion)
  result[5] = chr(ord(kind))
  result.putLe16(6, flags)
  result.putLe32(8, sessionId)
  result.putLe32(12, seq)
  result.putLe16(16, uint16(body.len))
  result.add body

proc decodePacket*(data: string): Option[Packet] =
  ## None for anything malformed: wrong magic/version/kind, truncated header,
  ## length mismatch, oversized payload or non-object payload JSON.
  if data.len < HeaderSize: return none(Packet)
  if data[0 .. 3] != ProtoMagic: return none(Packet)
  if data[4].ord != ProtoVersion: return none(Packet)
  let kind = kindFromOrd(data[5].ord)
  if kind.isNone: return none(Packet)
  let flags = data.getLe16(6)
  let sessionId = data.getLe32(8)
  let seq = data.getLe32(12)
  let payloadLen = int(data.getLe16(16))
  if payloadLen > MaxPayload or data.len != HeaderSize + payloadLen:
    return none(Packet)
  var payload: JsonNode
  try:
    payload = parseJson(data[HeaderSize ..< data.len])
  except CatchableError:
    return none(Packet)
  if payload.kind != JObject: return none(Packet)
  some(Packet(kind: kind.get, flags: flags, sessionId: sessionId, seq: seq,
              payload: payload))
