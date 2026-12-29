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
type
  ZStream = object
    next_in: ptr uint8
    avail_in: cuint
    total_in: culong
    next_out: ptr uint8
    avail_out: cuint
    total_out: culong
    msg: cstring
    state: pointer
    zalloc: pointer
    zfree: pointer
    opaque: pointer
    data_type: cint
    adler: culong
    reserved: culong

proc zCompress2(dest: pointer; destLen: ptr culong; source: pointer;
                sourceLen: culong; level: cint): cint
  {.importc: "compress2", header: "<zlib.h>".}
proc zInflateInit(strm: ptr ZStream; version: cstring;
                  streamSize: cint): cint
  {.importc: "inflateInit_", header: "<zlib.h>".}
proc inflate(strm: ptr ZStream; flush: cint): cint
  {.importc: "inflate", header: "<zlib.h>".}
proc inflateEnd(strm: ptr ZStream): cint
  {.importc: "inflateEnd", header: "<zlib.h>".}
proc zlibVersion(): cstring
  {.importc: "zlibVersion", header: "<zlib.h>".}

const
  ZOk = 0
  ZSyncFlush = 2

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

  PayloadDecompressor* = object
    strm: ZStream
    inited: bool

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
    decomp: PayloadDecompressor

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
  ## Inverse of `compressPayload`. The stock engine writes the stream with
  ## a `deflate(..., Z_SYNC_FLUSH)` and never emits the final block/trailer
  ## on the wire, so a strict `uncompress` fails; inflate with Z_SYNC_FLUSH
  ## and stop once the declared output length is produced (mirrors
  ## CNetLayerInternal::UncompressMessage).
  if data.len < 4:
    raise newException(LegacyFrameError, "compressed payload truncated")
  let outLen = getLe32(data, 0)
  if outLen > uint32(MaxDecompressed):
    raise newException(LegacyFrameError,
      "compressed payload too large: " & $outLen)
  if outLen == 0: return ""
  var outBuf = newString(int(outLen))
  var strm: ZStream
  let rcInit = zInflateInit(addr strm, zlibVersion(), cint(sizeof(ZStream)))
  if rcInit != ZOk:
    raise newException(LegacyFrameError, "zlib inflateInit failed: " & $rcInit)
  strm.next_in = cast[ptr uint8](unsafeAddr data[4])
  strm.avail_in = cuint(data.len - 4)
  strm.next_out = cast[ptr uint8](addr outBuf[0])
  strm.avail_out = cuint(outLen)
  let rc = inflate(addr strm, ZSyncFlush)
  let produced = strm.total_out
  discard inflateEnd(addr strm)
  if rc != ZOk and rc != 1:  # Z_OK or Z_STREAM_END
    raise newException(LegacyFrameError, "zlib inflate failed: " & $rc)
  if produced != culong(outLen):
    raise newException(LegacyFrameError,
      "zlib inflate length mismatch: " & $produced & " vs " & $outLen)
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

proc parseFrames*(data: string): seq[Frame] =
  ## Parses one decrypted datagram into its frame entries. Stock servers
  ## batch multiple small CNW messages into a single datagram: the first
  ## entry carries the window header (magic, CRC, seq, ack) and each entry
  ## has its own 12-byte header slot with flags/fragment-count/length;
  ## batched entries after the first leave bytes 0-6 zero. Returns an empty
  ## seq for malformed or truncated datagrams.
  if data.len < FrameHeaderLen: return @[]
  if byte(data[0].ord) != FrameMagic: return @[]
  let expectCrc = getBe16(data, 1)
  let gotCrc = frameCrc(data.toOpenArrayByte(0, data.len - 1))
  if expectCrc != gotCrc: return @[]
  var off = 0
  var first = true
  while off + FrameHeaderLen <= data.len:
    let raw = byte(data[off + 7].ord)
    let kind = (raw shr 4) and 0x03'u8
    let frags = getBe16(data, off + 8)
    var payloadLen = int(getBe16(data, off + 10))
    var hdrLen = FrameHeaderLen
    if (raw and 0x80'u8) != 0:
      if off + 14 > data.len: return @[]
      payloadLen = (int(byte(data[off + 12].ord)) shl 24) or
                   (int(byte(data[off + 13].ord)) shl 16) or payloadLen
      hdrLen = 14
    if payloadLen == 0:
      # Fragmented frames (fragmentCount > 1 on the first fragment, 0 on
      # later ones) carry length 0 and fill the rest of the datagram.
      payloadLen = data.len - off - hdrLen
    if off + hdrLen + payloadLen > data.len: return @[]
    var fr = Frame(kind: kind, rawFlags: raw, fragmentCount: frags,
                   lengthField: getBe16(data, off + 10),
                   payload: data[off + hdrLen ..< off + hdrLen + payloadLen])
    if first:
      fr.seq = getBe16(data, 3)
      fr.ack = getBe16(data, 5)
    result.add fr
    off += hdrLen + payloadLen
    first = false

proc parseFrame*(data: string): Option[Frame] =
  ## Single-frame helper: validates magic/CRC and returns the first entry.
  let frames = parseFrames(data)
  if frames.len == 0: return none(Frame)
  result = some(frames[0])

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

proc decompressChunk*(d: var PayloadDecompressor; data: string): string =
  ## Decodes one compressed payload from the per-connection persistent
  ## deflate stream used by CNetLayerInternal::SendMessageToPlayer (one
  ## zlib header on the first compressed message, then sync-flushed
  ## continuation blocks for later ones; the 4-byte LE prefix is each
  ## message's uncompressed length).
  if data.len < 4:
    raise newException(LegacyFrameError, "compressed payload truncated")
  let outLen = getLe32(data, 0)
  if outLen > uint32(MaxDecompressed):
    raise newException(LegacyFrameError,
      "compressed payload too large: " & $outLen)
  if outLen == 0: return ""
  if not d.inited:
    let rcInit = zInflateInit(addr d.strm, zlibVersion(),
                              cint(sizeof(ZStream)))
    if rcInit != ZOk:
      raise newException(LegacyFrameError,
        "zlib inflateInit failed: " & $rcInit)
    d.inited = true
  var outBuf = newString(int(outLen))
  d.strm.next_in = cast[ptr uint8](unsafeAddr data[4])
  d.strm.avail_in = cuint(data.len - 4)
  d.strm.next_out = cast[ptr uint8](addr outBuf[0])
  d.strm.avail_out = cuint(outLen)
  while d.strm.avail_out > 0:
    let rc = inflate(addr d.strm, ZSyncFlush)
    if rc == ZOk:
      if d.strm.avail_out == 0: break
      if d.strm.avail_in == 0: break
    elif rc == 1:  # Z_STREAM_END
      break
    else:
      raise newException(LegacyFrameError, "zlib inflate failed: " & $rc)
  if d.strm.avail_out != 0:
    raise newException(LegacyFrameError,
      "zlib inflate short output: " & $(int(outLen) - int(d.strm.avail_out)) &
      " of " & $outLen)
  outBuf

proc lastAcked*(rx: FrameReceiver): uint16 =
  ## ACK field for outgoing frames: last in-order received sequence, 0xffff
  ## before any frame has been accepted.
  (rx.nextSeq - 1'u16)

proc decompressFresh*(data: string): string =
  ## Decompresses a payload that starts its own zlib stream (messages without
  ## the single-recipient bit get a fresh stream per datagram).
  var d: PayloadDecompressor
  d.decompressChunk(data)

proc receiveDatagram*(rx: var FrameReceiver; frames: seq[Frame]): seq[string] =
  ## Accepts one datagram's frame entries in window sequence order.
  ## A single-fragment datagram may carry several batched CNW messages;
  ## multi-fragment messages are reassembled across consecutive datagrams.
  result = @[]
  if frames.len == 0: return
  let firstFrame = frames[0]
  if firstFrame.kind != FrameTypeData: return
  if firstFrame.seq != rx.nextSeq: return
  rx.nextSeq = (rx.nextSeq + 1'u16)
  if rx.fragments.len == 0:
    if firstFrame.fragmentCount > 1:
      rx.expectedFragments = firstFrame.fragmentCount
      rx.firstFlags = firstFrame.rawFlags
      rx.fragments = @[firstFrame.payload]
      if rx.fragments.len == int(rx.expectedFragments):
        var msg = rx.fragments.join("")
        rx.fragments = @[]
        rx.expectedFragments = 0
        if (rx.firstFlags and FlagNetCompressed) != 0:
          if (rx.firstFlags and FlagSingleRecipient) != 0:
            msg = rx.decomp.decompressChunk(msg)
          else:
            msg = decompressFresh(msg)
        result.add msg
      return
    for fr in frames:
      var msg = fr.payload
      if (fr.rawFlags and FlagNetCompressed) != 0:
        if (fr.rawFlags and FlagSingleRecipient) != 0:
          msg = rx.decomp.decompressChunk(msg)
        else:
          msg = decompressFresh(msg)
      result.add msg
  else:
    rx.fragments.add firstFrame.payload
    if rx.fragments.len == int(rx.expectedFragments):
      var msg = rx.fragments.join("")
      rx.fragments = @[]
      rx.expectedFragments = 0
      if (rx.firstFlags and FlagNetCompressed) != 0:
        if (rx.firstFlags and FlagSingleRecipient) != 0:
          msg = rx.decomp.decompressChunk(msg)
        else:
          msg = decompressFresh(msg)
      result.add msg

proc receiveFrame*(rx: var FrameReceiver; frame: Frame;
                   compressedOverride = -1): seq[string] =
  ## Single-frame convenience wrapper around `receiveDatagram`.
  rx.receiveDatagram(@[frame])
