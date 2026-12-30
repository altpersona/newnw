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

  ## `baseitems.2da` row the stock item state writer singles out.
  BaseItemArmor* = 16'u32

  ## OBJECTIDServer carries the list-type flag in its top bit.
  ObjectIdListTypeFlag* = 0x80000000'u32

  UpdPosition* = 0x00000001'u32
  UpdOrientation* = 0x00000002'u32
  UpdCreatureAnimation* = 0x00000004'u32
  UpdCreatureFlag8000* = 0x00008000'u32
  AppNames* = 0x0400'u32
  AppEquipList* = 0x0100'u32
  AppInventory* = 0x0200'u32
  ## Creature appearance mask bits `parseCommand` decodes (names included).
  ## 0x8000 is in it as an empty block: on the live mask-0xFFFF frame the
  ## next command follows the inventory list directly.
  AppCreatureKnown* = 0xFBFF'u32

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

  BaseModelType* = object
    ## A row of `baseitems.2da`: `ModelType` is the byte the stock item
    ## appearance writer switches on. The wire does not carry it.
    base*: uint32
    modelType*: uint8

const
  ## Only the row verified on live frames is built in; pass more from the
  ## content DB (`baseitems`, column `ModelType`).
  KnownBaseModelTypes* = [BaseModelType(base: BaseItemArmor, modelType: 3'u8)]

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

proc modelTypeOf(modelTypes: openArray[BaseModelType]; base: uint32): int =
  for m in modelTypes:
    if m.base == base:
      return m.modelType.int
  -1

proc readItemAppearance(r: var CNWReader; c: var ObjCommand;
                        modelTypes: openArray[BaseModelType]): uint32 =
  ## `CNWSMessage::AddItemAppearanceToMessage` for clients of build 8193.35+
  ## (they get 16-bit model values where older clients get bytes): the base
  ## item, a body keyed by its `ModelType`, then the visual-transform record.
  let base = r.readDword()
  c.put("item.base", uint64(base))
  case modelTypeOf(modelTypes, base)
  of 0:
    c.put("item.model", uint64(r.readWord()))
  of 1:
    c.put("item.model", uint64(r.readWord()))
    for i in 0 ..< 6:
      c.put("item.color", uint64(r.readByte()))
  of 2:
    for i in 0 ..< 3:
      c.put("item.model", uint64(r.readWord()))
  of 3:
    for i in 0 ..< 19:
      c.put("item.part", uint64(r.readWord()))
    for i in 0 ..< 6:
      c.put("item.color", uint64(r.readByte()))
    for i in 0 ..< 19 * 6:
      c.put("item.layeredColor", uint64(r.readByte()))
  else:
    gap("item base " & $base & " model type unknown")
  readVisualTransform(r, c)
  base

proc readItemState(r: var CNWReader; c: var ObjCommand; base: uint32) =
  ## `CNWSMessage::AddActiveItemPropertiesToMessage` for clients of build
  ## 8193.36.2+, which always get the `INT` + string pair. A custom name
  ## replaces the localized one, so the stock writer sends a flag saying
  ## which of the two follows.
  if base == BaseItemArmor:
    c.put("item.armorWord", uint64(r.readShort()))
  if r.readBool():
    c.put("item.hasLocalizedName", true)
    readLocString(r, c, "item.name")
  else:
    c.put("item.hasLocalizedName", false)
    c.put("item.customName", r.readCExoString())
  c.put("item.flag358", r.readBool())
  c.put("item.cost", uint64(r.readDword()))
  c.put("item.dword44c", uint64(r.readDword()))
  c.put("item.canUseItem", r.readBool())
  for n in ["item.flag450", "item.flag448", "item.flag460"]:
    c.put(n, r.readBool())
  c.put("item.int2b0", int64(r.readInt()))
  c.put("item.text2b8", r.readCExoString())
  let count = int(r.readByte())
  c.put("item.props.count", uint64(count))
  for i in 0 ..< count:
    c.put("item.prop.word0", uint64(r.readWord()))
    c.put("item.prop.word2", uint64(r.readWord()))
    c.put("item.prop.byte9", uint64(r.readByte()))
  c.put("item.byte348", uint64(r.readByte()))
  let literal = r.readByte()
  if literal != 0xff'u8:
    gap("item record literal byte " & $literal & ", expected 255")
  c.put("item.literal", uint64(literal))
  for i in 0 ..< 8:
    c.put("item.byte349", uint64(r.readByte()))

proc parseCommand(r: var CNWReader; c: var ObjCommand;
                  modelTypes: openArray[BaseModelType]) =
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
    if (rest and not AppCreatureKnown) != 0:
      gap("appearance mask bits 0x" & (rest and not AppCreatureKnown).int64.toHex(8) &
          " not decoded")
    # The stock writer emits the blocks in its own order, not by bit number
    # (0x80 and the two DWORDs come before 0x8).
    if (rest and 0x0001'u32) != 0:
      c.put("app1.word", uint64(r.readWord()))
    if (rest and 0x0002'u32) != 0:
      c.put("app2.byte", uint64(r.readByte()))
    if (rest and 0x0004'u32) != 0:
      c.put("app4.byte", uint64(r.readByte()))
    if (rest and 0x0080'u32) != 0:
      c.put("app80.word", uint64(r.readWord()))
    if (rest and 0x0800'u32) != 0:
      c.put("app800.dword", uint64(r.readDword()))
    if (rest and 0x1000'u32) != 0:
      c.put("app1000.dword", uint64(r.readDword()))
    if (rest and 0x0008'u32) != 0:
      c.put("app8.byte", uint64(r.readByte()))
    if (rest and 0x0010'u32) != 0:
      c.put("app10.byte", uint64(r.readByte()))
    if (rest and 0x0020'u32) != 0:
      c.put("app20.byte", uint64(r.readByte()))
    if (rest and 0x0040'u32) != 0:
      c.put("app40.byte", uint64(r.readByte()))
    if (rest and AppEquipList) != 0:
      # The creature's 19 model parts: up to nine changed parts go out as
      # part + model, more as all 19 models. Clients older than build 8193.35
      # get bytes instead of the model words.
      let changed = int(r.readByte())
      c.put("equip.changed", uint64(changed))
      if changed > 9:
        for i in 0 ..< 19:
          c.put("equip.model", uint64(r.readWord()))
      else:
        for i in 0 ..< changed:
          c.put("equip.part", uint64(r.readByte()))
          c.put("equip.model", uint64(r.readWord()))
    if (rest and 0x2000'u32) != 0:
      c.put("app2000.word", uint64(r.readWord()))
      c.put("app2000.int", int64(r.readInt()))
    if (rest and 0x4000'u32) != 0:
      c.put("app4000.byte", uint64(r.readByte()))
    if (rest and AppInventory) != 0:
      # One entry per slot change, opened by a letter of its own.
      c.put("inventory.count", uint64(r.readByte()))
      for i in 0 ..< c.fields[^1].uval:
        let op = r.readByte()
        case op
        of 'D'.byte, 'U'.byte, 'A'.byte:
          c.put("inventory.op", $char(op))
          c.put("inventory.item", uint64(r.readDword() and not ObjectIdListTypeFlag))
          c.put("inventory.slotFlags", uint64(r.readDword()))
        else:
          gap("inventory slot entry letter 0x" & op.int64.toHex(2) & " not decoded")
        if op == 'U'.byte:
          c.put("inventory.byte", uint64(r.readByte()))
          readVisualTransform(r, c)
        elif op == 'A'.byte:
          readItemState(r, c, readItemAppearance(r, c, modelTypes))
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

proc parseGameObjUpdate*(msg: string;
                         modelTypes: openArray[BaseModelType] = KnownBaseModelTypes): ObjUpdate =
  ## Decode a server `GameObjUpdate` (0x50/0x05/0x01) command stream.
  ## Raises `LegacyProtocolError` for any other message. An inventory slot
  ## add stops unless `modelTypes` has its base item.
  if msg.len < CnwHeaderSize or byte(msg[0].ord) != GouServerToClient or
      byte(msg[1].ord) != GouMajor or byte(msg[2].ord) != GouMinor:
    raise newException(LegacyProtocolError,
                       "not a GameObjUpdate 0x50/0x05/0x01 message")
  var r = initCNWReader(msg)
  result.complete = true
  while r.bodyPos < r.body.len:
    var c = ObjCommand(letter: r.readByte(), decoded: true)
    try:
      parseCommand(r, c, modelTypes)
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
