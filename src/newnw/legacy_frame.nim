## Legacy NWN:EE frame layer (M3.5 WP2).
##
## A decrypted UDP payload is a frame: 12-byte header + payload, at most
## 960 bytes total (948 payload). A CNWMessage travels in one frame when it
## fits; larger messages are split into fragments (each its own frame, same
## 12-byte header), with the fragment count in bytes 8-9 of the first
## fragment. Payloads flagged 0x04 are compressed: 4-byte LE uncompressed
## length followed by a zlib stream. Spec: `formats/legacy-protocol.md`.

import std/[options, strutils]

{.passL: "-lz".}
proc zCompress2(dest: pointer; destLen: ptr culong; source: pointer;
                sourceLen: culong; level: cint): cint
  {.importc: "compress2", header: "<zlib.h>".}
proc zUncompress(dest: pointer; destLen: ptr culong; source: pointer;
                 sourceLen: culong): cint
  {.importc: "uncompress", header: "<zlib.h>".}

const
  FrameHeaderLen* = 12
  MaxMessageLength* = 960
  MaxFramePayload* = MaxMessageLength - FrameHeaderLen  # 948
  MaxDecompressed* = 0x1400000                           # engine cap
  CompressionThreshold* = 128
  CompressionLevel* = 7
  FrameMagic* = 0x4d'u8
  FrameTypeData* = 0'u8
  FrameTypeAck* = 1'u8
  FrameTypeNak* = 2'u8
  FlagNetCompressed* = 0x04'u8
  FlagSingleRecipient* = 0x01'u8
  FlagReserved* = 0x02'u8
  FlagNormalPriority* = 0x08'u8
  InitialAck* = 0xffff'u16

type
  LegacyFrameError* = object of CatchableError

  Frame* = object
    seq*: uint16
    ack*: uint16
    kind*: byte          # 0 DATA, 1 ACK, 2 NAK
    rawFlags*: byte      # header byte 7 (type bits + low flag nibble)
    fragmentCount*: uint16
    lengthField*: uint16
    payload*: string

  FrameSender* = object
    sendSeq*: uint16

  FrameReceiver* = object
    nextSeq*: uint16
    expectedFragments*: uint16
    firstFlags*: byte
    fragments*: seq[string]

let crcTable = block:
  var t: array[256, uint32]
  for i in 0'u32 .. 255'u32:
    var c = i
    for _ in 0 ..< 8:
      c = (c shr 1) xor (if (c and 1) != 0: 0xEDB88320'u32 else: 0'u32)
    t[i] = c
  t

proc rawCrc32*(data: openArray[byte]): uint32 =
  ## Raw CRC-32 (reflected poly 0xEDB88320, init 0, no final xor) — the
  ## engine's CNetLayerInternal::CRCEncodeFrame basis.
  for b in data:
    result = crcTable[(result xor uint32(b)) and 0xFF'u32] xor (result shr 8)

proc frameCrc*(frame: openArray[byte]): uint16 =
  if frame.len <= 3: return 0
  uint16(rawCrc32(frame.toOpenArray(3, frame.len - 1)) and 0xFFFF'u32)

proc getLe32(s: string; pos: int): uint32 =
  for i in 0 ..< 4:
    result = result or (uint32(s[pos + i].ord) shl (8 * i))

proc putBe16(dest: var string; pos: int; v: uint16) =
  dest[pos] = char((v shr 8) and 0xFF)
  dest[pos + 1] = char(v and 0xFF)

proc getBe16(s: string; pos: int): uint16 =
  (uint16(s[pos].ord) shl 8) or uint16(s[pos + 1].ord)

proc compressPayload*(data: string): string =
  ## 4-byte LE uncompressed length + zlib stream at level 7.
  let bound = data.len + (data.len shr 3) + 64
  var outBuf = newString(bound)
  var outLen = culong(bound)
  let src = if data.len == 0: nil else: unsafeAddr data[0]
  let rc = zCompress2(addr outBuf[0], addr outLen, src, culong(data.len),
                      CompressionLevel)
  if rc != 0:
    raise newException(LegacyFrameError, "zlib compress failed: " & $rc)
  outBuf.setLen(int(outLen))
  result = newString(4)
  let n = uint32(data.len)
  for i in 0 ..< 4:
    result[i] = char((n shr (8 * i)) and 0xFF)
  result.add outBuf

proc decompressPayload*(data: string): string =
  ## Inverse of `compressPayload`.
  if data.len < 4:
    raise newException(LegacyFrameError, "compressed payload truncated")
  let outLen = getLe32(data, 0)
  if outLen > uint32(MaxDecompressed):
    raise newException(LegacyFrameError,
      "compressed payload too large: " & $outLen)
  if outLen == 0: return ""
  var outBuf = newString(int(outLen))
  var destLen = culong(outLen)
  let rc = zUncompress(addr outBuf[0], addr destLen,
                       unsafeAddr data[4], culong(data.len - 4))
  if rc != 0:
    raise newException(LegacyFrameError, "zlib uncompress failed: " & $rc)
  if destLen != culong(outLen):
    raise newException(LegacyFrameError,
      "zlib uncompress length mismatch: " & $destLen & " vs " & $outLen)
  outBuf

proc encodeFrame*(seq, ack: uint16; kind: byte; flags: byte; payload: string;
                  fragmentCount = 1'u16; lengthField = -1): string =
  ## Builds one 12-byte-headed frame and fills magic + CRC. `flags` is the
  ## low nibble (types go in bits 4-5); `lengthField < 0` writes payload.len.
  if kind notin [FrameTypeData, FrameTypeAck, FrameTypeNak]:
    raise newException(LegacyFrameError, "bad frame kind " & $kind)
  if payload.len > MaxFramePayload:
    raise newException(LegacyFrameError,
      "frame payload too large: " & $payload.len)
  result = newString(FrameHeaderLen)
  result[0] = char(FrameMagic)
  result.putBe16(3, seq)
  result.putBe16(5, ack)
  result[7] = char(((kind and 0x03'u8) shl 4) or (flags and 0x0F'u8))
  result.putBe16(8, fragmentCount)
  let lf = if lengthField >= 0: lengthField else: payload.len
  result.putBe16(10, uint16(lf and 0xFFFF))
  result.add payload
  let crc = frameCrc(result.toOpenArrayByte(0, result.len - 1))
  result[1] = char((crc shr 8) and 0xFF)
  result[2] = char(crc and 0xFF)

proc encodeAckFrame*(seq, ack: uint16): string =
  encodeFrame(seq, ack, FrameTypeAck, 0, "", 0, 0)

proc parseFrame*(data: string): Option[Frame] =
  ## Validates magic and CRC; None for anything malformed.
  if data.len < FrameHeaderLen: return none(Frame)
  if byte(data[0].ord) != FrameMagic: return none(Frame)
  let expectCrc = getBe16(data, 1)
  let gotCrc = frameCrc(data.toOpenArrayByte(0, data.len - 1))
  if expectCrc != gotCrc: return none(Frame)
  let raw = byte(data[7].ord)
  result = some(Frame(
    seq: getBe16(data, 3),
    ack: getBe16(data, 5),
    kind: (raw shr 4) and 0x03'u8,
    rawFlags: raw,
    fragmentCount: getBe16(data, 8),
    lengthField: getBe16(data, 10),
    payload: data[FrameHeaderLen .. ^1]))

proc buildMessageFrames*(sender: var FrameSender; ack: uint16; msg: string;
                         compress = false;
                         singleRecipient = true): seq[string] =
  ## Frames one CNWMessage (or any message blob), compressing at >=128 bytes
  ## when requested and fragmenting across frames when larger than 948 bytes.
  var payload = msg
  var compressed = false
  if compress and msg.len >= CompressionThreshold:
    payload = compressPayload(msg)
    compressed = true
  var flags = FlagReserved or FlagNormalPriority
  if singleRecipient: flags = flags or FlagSingleRecipient
  if compressed: flags = flags or FlagNetCompressed
  if payload.len <= MaxFramePayload:
    result.add encodeFrame(sender.sendSeq, ack, FrameTypeData, flags, payload,
                           1'u16)
    inc sender.sendSeq
    return
  let count = (payload.len + MaxFramePayload - 1) div MaxFramePayload
  if count > 0xffff:
    raise newException(LegacyFrameError, "message has too many fragments")
  for frag in 0 ..< count:
    let start = frag * MaxFramePayload
    let stop = min(start + MaxFramePayload, payload.len)
    let chunk = payload[start ..< stop]
    # Engine packetizer writes flags/count on the first fragment only; later
    # fragments carry just the normal-priority bit and zero fragment count.
    let fFlags = if frag == 0: flags else: FlagNormalPriority
    let fCount = if frag == 0: uint16(count) else: 0'u16
    result.add encodeFrame(sender.sendSeq, ack, FrameTypeData, fFlags, chunk,
                           fCount, if frag == 0: 0 else: 0)
    inc sender.sendSeq

proc initFrameSender*(): FrameSender = FrameSender(sendSeq: 0)

proc initFrameReceiver*(): FrameReceiver = FrameReceiver(nextSeq: 0)

proc lastAcked*(rx: FrameReceiver): uint16 =
  ## ACK field for outgoing frames: last in-order received sequence, 0xffff
  ## before any frame has been accepted.
  (rx.nextSeq - 1'u16)

proc receiveFrame*(rx: var FrameReceiver; frame: Frame;
                   compressedOverride = -1): seq[string] =
  ## Accepts DATA frames in sequence order; returns complete (decompressed)
  ## messages. Fragments are concatenated across consecutive frames.
  result = @[]
  if frame.kind != FrameTypeData: return
  if frame.seq != rx.nextSeq: return
  rx.nextSeq = (rx.nextSeq + 1'u16)
  if rx.fragments.len == 0:
    if frame.fragmentCount <= 1:
      var msg = frame.payload
      if (frame.rawFlags and FlagNetCompressed) != 0:
        msg = decompressPayload(msg)
      result.add msg
    else:
      rx.expectedFragments = frame.fragmentCount
      rx.firstFlags = frame.rawFlags
      rx.fragments = @[frame.payload]
      if rx.fragments.len == int(rx.expectedFragments):
        var msg = rx.fragments.join("")
        rx.fragments = @[]
        rx.expectedFragments = 0
        if (rx.firstFlags and FlagNetCompressed) != 0:
          msg = decompressPayload(msg)
        result.add msg
  else:
    rx.fragments.add frame.payload
    if rx.fragments.len == int(rx.expectedFragments):
      var msg = rx.fragments.join("")
      rx.fragments = @[]
      rx.expectedFragments = 0
      if (rx.firstFlags and FlagNetCompressed) != 0:
        msg = decompressPayload(msg)
      result.add msg
