## Stock NWN:EE 8193.37.17 `GameObjUpdate` command stream (0x50/0x05/0x01),
## M3.5 WP5 (partial). See `formats/legacy-protocol.md` (WP5).
##
## The body is a sequence of commands, each opened by a letter: 'A' create,
## 'P' appearance, 'D' destroy, 'U' update, 'I' player update. Headers are
## live-verified; bodies are decoded only for the layouts implemented in
## `parseCommand`. The parse stops at the first command it cannot decode and
## says why, so callers never trust bytes past a known layout.

import std/strutils

import ./legacy_cnw

export legacy_cnw

const
  GouServerToClient* = 0x50'u8
  GouMajor* = 0x05'u8
  GouMinor* = 0x01'u8

  LCreate* = 0x41'u8
  LAppearance* = 0x50'u8
  LUpdate* = 0x55'u8
  LDestroy* = 0x44'u8
  LPlayerUpdate* = 0x49'u8

  GouTypeCreature* = 5'u8

  ## OBJECTIDServer carries the list-type flag in its top bit.
  ObjectIdListTypeFlag* = 0x80000000'u32

  UpdPosition* = 0x00000001'u32
  UpdOrientation* = 0x00000002'u32
  UpdCreatureAnimation* = 0x00000004'u32
  UpdCreatureFlag8000* = 0x00008000'u32
  AppNames* = 0x0400'u32

  MaxVisualTransformEntries* = 4096
  PupdShortDwordIntBool* = 0x0001'u32

type
  ObjFieldKind* = enum
    ofkBool, ofkUInt, ofkInt, ofkFloat, ofkString, ofkLocString

  ObjField* = object
    name*: string
    kind*: ObjFieldKind
    uval*: uint64       ## ofkBool, ofkUInt
    ival*: int64        ## ofkInt
    fval*: float32      ## ofkFloat
    sval*: string       ## ofkString, ofkLocString

  ObjCommandKind* = enum
    ockCreate, ockAppearance, ockUpdate, ockDestroy, ockPlayerUpdate, ockUnknown

  ObjCommand* = object
    kind*: ObjCommandKind
    letter*: byte
    objType*: uint8     ## 0 for 'I' (none on the wire)
    id*: uint32
    flags*: uint32      ## 'U' update flags, 'P' appearance mask, 'I' player flags
    fields*: seq[ObjField]
    decoded*: bool      ## false: layout past the header (or part of it) is not decoded

  ObjUpdate* = object
    commands*: seq[ObjCommand]
    complete*: bool     ## every body byte and bit buffer bit was consumed
    stopReason*: string

type
  LayoutGap* = object of CatchableError

proc gap(what: string) =
  raise newException(LayoutGap, what)

proc put(c: var ObjCommand; name: string; v: bool) =
  c.fields.add ObjField(name: name, kind: ofkBool, uval: uint64(ord(v)))

proc put(c: var ObjCommand; name: string; v: uint64) =
  c.fields.add ObjField(name: name, kind: ofkUInt, uval: v)

proc put(c: var ObjCommand; name: string; v: int64) =
  c.fields.add ObjField(name: name, kind: ofkInt, ival: v)

proc put(c: var ObjCommand; name: string; v: float32) =
  c.fields.add ObjField(name: name, kind: ofkFloat, fval: v)

proc put(c: var ObjCommand; name: string; v: string; loc = false) =
  c.fields.add ObjField(name: name,
                        kind: (if loc: ofkLocString else: ofkString), sval: v)

proc readLocString(r: var CNWReader; c: var ObjCommand; name: string) =
  if r.readBool():
    discard r.readUnsigned(1)
    c.put(name & ".strRef", uint64(r.readDword()))
  else:
    c.put(name, r.readCExoString(), loc = true)

proc readRange(r: var CNWReader; c: var ObjCommand; name: string;
               lo, hi: float32; width: int) =
  let q = float32(int64(r.readUnsigned(width)))
  c.put(name, lo + q * (hi - lo) / float32((1'i64 shl width) - 1))

proc readVisualTransform(r: var CNWReader; c: var ObjCommand) =
  ## `ObjectVisualTransformData::Write` (clients of build 8193.35+): the map
  ## size, its keys, the size again, then key + entry per element.
  let count = r.readInt()
  if count < 0 or count > MaxVisualTransformEntries:
    gap("visual transform entry count " & $count & " out of range")
  c.put("xform.count", count)
  for i in 0 ..< count:
    c.put("xform.key", r.readInt())
  c.put("xform.countAgain", r.readInt())
  if count > 0:
    gap("visual transform entries (" & $count & ") not decoded")

proc parseCommand(r: var CNWReader; c: var ObjCommand) =
  case c.letter
  of LCreate:
    c.kind = ockCreate
    c.objType = r.readByte()
    c.id = r.readDword() and not ObjectIdListTypeFlag
    if c.objType != GouTypeCreature:
      gap("create body for object type " & $c.objType & " not decoded")
    for n in ["pos.x", "pos.y", "pos.z", "orient.x", "orient.y", "orient.z"]:
      c.put(n, r.readFloat())
    c.put("tailWord", uint64(r.readWord()))
    readVisualTransform(r, c)
  of LAppearance:
    c.kind = ockAppearance
    c.objType = r.readByte()
    c.id = r.readDword() and not ObjectIdListTypeFlag
    c.flags = uint32(r.readWord())
    if c.objType != GouTypeCreature:
      gap("appearance body for object type " & $c.objType & " not decoded")
    var rest = c.flags
    if (rest and AppNames) != 0:
      let withNames = r.readBool()
      c.put("namesAreLocStrings", withNames)
      if withNames:
        readLocString(r, c, "firstName")
        readLocString(r, c, "lastName")
      else:
        c.put("name", r.readCExoString())
      rest = rest and not AppNames
    if rest != 0:
      gap("appearance mask bits 0x" & rest.int64.toHex(8) & " not decoded")
  of LUpdate:
    c.kind = ockUpdate
    c.objType = r.readByte()
    c.id = r.readDword() and not ObjectIdListTypeFlag
    c.flags = r.readDword()
    let supported = if c.objType == GouTypeCreature:
        UpdPosition or UpdOrientation or UpdCreatureAnimation or UpdCreatureFlag8000
      else:
        UpdPosition or UpdOrientation
    if (c.flags and not supported) != 0:
      gap("update flags 0x" & (c.flags and not supported).int64.toHex(8) & " not decoded")
    # The stock writer emits blocks in its own test order: position,
    # orientation, then the creature animation block.
    if (c.flags and UpdPosition) != 0:
      c.put("pos.x", r.readFloat(100.0'f32, 16))
      c.put("pos.y", r.readFloat(100.0'f32, 16))
      readRange(r, c, "pos.z", -20.0'f32, 320.0'f32, 18)
    if (c.flags and UpdOrientation) != 0:
      let vector = r.readBool()
      c.put("orientationIsVector", vector)
      if vector:
        for n in ["orient.x", "orient.y", "orient.z"]:
          readRange(r, c, n, -2.0'f32, 2.0'f32, 16)
      else:
        c.put("facing", r.readFloat(10.0'f32, 12))
      let lock = r.readBool()
      c.put("orientationLocked", lock)
      if lock:
        c.put("lockTarget", uint64(r.readDword() and not ObjectIdListTypeFlag))
    if (c.flags and UpdCreatureAnimation) != 0:
      c.put("anim.float", r.readFloat())
      c.put("anim.wordA", uint64(r.readWord()))
      c.put("anim.byte", uint64(r.readByte()))
      c.put("anim.wordB", uint64(r.readWord()))
    if (c.flags and UpdCreatureFlag8000) != 0:
      # Two literal true flags, then a module list membership test; the
      # stock writer tests this flag after the animation block.
      for n in ["flag8000.a", "flag8000.b", "flag8000.c"]:
        c.put(n, r.readBool())
  of LDestroy:
    c.kind = ockDestroy
    c.objType = r.readByte()
    c.id = r.readDword() and not ObjectIdListTypeFlag
  of LPlayerUpdate:
    c.kind = ockPlayerUpdate
    c.id = r.readDword() and not ObjectIdListTypeFlag
    c.flags = uint32(r.readWord())
    if c.flags != PupdShortDwordIntBool and c.flags != 0:
      gap("player update flags 0x" & c.flags.int64.toHex(8) & " not decoded")
    if (c.flags and PupdShortDwordIntBool) != 0:
      c.put("short", int64(r.readShort()))
      c.put("dword", uint64(r.readDword()))
      c.put("int", int64(r.readInt()))
      c.put("bool", r.readBool())
  else:
    c.kind = ockUnknown
    gap("unknown command letter 0x" & c.letter.int64.toHex(2))

proc parseGameObjUpdate*(msg: string): ObjUpdate =
  ## Decode a server `GameObjUpdate` (0x50/0x05/0x01) command stream.
  ## Raises `LegacyProtocolError` for any other message.
  if msg.len < CnwHeaderSize or byte(msg[0].ord) != GouServerToClient or
      byte(msg[1].ord) != GouMajor or byte(msg[2].ord) != GouMinor:
    raise newException(LegacyProtocolError,
                       "not a GameObjUpdate 0x50/0x05/0x01 message")
  var r = initCNWReader(msg)
  result.complete = true
  while r.bodyPos < r.body.len:
    var c = ObjCommand(letter: r.readByte(), decoded: true)
    try:
      parseCommand(r, c)
      result.commands.add c
    except LayoutGap as e:
      c.decoded = false
      result.commands.add c
      result.complete = false
      result.stopReason = e.msg
      break
    except LegacyProtocolError as e:
      c.decoded = false
      result.commands.add c
      result.complete = false
      result.stopReason = "truncated: " & e.msg
      break
  if result.complete:
    # A final bit index of 0 means the last bit byte is completely used.
    let total = if r.bitHeader == 0'u64: 8 * r.bits.len
                else: 8 * (r.bits.len - 1) + int(r.bitHeader)
    if 8 * r.bitByteIdx + r.bitIdx != total:
      result.complete = false
      result.stopReason = "bit buffer not consumed exactly"
