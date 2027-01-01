## CNWMessage two-stream codec for the stock NWN:EE 8193.37.17 protocol
## (M3.5 WP1). Reverse-engineered from the unstripped `nwserver-linux` /
## `nwmain-linux` binaries; see `formats/legacy-protocol.md`.
##
## Wire layout of one CNWMessage (header + body + bit buffer):
##   0      direction/flags: 0x70 client->server, 0x50 server->client
##   1      major message type
##   2      minor message type
##   3..6   uint32 LE = main body end offset (7 + body bytes). The bit
##          buffer starts at this offset and runs to the end.
##   7..    byte-aligned field stream (little-endian fixed-width fields,
##          strings/resrefs/pointers)
##   end    trailing bit buffer: values narrower than 8 bits and sub-byte
##          remainders of unsigned/signed fields are packed MSB-first.
##          The first 3 bits are reserved at creation and hold the final
##          bit position in the last byte when finalized.
##
## Type tags (`WriteType`/`ExpectType`) are disabled in production builds
## (g_pAppManager->typeCheck != 0), so none appear on the wire.

const
  CnwHeaderSize* = 7
  CnwResRefLen* = 16
  MaxBodyBytes* = 512

type
  LegacyProtocolError* = object of CatchableError

  CNWWriter* = object
    direction*: byte
    major*: byte
    minor*: byte
    body*: seq[byte]
    bits*: seq[byte]
    bitByteIdx*: int
    bitIdx*: int

  CNWReader* = object
    direction*: byte
    major*: byte
    minor*: byte
    body*: seq[byte]
    bodyPos*: int
    bits*: seq[byte]
    bitByteIdx*: int
    bitIdx*: int
    bitHeader*: uint64

proc fail(msg: string) {.noreturn.} =
  raise newException(LegacyProtocolError, msg)

# ---------------------------------------------------------------------------
# byte helpers

proc writeRawByte(w: var CNWWriter; b: byte) =
  w.body.add(b)

proc writeRawU16(w: var CNWWriter; v: uint16) =
  w.body.add(byte(v and 0xFF))
  w.body.add(byte((v shr 8) and 0xFF))

proc writeRawU32(w: var CNWWriter; v: uint32) =
  for i in 0 ..< 4:
    w.body.add(byte((v shr (8 * i)) and 0xFF))

proc writeRawU64(w: var CNWWriter; v: uint64) =
  for i in 0 ..< 8:
    w.body.add(byte((v shr (8 * i)) and 0xFF))

proc writeRawBytes(w: var CNWWriter; data: openArray[byte]) =
  for b in data: w.body.add(b)

proc writeRawString(w: var CNWWriter; data: string) =
  for c in data: w.body.add(byte(c))

proc readRawByte(r: var CNWReader): byte =
  if r.bodyPos >= r.body.len:
    fail("CNW message body overflow")
  result = r.body[r.bodyPos]
  inc r.bodyPos

proc readRawU16(r: var CNWReader): uint16 =
  let lo = uint16(readRawByte(r))
  let hi = uint16(readRawByte(r))
  result = lo or (hi shl 8)

proc readRawU32(r: var CNWReader): uint32 =
  var v: uint32
  for i in 0 ..< 4:
    v = v or (uint32(readRawByte(r)) shl (8 * i))
  result = v

proc readRawU64(r: var CNWReader): uint64 =
  var v: uint64
  for i in 0 ..< 8:
    v = v or (uint64(readRawByte(r)) shl (8 * i))
  result = v

proc readRawBytes(r: var CNWReader; n: int): seq[byte] =
  if n < 0 or r.bodyPos + n > r.body.len:
    fail("CNW message body overflow")
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = r.body[r.bodyPos + i]
  r.bodyPos += n

proc readRawString*(r: var CNWReader; n: int): string =
  let bytes = readRawBytes(r, n)
  result = newString(n)
  for i in 0 ..< n:
    result[i] = char(bytes[i])

# ---------------------------------------------------------------------------
# writer

proc initCNWWriter*(direction, major, minor: byte): CNWWriter =
  ## Mirrors CExoNet/CreateWriteMessage: 7-byte header reserved, then
  ## WriteBYTE(0, width=3) which consumes the 3 reserved header bits in
  ## the bit buffer (bitIdx starts at 3).
  result.direction = direction
  result.major = major
  result.minor = minor
  # Mirrors WriteBYTE(0, width=3) at the end of CreateWriteMessage: allocate
  # the first bit byte (zeroed) and consume the 3 reserved header bits.
  result.bits.add(0'u8)
  result.bitIdx = 3

proc writeBitAt(w: var CNWWriter; bit: byte) =
  if w.bitByteIdx >= w.bits.len:
    w.bits.add(0'u8)
  let shift = 7 - w.bitIdx
  if (bit and 1) != 0:
    w.bits[w.bitByteIdx] = w.bits[w.bitByteIdx] or byte(1 shl shift)
  else:
    w.bits[w.bitByteIdx] = w.bits[w.bitByteIdx] and byte(not (1 shl shift))
  inc w.bitIdx
  if w.bitIdx == 8:
    w.bitIdx = 0
    inc w.bitByteIdx

proc writeBits*(w: var CNWWriter; value: uint64; count: int) =
  ## Pack `count` bits MSB-first into the trailing bit buffer.
  if count <= 0: return
  if count > 64:
    fail("writeBits width > 64")
  for i in countdown(count - 1, 0):
    w.writeBitAt(byte((value shr i) and 1))

proc writeUnsigned*(w: var CNWWriter; value: uint64; width: int) =
  ## Mirrors CNWMessage::WriteUnsigned: width==64 is raw LE64; else the
  ## value is split into raw LE DWORD/WORD/BYTE chunks from the top and
  ## the remaining 1..7 low bits go to the bit buffer.
  if width <= 0: return
  if width > 64:
    fail("writeUnsigned width > 64")
  if width == 64:
    w.writeRawU64(value)
    return
  var rem = width
  if rem > 31:
    let shift = rem - 32
    w.writeRawU32(uint32((value shr shift) and 0xFFFFFFFF'u64))
    rem -= 32
  if rem > 15:
    let shift = rem - 16
    w.writeRawU16(uint16((value shr shift) and 0xFFFF'u64))
    rem -= 16
  if rem > 7:
    let shift = rem - 8
    w.writeRawByte(byte((value shr shift) and 0xFF'u64))
    rem -= 8
  if rem > 0:
    let mask = if rem == 64: high(uint64) else: (1'u64 shl rem) - 1
    w.writeBits(value and mask, rem)

proc writeSigned*(w: var CNWWriter; value: int64; width: int) =
  ## Sign-magnitude: 1 sign bit then |value| in width-1 bits.
  if width <= 0: return
  if width > 64:
    fail("writeSigned width > 64")
  let neg = value < 0
  w.writeBits(if neg: 1'u64 else: 0'u64, 1)
  let mag =
    if neg: uint64(-(value + 1)) + 1'u64
    else: uint64(value)
  w.writeUnsigned(mag, width - 1)

proc writeByte*(w: var CNWWriter; value: uint8; width = 8) =
  if width == 8:
    w.writeRawByte(value)
  else:
    w.writeUnsigned(uint64(value), width)

proc writeChar*(w: var CNWWriter; value: int8; width = 8) =
  if width == 8:
    w.writeRawByte(cast[byte](value))
  else:
    w.writeSigned(int64(value), width)

proc writeWord*(w: var CNWWriter; value: uint16; width = 16) =
  if width == 16:
    w.writeRawU16(value)
  else:
    w.writeUnsigned(uint64(value), width)

proc writeShort*(w: var CNWWriter; value: int16; width = 16) =
  if width == 16:
    w.writeRawU16(cast[uint16](value))
  else:
    w.writeSigned(int64(value), width)

proc writeDword*(w: var CNWWriter; value: uint32; width = 32) =
  if width == 32:
    w.writeRawU32(value)
  else:
    w.writeUnsigned(uint64(value), width)

proc writeInt*(w: var CNWWriter; value: int32; width = 32) =
  if width == 32:
    w.writeRawU32(cast[uint32](value))
  else:
    w.writeSigned(int64(value), width)

proc writeDword64*(w: var CNWWriter; value: uint64; width = 64) =
  if width == 64:
    w.writeRawU64(value)
  else:
    w.writeUnsigned(value, width)

proc writeInt64*(w: var CNWWriter; value: int64; width = 64) =
  if width == 64:
    w.writeRawU64(cast[uint64](value))
  else:
    w.writeSigned(value, width)

proc writeBool*(w: var CNWWriter; value: bool) =
  w.writeUnsigned(if value: 1'u64 else: 0'u64, 1)

proc writeFloat*(w: var CNWWriter; value: float32; rangeMax = 1.0'f32;
                 width = 32) =
  ## Mirrors CNWMessage::WriteFLOAT: with rangeMax == 1.0 and width 32 the
  ## raw IEEE-754 bits are written LE; otherwise trunc(value*rangeMax) is
  ## written as an unsigned `width`-bit field.
  if rangeMax == 1.0'f32 and width == 32:
    let bits = cast[uint32](value)
    w.writeRawU32(bits)
  else:
    let scaled = int64(value * rangeMax)
    w.writeUnsigned(cast[uint64](scaled), width)

proc writeDouble*(w: var CNWWriter; value: float64; rangeMax = 1.0'f64;
                  width = 64) =
  if rangeMax == 1.0'f64 and width == 64:
    let bits = cast[uint64](value)
    w.writeRawU64(bits)
  else:
    let scaled = int64(value * rangeMax)
    w.writeUnsigned(cast[uint64](scaled), width)

proc writeCExoString*(w: var CNWWriter; s: string; width = 32) =
  ## uint32/int length prefix + raw bytes (no NUL).
  w.writeInt(int32(s.len), width)
  w.writeRawString(s)

proc writeCResRef*(w: var CNWWriter; resref: string; width = CnwResRefLen) =
  ## Fixed zero-padded raw resref bytes (no length prefix). Engine callers
  ## always use the 16-byte CResRef field; widths > 16 are clamped.
  let n = min(width, CnwResRefLen)
  for i in 0 ..< n:
    w.writeRawByte(if i < resref.len: byte(resref[i]) else: 0'u8)

proc writeVoidPtr*(w: var CNWWriter; data: openArray[byte]) =
  w.writeRawBytes(data)

proc writeSha1*(w: var CNWWriter; hash: array[20, byte]) =
  w.writeRawBytes(hash)

proc bitBytesToEmit(w: CNWWriter): int =
  if w.bitIdx == 0: w.bitByteIdx
  else: w.bitByteIdx + 1

proc isEmptyMessage*(w: CNWWriter): bool =
  ## GetWriteMessage returns NULL (no buffer) when nothing but the 3
  ## creation bits were written.
  w.body.len == 0 and w.bitIdx == 3

proc finish*(w: var CNWWriter): string =
  ## Mirrors GetWriteMessage: write the body end offset into header bytes
  ## 3..6, patch the final bit position into the top 3 bits of the first
  ## bit-buffer byte, and concatenate header + body + bit buffer.
  let nbits = bitBytesToEmit(w)
  let mainEnd = CnwHeaderSize + w.body.len
  result = newString(mainEnd + nbits)
  result[0] = char(w.direction)
  result[1] = char(w.major)
  result[2] = char(w.minor)
  for i in 0 ..< 4:
    result[3 + i] = char((uint32(mainEnd) shr (8 * i)) and 0xFF)
  for i in 0 ..< w.body.len:
    result[CnwHeaderSize + i] = char(w.body[i])
  if nbits > 0:
    var first = w.bits[0] and 0x1F'u8
    first = first or byte((w.bitIdx and 0x7) shl 5)
    result[mainEnd] = char(first)
    for i in 1 ..< nbits:
      result[mainEnd + i] = char(w.bits[i])

# ---------------------------------------------------------------------------
# reader

proc readBitAt(r: var CNWReader): uint64 =
  if r.bitByteIdx >= r.bits.len:
    fail("CNW message bit buffer overflow")
  let shift = 7 - r.bitIdx
  let bit = (r.bits[r.bitByteIdx] shr shift) and 1
  inc r.bitIdx
  if r.bitIdx == 8:
    r.bitIdx = 0
    inc r.bitByteIdx
  result = uint64(bit)

proc readBits*(r: var CNWReader; count: int): uint64 =
  ## Read `count` bits MSB-first from the trailing bit buffer.
  if count <= 0: return 0
  if count > 64:
    fail("readBits width > 64")
  for i in 0 ..< count:
    result = (result shl 1) or r.readBitAt()

proc initCNWReader*(msg: string): CNWReader =
  ## Mirrors SetReadMessage: bytes 0..2 are the direction/major/minor
  ## header, bytes 3..6 the body-end offset, bytes 7..<offset the main
  ## body, bytes offset..<end the bit buffer. The leading 3 bits of the
  ## bit buffer are consumed here (SetReadMessage's ReadBYTE(3, 1)).
  if msg.len < CnwHeaderSize:
    fail("CNW message too short: " & $msg.len)
  result.direction = byte(msg[0].ord)
  result.major = byte(msg[1].ord)
  result.minor = byte(msg[2].ord)
  var mainEnd: uint32
  for i in 0 ..< 4:
    mainEnd = mainEnd or (uint32(msg[3 + i].ord) shl (8 * i))
  if mainEnd < uint32(CnwHeaderSize) or int(mainEnd) >= msg.len:
    fail("invalid CNW body end offset " & $mainEnd & " for length " & $msg.len)
  result.body = newSeq[byte](int(mainEnd) - CnwHeaderSize)
  for i in 0 ..< result.body.len:
    result.body[i] = byte(msg[CnwHeaderSize + i].ord)
  result.bits = newSeq[byte](msg.len - int(mainEnd))
  for i in 0 ..< result.bits.len:
    result.bits[i] = byte(msg[int(mainEnd) + i].ord)
  result.bitIdx = 0
  result.bitByteIdx = 0
  # The 3-bit leading header read by SetReadMessage before any fields.
  result.bitHeader = result.readBits(3)
  result.bitIdx = 3

proc readUnsigned*(r: var CNWReader; width: int): uint64 =
  if width <= 0: return 0
  if width > 64:
    fail("readUnsigned width > 64")
  if width == 64:
    return r.readRawU64()
  var rem = width
  var res: uint64 = 0
  if rem > 31:
    res = uint64(r.readRawU32())
    rem -= 32
  if rem > 15:
    res = (res shl 16) or uint64(r.readRawU16())
    rem -= 16
  if rem > 7:
    res = (res shl 8) or uint64(r.readRawByte())
    rem -= 8
  if rem > 0:
    res = (res shl rem) or r.readBits(rem)
  result = res

proc readSigned*(r: var CNWReader; width: int): int64 =
  if width <= 0: return 0
  if width > 64:
    fail("readSigned width > 64")
  let neg = r.readBits(1) != 0
  let mag = r.readUnsigned(width - 1)
  if neg:
    if mag == 0:
      result = low(int64)
    else:
      result = -int64(mag)
  else:
    result = int64(mag)

proc readByte*(r: var CNWReader; width = 8): uint8 =
  if width <= 7:
    uint8(r.readUnsigned(width))
  else:
    r.readRawByte()

proc readChar*(r: var CNWReader; width = 8): int8 =
  if width == 8:
    cast[int8](r.readRawByte())
  else:
    int8(r.readSigned(width))

proc readWord*(r: var CNWReader; width = 16): uint16 =
  if width == 16:
    r.readRawU16()
  else:
    uint16(r.readUnsigned(width))

proc readShort*(r: var CNWReader; width = 16): int16 =
  if width == 16:
    cast[int16](r.readRawU16())
  else:
    int16(r.readSigned(width))

proc readDword*(r: var CNWReader; width = 32): uint32 =
  if width == 32:
    r.readRawU32()
  else:
    uint32(r.readUnsigned(width))

proc readInt*(r: var CNWReader; width = 32): int32 =
  if width == 32:
    cast[int32](r.readRawU32())
  else:
    int32(r.readSigned(width))

proc readDword64*(r: var CNWReader; width = 64): uint64 =
  if width == 64:
    r.readRawU64()
  else:
    r.readUnsigned(width)

proc readInt64*(r: var CNWReader; width = 64): int64 =
  if width == 64:
    cast[int64](r.readRawU64())
  else:
    r.readSigned(width)

proc readBool*(r: var CNWReader): bool =
  r.readUnsigned(1) != 0

type CnwMark* = tuple[bodyPos, bitByteIdx, bitIdx: int]

proc mark*(r: CNWReader): CnwMark =
  ## Snapshot the two stream positions for a speculative read.
  (r.bodyPos, r.bitByteIdx, r.bitIdx)

proc restore*(r: var CNWReader; m: CnwMark) =
  r.bodyPos = m.bodyPos
  r.bitByteIdx = m.bitByteIdx
  r.bitIdx = m.bitIdx

proc bodyLeft*(r: CNWReader): int =
  r.body.len - r.bodyPos

proc readFloat*(r: var CNWReader; rangeMax = 1.0'f32; width = 32): float32 =
  if rangeMax == 1.0'f32 and width == 32:
    result = cast[float32](r.readRawU32())
  else:
    result = float32(int32(r.readUnsigned(width))) / rangeMax

proc readDouble*(r: var CNWReader; rangeMax = 1.0'f64; width = 64): float64 =
  if rangeMax == 1.0'f64 and width == 64:
    result = cast[float64](r.readRawU64())
  else:
    result = float64(int64(r.readUnsigned(width))) / rangeMax

proc readCExoString*(r: var CNWReader; width = 32): string =
  let n = int(r.readInt(width))
  if n == -1:
    # Null-terminated fallback used by the engine for -1 lengths.
    var bytes: seq[byte]
    while true:
      let b = r.readRawByte()
      if b == 0: break
      bytes.add(b)
    result = newString(bytes.len)
    for i, b in bytes: result[i] = char(b)
  elif n < 0:
    fail("negative CNW string length " & $n)
  else:
    result = r.readRawString(n)

proc readCResRef*(r: var CNWReader; width = CnwResRefLen): string =
  let n = min(width, CnwResRefLen)
  let raw = r.readRawBytes(n)
  result = ""
  for b in raw:
    if b == 0: break
    result.add(char(b))

proc readVoidPtr*(r: var CNWReader; n: int): seq[byte] =
  r.readRawBytes(n)

proc readSha1*(r: var CNWReader): array[20, byte] =
  let raw = r.readRawBytes(20)
  for i in 0 ..< 20:
    result[i] = raw[i]

proc bodyRemaining*(r: CNWReader): int =
  r.body.len - r.bodyPos

# ---------------------------------------------------------------------------
# CExoLocString (CNWSMessage::WriteCExoLocStringServer / ReadCExoLocString)

type
  CExoLocString* = object
    ## Wire form written by `CNWSMessage::WriteCExoLocStringServer`:
    ##   BOOL false + CExoString          (inline localized text)
    ##   BOOL true  + 1-bit lang flag + DWORD strref (table reference)
    hasStrRef*: bool
    strRef*: uint32
    langBit*: bool
    text*: string

proc writeCExoLocString*(w: var CNWWriter; ls: CExoLocString) =
  if ls.hasStrRef:
    w.writeBool(true)
    w.writeByte(if ls.langBit: 1'u8 else: 0'u8, 1)
    w.writeDword(ls.strRef, 32)
  else:
    w.writeBool(false)
    w.writeCExoString(ls.text, 32)

proc readCExoLocString*(r: var CNWReader): CExoLocString =
  result.hasStrRef = r.readBool()
  if result.hasStrRef:
    result.langBit = r.readUnsigned(1) != 0
    result.strRef = r.readDword(32)
  else:
    result.text = r.readCExoString(32)
