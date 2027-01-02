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
  LGuiPanel* = 0x47'u8
  LWorkRemaining* = 0x57'u8

  GouTypeCreature* = 5'u8
  GouTypeItem* = 6'u8
  GouTypePlaceable* = 9'u8
  GouTypeDoor* = 10'u8

  ## `baseitems.2da` row the stock item state writer singles out.
  BaseItemArmor* = 16'u32

  ## OBJECTIDServer carries the list-type flag in its top bit.
  ObjectIdListTypeFlag* = 0x80000000'u32

  UpdPosition* = 0x00000001'u32
  UpdOrientation* = 0x00000002'u32
  UpdCreatureAnimation* = 0x00000004'u32
  UpdLoopingVfx* = 0x00000008'u32
  UpdPortrait* = 0x00000020'u32
  UpdMovement* = 0x00000040'u32
  UpdRates* = 0x00000100'u32
  UpdHitPoints* = 0x00000400'u32
  UpdDamageLevel* = 0x00000800'u32
  UpdSheet* = 0x00001000'u32
  UpdAssociate* = 0x00002000'u32
  UpdPartyStatus* = 0x00004000'u32
  UpdCreatureFlag8000* = 0x00008000'u32
  UpdName* = 0x00010000'u32
  UpdAssociateState* = 0x00020000'u32
  UpdTargetObject* = 0x00040000'u32
  UpdFlag10* = 0x00000010'u32
  UpdFlag200* = 0x00000200'u32
  UpdFlag80000* = 0x00080000'u32
  UpdVisualTransform* = 0x00100000'u32
  UpdEntries* = 0x00200000'u32
  UpdFlag400000* = 0x00400000'u32
  UpdResRefs* = 0x00800000'u32
  UpdResRefs2* = 0x01000000'u32
  ## Creature update flags `parseCommand` decodes (bodies for creatures).
  UpdCreatureKnown* = UpdPosition or UpdOrientation or UpdCreatureAnimation or
      UpdLoopingVfx or UpdPortrait or UpdMovement or UpdRates or
      UpdHitPoints or UpdName or UpdPartyStatus or UpdDamageLevel or
      UpdSheet or UpdAssociate or UpdCreatureFlag8000 or
      UpdAssociateState or UpdTargetObject or UpdFlag10 or UpdFlag200 or
      UpdFlag80000 or UpdVisualTransform or UpdEntries or UpdFlag400000 or
      UpdResRefs or UpdResRefs2

  ## Portrait ids above the portrait table are followed by a resref.
  PortraitTableMax* = 0xfffd'u16
  PortraitCustomFemale* = 0xfffe'u16
  PortraitCustomMale* = 0xffff'u16
  ## `CNWSCreature::+0x8ce` values above this are followed by an object id.
  MovementStateWithId* = 2'u8
  ## A moving creature's remaining path points; a sanity bound.
  MaxAnimationPaths* = 4096
  ## A looping-visual-effect diff's changed effects; a sanity bound.
  MaxLoopingVfx* = 256
  ## The quickbar panel's changed buttons: the stock writer walks 0x24
  ## buttons; a sanity bound.
  MaxQuickbarButtons* = 36
  ## Update-flag entry lists (`U` 0x200000 count, 0x800000/0x1000000
  ## resref-pair counts); sanity bounds.
  MaxUpdateEntries* = 256
  MaxUpdateResRefs* = 256
  ## Animation 9's attack entries: the stock writer scans only the combat
  ## round's last three attacks; a sanity bound.
  MaxAnimAttacks* = 3
  AppNames* = 0x0400'u32
  AppEquipList* = 0x0100'u32
  AppInventory* = 0x0200'u32
  ## Creature appearance mask bits `parseCommand` decodes (names included).
  ## 0x8000 is in it as an empty block: on the live mask-0xFFFF frame the
  ## next command follows the inventory list directly.
  AppCreatureKnown* = 0xFBFF'u32

  MaxVisualTransformEntries* = 4096
  PupdShortDwordIntBool* = 0x0001'u32
  PupdGuiSkills* = 0x0002'u32
  PupdFeats* = 0x0004'u32
  PupdPlayerState* = 0x0008'u32
  PupdLists10* = 0x0010'u32
  PupdClassSpells* = 0x0020'u32
  PupdSpellsPerDay* = 0x0040'u32
  PupdSpellSlots* = 0x0080'u32
  PupdActionQueue* = 0x0100'u32
  PupdAutoMap* = 0x0200'u32
  PupdEffectIcons* = 0x0400'u32
  PupdAbilities* = 0x0800'u32
  ## The stock server sets this on a player's first full update; its writer
  ## has no block for it.
  PupdFirstUpdate* = 0x1000'u32
  PupdVisibility* = 0x2000'u32
  PupdSpellLike* = 0x4000'u32
  PupdThreeInts* = 0x8000'u32
  ## Player update flags `parseCommand` decodes.
  PupdKnown* = 0xFFFF'u32
  ## List lengths the stock writer fixes for clients of build 8193.35+
  ## (older clients get 3 each).
  PupdLists10Count* = 8
  PupdClassCount* = 8
  ## Action-queue actions that carry a position, and one of those that also
  ## carries a dword.
  QueueActionWithPosition* = 0x81015'u32
  QueueActionWithDword* = {4'u16, 0x13'u16}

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
    ockCreate, ockAppearance, ockUpdate, ockDestroy, ockPlayerUpdate,
    ockGuiPanel, ockUnknown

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
    winF10*: uint64     ## the run's per-site flag10 shape masks (0 = base)
    winF8*: uint64      ## ... f80000 shapes, winCn the bare item-create names
    winCn*: uint64
    winMv*: uint64      ## ... and the per-site movement-BOOL choices

  BaseModelType* = object
    ## A row of `baseitems.2da`: `ModelType` is the byte the stock item
    ## appearance writer switches on. The wire does not carry it.
    base*: uint32
    modelType*: uint8

const
  ## Only rows verified on live frames are built in; pass more from the
  ## content DB (`baseitems`, column `ModelType`). 46 magicwand and 199
  ## craft_magicrod come from the DB, wire-checked on the 2026-12-31
  ## enter frames (19 amulet, 24 miscsmall, 52 ring are ModelType 0).
  KnownBaseModelTypes* = [BaseModelType(base: BaseItemArmor, modelType: 3'u8),
    BaseModelType(base: 47'u32, modelType: 2'u8),
    BaseModelType(base: 46'u32, modelType: 2'u8),
    BaseModelType(base: 22'u32, modelType: 2'u8),
    BaseModelType(base: 199'u32, modelType: 2'u8),
    BaseModelType(base: 19'u32, modelType: 0'u8),
    BaseModelType(base: 24'u32, modelType: 0'u8),
    BaseModelType(base: 52'u32, modelType: 0'u8),
    BaseModelType(base: 36'u32, modelType: 0'u8),
    BaseModelType(base: 75'u32, modelType: 0'u8)]
  ## visualeffects.2da rows whose `Type_FD` is B or P: `GetIsBeam` is true
  ## for them and the wire carries a target id plus a type byte. Read off
  ## the corpus DB on 2026-12-30; pass more from the content DB.
  KnownBeamVfx* = [73'u16, 181, 210, 211, 212, 213, 214, 215, 216, 233,
    245, 307, 308, 309, 310, 311, 312, 313, 357, 359, 444, 447, 482, 483,
    484, 485, 503, 800, 853, 856, 1000, 1001, 1002, 1003, 1004, 1005,
    1006, 1007, 1008, 1009, 1010, 1011, 1012, 1013]

type
  ClassLayout* = object
    ## A class as the stock sheet writer uses it: a spellcaster's entry
    ## carries a school byte, a class with domains two domain bytes. The
    ## wire does not say which classes these are.
    cls*: uint8
    spellcaster*: bool
    domains*: bool

const
  ## Only the classes on live frames are built in (no extra bytes); pass
  ## more (school/domain flags) from the content DB. Class 19 verified on
  ## the cap_2 frame 2026-12-30: its sheet entry ends at the level byte.
  ## Class 20 (commoner) verified bare on the caplive enter frames
  ## 2026-12-31: with a bare entry both frames decode to their exact end.
  ## Class 26 (vermin, the PRC8_Tester beetles) verified bare on the
  ## attack-run frame 2026-12-31: the sheet closes the frame's ledger.
  KnownClassLayouts* = [ClassLayout(cls: 0'u8), ClassLayout(cls: 14'u8),
    ClassLayout(cls: 19'u8), ClassLayout(cls: 20'u8),
    ClassLayout(cls: 26'u8)]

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

proc readVisualTransformEntry(r: var CNWReader; c: var ObjCommand) =
  ## One transform entry: the key again, an identity BOOL on the bit stream,
  ## and when it is false ten sub-blocks — each a float and two ints, with
  ## five more fields when the second int is nonzero (the writer's short
  ## form stops after the two ints).
  c.put("xform.entry.key", r.readInt())
  let identity = r.readBool()
  c.put("xform.identity", identity)
  if identity:
    return
  for i in 0 ..< 10:
    c.put("xform.f4", r.readFloat())
    c.put("xform.i0", int64(r.readInt()))
    let ic = r.readInt()
    c.put("xform.ic", int64(ic))
    if ic != 0:
      c.put("xform.f8", r.readFloat())
      c.put("xform.f10", r.readFloat())
      c.put("xform.progress", r.readFloat())
      c.put("xform.i18", int64(r.readInt()))
      c.put("xform.i1c", int64(r.readInt()))

proc readVisualTransform(r: var CNWReader; c: var ObjCommand) =
  ## `ObjectVisualTransformData::Write` (clients of build 8193.35+): the map
  ## size, its keys, the size again, then key + entry per element.
  let count = r.readInt()
  if count < 0 or count > MaxVisualTransformEntries:
    gap("visual transform entry count " & $count & " out of range")
  c.put("xform.count", count)
  for i in 0 ..< count:
    c.put("xform.key", r.readInt())
  let again = r.readInt()
  c.put("xform.countAgain", again)
  if again != count:
    gap("visual transform count written twice differs: " & $count &
        " then " & $again)
  for i in 0 ..< count:
    readVisualTransformEntry(r, c)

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
    c.put("item.byte45a", uint64(r.readByte()))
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

proc readItemState(r: var CNWReader; c: var ObjCommand; base: uint32;
                   bareName = false) =
  ## `CNWSMessage::AddActiveItemPropertiesToMessage` for clients of build
  ## 8193.36.2+, which always get the `INT` + string pair. A custom name
  ## replaces the localized one, so the stock writer sends a flag saying
  ## which of the two follows. `bareName` selects the writer's *0xa0-null
  ## bare-strRef path (bait run 0.32.12: no name bits at all, the dword
  ## directly) — wire-invisible against the BOOL-led forms, so it is a
  ## per-site search choice like the flag10/f80000 shapes.
  if base == BaseItemArmor:
    c.put("item.armorWord", uint64(r.readShort()))
  if bareName:
    c.put("item.name.strRef", uint64(r.readDword()))
  elif r.readBool():
    c.put("item.hasLocalizedName", true)
    # WriteCExoLocStringServer 543bb0 sends the hasStrRef bit and then
    # (true) lang bit + strRef dword or (false) inline text. The writer's
    # *0xa0-null path (5c9eb3) instead sends a bare strRef dword with no
    # bit (bait run 2026-12-31: base 36, strRef 90890 — the frame's bit
    # ledger closes only with the bare form). A first bit of 1 still means
    # the full form (wire-verified on the armor create): a bare form
    # behind a set flag358 bit is indistinguishable from it there. A first
    # bit of 0 with a "length" outrunning the remaining body decides for
    # the bare form.
    let m = r.mark()
    let hasRef = r.readBool()
    let n = r.readDword()
    if not hasRef and uint64(n) > uint64(r.bodyLeft()):
      # The dword sits at the same body spot under both shapes; only the
      # speculative bit comes back.
      c.put("item.name.strRef", uint64(n))
      r.bitByteIdx = m.bitByteIdx
      r.bitIdx = m.bitIdx
    else:
      r.restore(m)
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
    # `GetActiveProperty` writes +0x0/+0x2/+0x6 as WORDs and +0x9 as a
    # BYTE (writer 5a2a08-5a2a7b) — four fields per prop, seven bytes.
    c.put("item.prop.word0", uint64(r.readWord()))
    c.put("item.prop.word2", uint64(r.readWord()))
    c.put("item.prop.word6", uint64(r.readWord()))
    c.put("item.prop.byte9", uint64(r.readByte()))
  c.put("item.byte348", uint64(r.readByte()))
  let literal = r.readByte()
  if literal != 0xff'u8:
    gap("item record literal byte " & $literal & ", expected 255")
  c.put("item.literal", uint64(literal))
  for i in 0 ..< 8:
    c.put("item.byte349", uint64(r.readByte()))

proc classLayoutOf(classes: openArray[ClassLayout]; cls: uint8): int =
  for i, l in classes:
    if l.cls == cls:
      return i
  -1

proc readSheet(r: var CNWReader; c: var ObjCommand;
               classes: openArray[ClassLayout]) =
  ## Flag 0x1000: the creature's class sheet summary. One entry per class:
  ## class, level, then the bytes the class row asks for.
  c.put("sheet.wordD20", uint64(r.readWord()))
  c.put("sheet.textD28", r.readCExoString())
  c.put("sheet.textE58", r.readCExoString())
  c.put("sheet.byteA4", uint64(r.readByte()))
  c.put("sheet.shortDe4", int64(r.readShort()))
  c.put("sheet.shortDe6", int64(r.readShort()))
  c.put("c.f8", r.readBool())
  c.put("c.4e0", r.readBool())
  let count = int(r.readByte())
  c.put("class.count", uint64(count))
  for i in 0 ..< count:
    let cls = r.readByte()
    c.put("class.id", uint64(cls))
    c.put("class.level", uint64(r.readByte()))
    let layout = classLayoutOf(classes, cls)
    if layout < 0:
      gap("class " & $cls & " is not in the class layout table")
    if classes[layout].spellcaster:
      c.put("class.school", uint64(r.readByte()))
    if classes[layout].domains:
      for n in ["class.domain1", "class.domain2"]:
        c.put(n, uint64(r.readByte()))

proc readAnimationTail(r: var CNWReader; c: var ObjCommand) =
  ## The second half of flag 0x4, written by the writer's creature-only
  ## section (5c8270) after the looping-vfx/flag10/0x80000 blocks and ahead
  ## of the movement block: a byte, the number of path points left, and for
  ## a moving creature a flag with its speed and the points.
  c.put("anim.byte", uint64(r.readByte()))
  let count = int(r.readWord())
  c.put("anim.wordB", uint64(count))
  if count == 0:
    return
  if count > MaxAnimationPaths:
    # The writer (0x5c8347) sends its sent-index's worth of points, a
    # number only the owning client can reproduce; live frames carry
    # e.g. count 16640 with no points behind the flag and float.
    c.put("anim.flag8ec", r.readBool())
    if c.fields[^1].uval != 0:
      c.put("anim.float8e4", r.readFloat())
    gap("animation path count " & $count & " exceeds " & $MaxAnimationPaths &
        "; the point payload is sized by server path state")
  c.put("anim.flag8ec", r.readBool())
  if c.fields[^1].uval != 0:
    c.put("anim.float8e4", r.readFloat())
  for i in 0 ..< count:
    c.put("path.x", r.readFloat(100.0'f32, 16))
    c.put("path.y", r.readFloat(100.0'f32, 16))

proc readLevelMaskList(r: var CNWReader; c: var ObjCommand; name: string) =
  ## The memorized-slot and spells-per-day blocks: the classes with a
  ## change, then per class its ten level bits and, per set bit, a count.
  let changed = int(r.readByte())
  c.put(name & ".count", uint64(changed))
  for i in 0 ..< changed:
    c.put(name & ".class", uint64(r.readByte()))
    let mask = r.readWord()
    c.put(name & ".levels", uint64(mask))
    for level in 0 ..< 10:
      if (mask and (1'u16 shl level)) != 0:
        c.put(name & ".left", uint64(r.readByte()))

proc readAutoMap(r: var CNWReader; c: var ObjCommand) =
  ## Two flags pick the shape: every revealed tile, the tile bytes that
  ## changed, or the single tiles that changed with their new bit.
  let whole = r.readBool()
  c.put("map.whole", whole)
  let cleared = r.readBool()
  c.put("map.cleared", cleared)
  if whole:
    let count = int(r.readDword())
    c.put("map.count", uint64(count))
    for i in 0 ..< count:
      c.put("map.x", uint64(r.readByte()))
      c.put("map.y", uint64(r.readByte()))
  elif cleared:
    let count = int(r.readByte())
    c.put("map.count", uint64(count))
    for i in 0 ..< count:
      c.put("map.tile", uint64(r.readByte()))
  else:
    let count = int(r.readDword())
    c.put("map.count", uint64(count))
    for i in 0 ..< count:
      c.put("map.set", r.readBool())
      c.put("map.x", uint64(r.readByte()))
      c.put("map.y", uint64(r.readByte()))

proc readActionQueue(r: var CNWReader; c: var ObjCommand) =
  ## Each op names a queue slot; an added slot carries what its action id
  ## asks for. Only the target is an object id.
  let ops = int(r.readByte())
  c.put("queue.count", uint64(ops))
  for i in 0 ..< ops:
    let op = r.readByte()
    c.put("queue.op", $char(op))
    case op
    of 'D'.byte, 'S'.byte, 'A'.byte:
      c.put("queue.action", uint64(r.readWord()))
      c.put("queue.group", uint64(r.readWord()))
    else:
      gap("action queue op letter 0x" & op.int64.toHex(2) & " not decoded")
    if op == 'S'.byte:
      c.put("queue.target", uint64(r.readDword() and not ObjectIdListTypeFlag))
    elif op == 'A'.byte:
      let action = uint16(c.fields[^2].uval)
      if (action and 0xfffd'u16) != 0:
        c.put("queue.target", uint64(r.readDword() and not ObjectIdListTypeFlag))
      if action <= 0x13'u16:
        if ((QueueActionWithPosition shr action.int) and 1) != 0:
          for n in ["queue.x", "queue.y", "queue.z"]:
            c.put(n, uint64(r.readDword()))
        if action in QueueActionWithDword:
          c.put("queue.dword", uint64(r.readDword()))

proc isBeamVfx(beamVfx: openArray[uint16]; id: uint16): bool =
  for b in beamVfx:
    if b == id:
      return true
  false

proc readLoopingVfx(r: var CNWReader; c: var ObjCommand;
                    beamVfx: openArray[uint16]) =
  ## The creature's looping-visual-effect diff
  ## (`WriteGameObjUpdate_UpdateObject` 0x5c8075): a count of changed
  ## effects, then per effect an op letter, the effect id, a beam target
  ## and type byte when the effect is a beam, and its visual transforms.
  let count = int(r.readWord())
  c.put("vfx.count", uint64(count))
  if count > MaxLoopingVfx:
    gap("looping vfx count " & $count & " out of range")
  for i in 0 ..< count:
    let op = r.readByte()
    if op != byte('A') and op != byte('D'):
      gap("looping vfx op 0x" & op.int64.toHex(2) & " not decoded")
    c.put("vfx.op", $char(op))
    let id = r.readWord()
    c.put("vfx.id", uint64(id))
    if isBeamVfx(beamVfx, id):
      c.put("vfx.target", uint64(r.readDword() and not ObjectIdListTypeFlag))
      c.put("vfx.type", uint64(r.readByte()))
    readVisualTransform(r, c)

proc readQuickbarPanel(r: var CNWReader; c: var ObjCommand) =
  ## `WriteGameObjUpdate_UpdateQuickbarItemUseCount` (0x5a6e40): a count of
  ## changed buttons (the writer walks 0x24), then per button the slot,
  ## its object type, the item's id, the raw low byte of the button's
  ## +0x50 field, and the item's remaining active-property uses.
  let count = int(r.readByte())
  c.put("qb.count", uint64(count))
  if count > MaxQuickbarButtons:
    gap("quickbar count " & $count & " out of range")
  for i in 0 ..< count:
    c.put("qb.slot", uint64(r.readByte()))
    c.put("qb.objtype", uint64(r.readByte()))
    c.put("qb.item", uint64(r.readDword() and not ObjectIdListTypeFlag))
    c.put("qb.itemdata", uint64(r.readByte()))
    c.put("qb.uses", uint64(r.readWord()))

proc readAnimationBody(r: var CNWReader; c: var ObjCommand; anim: uint16) =
  ## The animation bodies `WriteGameObjUpdate_UpdateObject` (0x5c7510)
  ## adds after the animation word (0x5c87f0): animation 9 sends the
  ## combat round's trailing same-type attacks' landing data; animations
  ## 15-20 and 0x3d send the spell being cast, and 17-20/0x3d add the
  ## cast target — an object id, or a point when there is none.
  if anim == 9:
    # 0x5c9f11: the writer scans the round's last three attacks for ones
    # whose type byte matches the final attack's and sends each match.
    let count = int(r.readUnsigned(2))
    c.put("anim.attackCount", uint64(count))
    if count > MaxAnimAttacks:
      gap("animation attack count " & $count & " out of range")
    for i in 0 ..< count:
      # Per CNWSCombatAttackData entry (0x5c9fd0): target, three raw
      # WORDs (+0xa, +0xc, +0x2), the +0x78 byte's low nibble as 4 bits,
      # a raw WORD (+0x7a), GetTotalDamage as 9 bits, two BOOLs
      # (+0x5c, +0x68), the +0x56 byte's low nibble as 4 bits. Wire-
      # verified 2026-12-31 (caplive_79/81): the nibbles are 4-bit
      # WriteBYTE(v, 4) sites, not BOOLs — 1-bit reads left the frame's
      # 6 trailing bits unconsumed and shifted every later command.
      c.put("atk.target", uint64(r.readDword() and not ObjectIdListTypeFlag))
      c.put("atk.wordA", uint64(r.readWord()))
      c.put("atk.wordC", uint64(r.readWord()))
      c.put("atk.word2", uint64(r.readWord()))
      c.put("atk.nibble78", uint64(r.readUnsigned(4)))
      c.put("atk.word7a", uint64(r.readWord()))
      c.put("atk.damage", uint64(r.readUnsigned(9)))
      c.put("atk.bool5c", r.readBool())
      c.put("atk.bool68", r.readBool())
      c.put("atk.nibble56", uint64(r.readUnsigned(4)))
  else:
    # 0x5c952e: DWORD +0x210 (spell id), OBJECTIDServer +0x810, then a
    # BOOL from +0x225 bit 4 forced by the caster's spell-level feats.
    c.put("cast.spell210", uint64(r.readDword()))
    c.put("cast.oid810", uint64(r.readDword() and not ObjectIdListTypeFlag))
    c.put("cast.225bit4", r.readBool())
    # 0x5c881b: animations 17-20 and 0x3d add the cast target (0x5c882e):
    # byte 1 with an OBJECTIDServer +0x20c, byte 2 with three raw FLOATs
    # (+0x200/+0x204/+0x208) when the target is gone; then DWORD +0x218.
    if anim >= 17 or anim == 0x3d:
      let kind = r.readByte()
      c.put("cast.targetKind", uint64(kind))
      if kind == 1:
        c.put("cast.target20c",
            uint64(r.readDword() and not ObjectIdListTypeFlag))
      elif kind == 2:
        for n in ["cast.x200", "cast.y204", "cast.z208"]:
          c.put(n, r.readFloat())
      else:
        gap("cast target kind " & $kind & " not decoded")
      c.put("cast.dword218", uint64(r.readDword()))

proc parseCommand*(r: var CNWReader; c: var ObjCommand;
                  modelTypes: openArray[BaseModelType];
                  classes: openArray[ClassLayout];
                  beamVfx: openArray[uint16];
                  flag10Shape = 0; f8Shape = 0; mvForce = false;
                  itemBareName = false) =
  case c.letter
  of LCreate:
    c.kind = ockCreate
    c.objType = r.readByte()
    c.id = r.readDword() and not ObjectIdListTypeFlag
    case c.objType
    of GouTypeDoor:
      # `CreateNewLastUpdateObject` door branch + `AddDoorAppearanceToMessage`
      # 5a2560: state DWORD (a second DWORD when the state is 0), the
      # transform record, then the literal BOOL splits the two +0x510
      # variants — 1: the door's localized name; 0: a raw CExoString.
      let state = r.readDword()
      c.put("door.animState", uint64(state))
      if state == 0:
        c.put("door.animState2", uint64(r.readDword()))
      readVisualTransform(r, c)
      let named = r.readBool()
      c.put("door.hasLocName", named)
      if named:
        readLocString(r, c, "door.name")
      else:
        c.put("door.linkTo", r.readCExoString())
      # the two variants rejoin: faction mismatch, animation WORD, three
      # object BOOLs, then has-transition (+0x3c8 or a resolvable target)
      c.put("door.factionMismatch", r.readBool())
      c.put("door.wordD8", uint64(r.readWord()))
      for n in ["door.bool41c", "door.bool420", "door.boolFc"]:
        c.put(n, r.readBool())
      c.put("door.hasTransition", r.readBool())
    of GouTypeCreature:
      # the creature branch only: the other types carry no position block
      for n in ["pos.x", "pos.y", "pos.z", "orient.x", "orient.y", "orient.z"]:
        c.put(n, r.readFloat())
      c.put("tailWord", uint64(r.readWord()))
      readVisualTransform(r, c)
    of GouTypeItem:
      # `CreateNewLastUpdateObject` item branch 5cc06b: nothing between the
      # id and the appearance; the body is AddItemAppearanceToMessage then
      # AddActiveItemPropertiesToMessage — the same shape as the P
      # inventory 'A' slot.
      readItemState(r, c, readItemAppearance(r, c, modelTypes), itemBareName)
    of GouTypePlaceable:
      # `CreateNewLastUpdateObject` placeable branch 5cbf20 +
      # AddPlaceableAppearanceToMessage 5a25e0 (wire-verified on the
      # combat-run dummies 2027-01-01, cbt_14/cbt_125/cbt_1): the name
      # BOOL picks custom CExoString (0) or locstring (1); a BYTE from
      # the +0x538 struct, the reputation BOOL, then appearance + state
      # WORDs, a BOOL that swaps for a render-as-object id when set,
      # six + two BOOLs, and the transform.
      # The name BOOL has the same wire-invisible partner pair as the
      # f80000 block (locstring and custom share the dword, differing by
      # 1-2 bits), so it joins the caller's per-site shape search. The
      # bare/no-BOOL f80000 shapes are update-walk paths only — a create
      # site clamps shapes 2/3 onto the BOOL-led pair.
      if f8Shape mod 2 == 1:
        let wireLoc = r.readBool()
        if wireLoc:
          c.put("plc.customName", r.readCExoString())
        else:
          # partner of custom: the locstring shape — two more bits, then
          # the dword decides strRef vs inline text by length
          discard r.readUnsigned(2)
          let n = r.readDword()
          if uint64(n) > uint64(r.bodyLeft()):
            c.put("plc.name.strRef", uint64(n))
          else:
            c.put("plc.name", r.readRawString(int(n)), loc = true)
      elif r.readBool():
        readLocString(r, c, "plc.name")
      else:
        c.put("plc.customName", r.readCExoString())
      c.put("plc.byte538", uint64(r.readByte()))
      c.put("plc.factionMismatch", r.readBool())
      c.put("plc.appearance", uint64(r.readWord()))
      c.put("plc.wordD8", uint64(r.readWord()))
      if r.readBool():
        c.put("plc.objectId", uint64(r.readDword() and not ObjectIdListTypeFlag))
      for n in ["plc.boolFc", "plc.bool25c", "plc.bool3b4", "plc.bool4f8",
                "plc.bool370", "plc.bool4f4"]:
        c.put(n, r.readBool())
      c.put("plc.hasLocText", r.readBool())
      c.put("plc.lightOn", r.readBool())
      readVisualTransform(r, c)
    else:
      gap("create body for object type " & $c.objType & " not decoded")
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
    let creature = c.objType == GouTypeCreature
    # Non-creature types header their update with a complement-style dword
    # the live server fills wholesale (caplive_62 door: 0xFFFFFFF7 — every
    # bit but 0x8 set; capCast3 items 0.32.9: 0xFFFFFFF3 — bits 0x4/0x8
    # clear; the combat-run placeables 2027-01-01: 0xFFFFFFF7) while the
    # writer's non-creature walk emits only a subset of blocks, so the
    # header carries bits with no body; the per-block decodes guard the
    # body instead of the header check.
    if c.objType notin {GouTypeDoor, GouTypeItem, GouTypePlaceable}:
      let supported = if creature: UpdCreatureKnown
                      else: UpdPosition or UpdOrientation
      if (c.flags and not supported) != 0:
        gap("update flags 0x" & (c.flags and not supported).int64.toHex(8) & " not decoded")
    # The stock writer emits blocks in its own test order: position,
    # orientation, portrait, the 0x4 animation head (its tail only later,
    # after 0x8/0x10/0x80000 — see the tail call below), then the rest of
    # 0x40 and the later flags.
    if (c.flags and UpdPosition) != 0:
      c.put("pos.x", r.readFloat(100.0'f32, 16))
      c.put("pos.y", r.readFloat(100.0'f32, 16))
      readRange(r, c, "pos.z", -20.0'f32, 320.0'f32, 18)
    if (c.flags and UpdOrientation) != 0:
      # Creatures: BOOL + (vector: three 16-bit ranged floats | yaw: FLOAT
      # range 10, 12 bits), the writer's two paths at uobj_abs 5c764c
      # (BOOL 1 + vectors) and 5c8458 (BOOL 0 + yaw). Non-creatures: BOOL
      # + yaw always — attack run atk_1 2026-12-31 has item 0x22D with the
      # BOOL set and a facing byte after it, every downstream block
      # aligning only with the single-float shape; no captured non-creature
      # frame ever closed a ledger with the vector shape.
      if c.objType == GouTypeCreature:
        let vector = r.readBool()
        c.put("orientationIsVector", vector)
        if vector:
          for n in ["orient.x", "orient.y", "orient.z"]:
            readRange(r, c, n, -2.0'f32, 2.0'f32, 16)
        else:
          c.put("facing", r.readFloat(10.0'f32, 12))
      else:
        c.put("orient.flag", r.readBool())
        c.put("facing", r.readFloat(10.0'f32, 12))
      # Creatures lock their orientation onto another object; the block is
      # written only when the object's lock-link getter returns non-null
      # (WriteGameObjUpdate_UpdateObject 5c76cf-5c774f). Doors never do on
      # the live wire (caplive_62 2026-12-31): their U continues straight
      # into the transform record, and the bytes that look like a lock bool
      # + target are the 0x400000 block's BOOL and the transform's count.
      if c.objType == GouTypeCreature:
        let lock = r.readBool()
        c.put("orientationLocked", lock)
        if lock:
          c.put("lockTarget", uint64(r.readDword() and not ObjectIdListTypeFlag))
    if (c.flags and UpdVisualTransform) != 0:
      # `ObjectVisualTransformData::Write` on the object at +0x2a8; a null
      # pointer sends the static identity record.
      readVisualTransform(r, c)
    if (c.flags and UpdEntries) != 0:
      # +0x2b0: `WORD` count, then per entry a kind byte, a kind-specific
      # body (1: an INT; 2: four floats; others: nothing) and two strings.
      c.put("ent.count", uint64(r.readWord()))
      if c.fields[^1].uval > MaxUpdateEntries:
        gap("update entry count " & $c.fields[^1].uval & " out of range")
      for i in 0 ..< int(c.fields[^1].uval):
        let kind = r.readByte()
        c.put("ent.kind", uint64(kind))
        if kind == 1:
          c.put("ent.int", int64(r.readInt()))
        elif kind == 2:
          for n in 0 ..< 4:
            c.put("ent.f" & $n, r.readFloat())
        c.put("ent.strA", r.readCExoString())
        c.put("ent.strB", r.readCExoString())
    if (c.flags and UpdPortrait) != 0:
      # A table id, or for creatures a sentinel saying the custom portrait
      # that follows is female (0xfffe) or male (0xffff).
      let portrait = r.readWord()
      c.put("portrait.id", uint64(portrait))
      if portrait > PortraitTableMax:
        c.put("portrait.resRef", r.readCResRef())
    if (c.flags and UpdFlag400000) != 0:
      # +0x24c: three floats and an INT (build 8193.14+); clients of build
      # 8193.35+ get a BOOL, two INTs and a string after them. Older
      # clients get nothing; the parser decodes the newest variant.
      for n in ["c.24c", "c.250", "c.254"]:
        c.put(n, r.readFloat())
      c.put("c.258", int64(r.readInt()))
      c.put("c.25c", r.readBool())
      c.put("c.264", int64(r.readInt()))
      c.put("c.268", int64(r.readInt()))
      c.put("c.270", r.readCExoString())
    if (c.flags and UpdResRefs) != 0:
      # +0x2c0: a DWORD count, then per entry two resrefs (build 8193.14+).
      c.put("res.count", uint64(r.readDword()))
      if c.fields[^1].uval > MaxUpdateResRefs:
        gap("update resref count " & $c.fields[^1].uval & " out of range")
      for i in 0 ..< int(c.fields[^1].uval):
        c.put("res.a", r.readCResRef())
        c.put("res.b", r.readCResRef())
    if (c.flags and UpdResRefs2) != 0:
      # +0x2d0: the same shape, gated on build 8193.35+.
      c.put("res2.count", uint64(r.readDword()))
      if c.fields[^1].uval > MaxUpdateResRefs:
        gap("update resref count " & $c.fields[^1].uval & " out of range")
      for i in 0 ..< int(c.fields[^1].uval):
        c.put("res2.a", r.readCResRef())
        c.put("res2.b", r.readCResRef())
    if (c.flags and UpdCreatureAnimation) != 0:
      c.put("anim.float", r.readFloat())
      let anim = r.readWord()
      c.put("anim.wordA", uint64(anim))
      # The looping talk, sit and conjure animations add their own data.
      if anim == 9 or anim == 0x3d or (anim >= 15 and anim <= 20):
        readAnimationBody(r, c, anim)
    if (c.flags and UpdLoopingVfx) != 0:
      readLoopingVfx(r, c, beamVfx)
    if (c.flags and UpdFlag10) != 0:
      # Writer truth (re-walked 2027-01-01): the walk first tries the
      # *0x88 transition getter (5c7d40) — non-null writes one BOOL
      # (+0x3d4==0 → the LookupTarget result; != 0 → two BOOLs, faction
      # mismatch + +0x3f8, writer 5c9427/5c9757 — the door variant).
      # Items and placeables have a null *0x88: the *0x38 getter then
      # picks the six-BOOL reputation walk (5c8886: faction, +0x464,
      # +0x41c==1, +0x420==1, +0x484, +0x3c8/LookupTarget) or the
      # five-BOOL walk (5c9793) — which opens on the *0xa0 getter and
      # writes NOTHING when it is null too. That third shape (zero
      # BOOLs) couples an item/placeable flag10 to its f80000 name
      # source: *0xa0 null means the U's flag10 body vanishes entirely,
      # five/six BOOLs are the wire-invisible per-object choice, and the
      # caller's per-site shape search keeps the assignment that decodes
      # furthest. Shapes: 0 five, 1 six, 2 zero.
      if c.objType in {GouTypeItem, GouTypePlaceable}:
        if flag10Shape == 2:
          discard
        else:
          const names = ["flag10.faction", "flag10.464", "flag10.41c",
                         "flag10.420", "flag10.484", "flag10.r13"]
          for i in 0 ..< (if flag10Shape == 1: 6 else: 5):
            c.put(names[i], r.readBool())
      elif c.objType == GouTypeDoor:
        # Doors branch first on the *0x88 transition getter (5c7d40) —
        # non-null for any door with a transition. +0x3d4==0 writes ONE
        # BOOL (5c7d71: the +0x1e8 hook's +0x8 flag, else the
        # LookupTarget result); != 0 writes TWO (5c9427: reputation
        # > 0x59 → [0][+0x3f8!=0], else 5c9757's compare BOOL then
        # +0x3f8!=0). A null getter writes nothing. caplive_62
        # (2026-12-31) closes its byte map with either one- or two-BOOL
        # readings; the residue moves 6 → 5 bits under the two-BOOL
        # shape, so both stay wire-invisible per-site choices.
        # Shapes: 0 one, 1 two, 2 none.
        if flag10Shape != 2:
          c.put("flag10.present", r.readBool())
          if flag10Shape == 1:
            c.put("flag10.3f8", r.readBool())
      else:
        c.put("flag10.present", r.readBool())
    if (c.flags and UpdFlag80000) != 0:
      # Writer truth (re-walked 2027-01-01): every path opens on a BOOL.
      # Set → the shared locstring shape (BOOL + bit + strRef dword);
      # clear → one DWORD on the live wire for doors (caplive_62
      # 2026-12-31: 0 then 5349, the door's own strRef) or the custom
      # name CExoString for items and placeables (capCast3 0.32.9:
      # writer 5c8f8f = BOOL 0 + the +0x310/+0x318 string; the same
      # BOOL(0)+string bytes at 5ca384 and 5c9eb3).
      #
      # The one NO-BOOL path: *0xa0 null, *0x78 null, *0x38 null
      # (5c992c) writes NOTHING for the flag — shape 2, one bit and four
      # bytes lighter than the clear BOOL, and coupled to the same *0xa0
      # nullness that zeroes the flag10 body (see that block).
      #
      # The BOOL-led shapes share the strRef/custom dword bytes and
      # differ only in bits (set+strRef 3, set+custom 2, clear 1), so
      # near a frame-end misalignment the first BOOL is wire-invisible:
      # shape 1 decodes the partner of the wire shape (same dword, 1-2
      # bits shifted). cbt_1/atk_1 (2027-01-01) close only under these
      # repairs. Shapes: 0 base, 1 partner flip, 2 none.
      case f8Shape
      of 2:
        discard
      of 1:
        let wireSet = r.readBool()
        if wireSet:
          # partner of set: the clear shape (same dword, fewer bits)
          if c.objType == GouTypeItem:
            let n = r.readDword()
            if uint64(n) > uint64(r.bodyLeft()):
              c.put("f80000.ref", uint64(n))
            else:
              c.put("f80000.customName", r.readRawString(int(n)))
          else:
            c.put("f80000.ref", uint64(r.readDword()))
        else:
          # partner of clear: the set shape — two more bits, then the
          # dword decides strRef vs inline text by the same length test
          # the clear path uses (a "length" outrunning the body is a
          # strRef; a small one carries its text bytes)
          discard r.readUnsigned(2)
          let n = r.readDword()
          if c.objType != GouTypeItem or uint64(n) > uint64(r.bodyLeft()):
            c.put("f80000.name.strRef", uint64(n))
          else:
            c.put("f80000.customName", r.readRawString(int(n)))
      else:
        if r.readBool():
          readLocString(r, c, "f80000.name")
        elif c.objType == GouTypeItem:
          # Clear BOOL: the writer's 5c8f8f sends the custom name string;
          # a "length" outrunning the remaining body decides against the
          # bare strRef dword.
          let n = r.readDword()
          if uint64(n) > uint64(r.bodyLeft()):
            c.put("f80000.ref", uint64(n))
          else:
            c.put("f80000.customName", r.readRawString(int(n)))
        else:
          c.put("f80000.ref", uint64(r.readDword()))
    if creature and (c.flags and UpdCreatureAnimation) != 0:
      # The tail is the second half of flag 0x4 but is NOT written with the
      # head: the writer's creature-only section (5c8270, gated on the saved
      # flags&0x4) emits it after the looping-vfx/flag10/0x80000 blocks and
      # ahead of the movement block — both of its entry paths (0x40 clear via
      # 5c7b06, 0x40 set via 5c7e09) land there first. Wire-verified on
      # cbt_47 (flags 0xF): head float+word, the 141-byte vfx transform, then
      # sentinel byte + count word; the old head-adjacent position read the
      # vfx bytes as a path count.
      readAnimationTail(r, c)
    if (c.flags and UpdMovement) != 0:
      # Writer truth (re-walked 2027-01-01): the 0x40 block branches on
      # the object's transition-link getter (*0x78 at 5c7dc8) for every
      # type — null sends nothing; non-null writes ONE BOOL, the +0x460
      # field (5c7df0) — and then non-creatures are done. The full
      # path-state block (word/byte/word/reaction/BOOL/id) is written
      # only from the creature-only section (5c8a6e-5c8ad3): creatures'
      # *0x78 getter is null and their block comes from 5c83c0 instead.
      # So the mv per-site force now selects the single +0x460 BOOL for
      # items and placeables — the 6-byte block the 0.32.17 model forced
      # onto cbt_1's last placeable U has no writer counterpart (the
      # tail's 6 bytes belong to other fields; the search re-places
      # them). Doors read the BOOL unconditionally (caplive_62: their
      # getter is non-null on the wire).
      if c.objType == GouTypeCreature:
        c.put("c.8cc", uint64(r.readWord()))
        let state = r.readByte()
        c.put("c.8ce", uint64(state))
        c.put("c.8d8", uint64(r.readWord()))
        c.put("reaction", uint64(r.readByte()))
        c.put("c.6f8", r.readBool())
        if state == MovementStateWithId:
          c.put("c.8d0", uint64(r.readDword() and not ObjectIdListTypeFlag))
      elif c.objType == GouTypeDoor or mvForce:
        c.put("movement.bool460", r.readBool())
    if creature and (c.flags and UpdRates) != 0:
      c.put("walkRate", r.readFloat())
      c.put("runRate", r.readFloat())
    if creature and (c.flags and UpdTargetObject) != 0:
      # An object id from +0xa0.
      c.put("target.id", uint64(r.readDword() and not ObjectIdListTypeFlag))
    if creature and (c.flags and UpdFlag200) != 0:
      # Two floats from +0xa4/+0xa8 truncated to 10-bit ints (one whole
      # byte each plus two bits in the trailing bit buffer).
      c.put("f200.a", uint64(r.readUnsigned(10)))
      c.put("f200.b", uint64(r.readUnsigned(10)))
    if creature and (c.flags and UpdHitPoints) != 0:
      c.put("hp.current", int64(r.readShort()))
      c.put("c.e4", int64(r.readShort()))
      c.put("c.e8", int64(r.readShort()))
      c.put("hp.max", int64(r.readShort()))
    if creature and (c.flags and UpdName) != 0:
      # A custom name string, else the creature's two localized name parts.
      if r.readBool():
        readLocString(r, c, "name.first")
        readLocString(r, c, "name.last")
      else:
        c.put("customName", r.readCExoString())
    if creature and (c.flags and UpdPartyStatus) != 0:
      c.put("party.familiar", r.readBool())
      c.put("party.bit6Of8cc", r.readBool())
      c.put("party.singleton", r.readBool())
      c.put("party.isLeader", r.readBool())
      c.put("c.7d4", r.readBool())
      if c.fields[^1].uval != 0:
        # The named object may be gone; the stock writer then sends two
        # empty localized strings.
        c.put("c.7d0", uint64(r.readDword() and not ObjectIdListTypeFlag))
        readLocString(r, c, "c.7d0.first")
        readLocString(r, c, "c.7d0.last")
      c.put("c.8ac", r.readBool())
      c.put("c.8a8", r.readBool())
    if creature and (c.flags and UpdCreatureFlag8000) != 0:
      # Two literal true flags, then a module list membership test.
      for n in ["flag8000.a", "flag8000.b", "flag8000.c"]:
        c.put(n, r.readBool())
    if creature and (c.flags and UpdAssociateState) != 0:
      # `ComputeLastUpdate_AssociateState` as a WORD.
      c.put("assoc.state", uint64(r.readWord()))
    if creature and (c.flags and UpdDamageLevel) != 0:
      c.put("damageLevel", uint64(r.readByte()))
    if creature and (c.flags and UpdSheet) != 0:
      readSheet(r, c, classes)
    if creature and (c.flags and UpdAssociate) != 0:
      c.put("c.8f4", uint64(r.readDword() and not ObjectIdListTypeFlag))
      c.put("c.900", uint64(r.readWord()))
      c.put("c.908", r.readBool())
      c.put("c.90c", r.readBool())
      # Players of build 8193.31 and later get this flag too.
      c.put("takesCommands", r.readBool())
  of LDestroy:
    c.kind = ockDestroy
    c.objType = r.readByte()
    c.id = r.readDword() and not ObjectIdListTypeFlag
    # The stock writer ends every destroy with one flag: the object is gone,
    # or is in another area than the player's.
    c.put("gone", r.readBool())
  of LGuiPanel:
    c.kind = ockGuiPanel
    let panel = r.readByte()
    case panel
    of 'Q'.byte:
      c.put("g.panel", "Q")
      readQuickbarPanel(r, c)
    else:
      gap("GUI panel 0x" & panel.int64.toHex(2) & " not decoded")
  of LWorkRemaining:
    # `WriteGameObjUpdate_WorkRemaining` 5a4dc0: the stream's tail marker —
    # 'W' plus two raw counter bytes (equal-value variant first; the
    # swap variant writes the same two widths in the other order). No
    # object header, no bit-buffer bits.
    c.kind = ockUnknown
    c.put("work.a", uint64(r.readByte()))
    c.put("work.b", uint64(r.readByte()))
  of LPlayerUpdate:
    c.kind = ockPlayerUpdate
    c.id = r.readDword() and not ObjectIdListTypeFlag
    c.flags = uint32(r.readWord())
    if (c.flags and not PupdKnown) != 0:
      gap("player update flags 0x" & (c.flags and not PupdKnown).int64.toHex(8) &
          " not decoded")
    # The stock writer emits the blocks in its own order, not by bit number
    # (0x8000 comes before 0x80, 0x200 before 0x100, 0x400 before 0x4).
    if (c.flags and PupdShortDwordIntBool) != 0:
      c.put("short", int64(r.readShort()))
      c.put("dword", uint64(r.readDword()))
      c.put("int", int64(r.readInt()))
      c.put("bool", r.readBool())
      if c.fields[^1].uval != 0:
        # A player who can level up gets a tail: a word, one rank per skill
        # (a count the wire does not carry), two int + string pairs, and a
        # build-dependent end.
        gap("level-up tail not decoded")
    if (c.flags and PupdGuiSkills) != 0:
      c.put("guiSkills", uint64(r.readDword()))
    if (c.flags and PupdPlayerState) != 0:
      c.put("playerState", uint64(r.readDword()))
    if (c.flags and PupdThreeInts) != 0:
      for n in ["c.9e0", "c.9e4", "c.9e8"]:
        c.put(n, int64(r.readInt()))
    if (c.flags and PupdSpellSlots) != 0:
      readLevelMaskList(r, c, "slots")
    if (c.flags and PupdLists10) != 0:
      for i in 0 ..< PupdLists10Count:
        for list in ["a", "b"]:
          let count = int(r.readWord())
          c.put("l10." & list & ".count", uint64(count))
          for j in 0 ..< count:
            c.put("l10." & list, uint64(r.readDword()))
    if (c.flags and PupdClassSpells) != 0:
      for i in 0 ..< PupdClassCount:
        let known = int(r.readWord())
        c.put("spells.known.count", uint64(known))
        for j in 0 ..< known:
          c.put("spells.known.byte0", uint64(r.readByte()))
          c.put("spells.known.byte1", uint64(r.readByte()))
        let memorized = int(r.readWord())
        c.put("spells.memorized.count", uint64(memorized))
        for j in 0 ..< memorized:
          c.put("spells.memorized.id", uint64(r.readDword()))
          c.put("spells.memorized.byteD", uint64(r.readByte()))
          c.put("spells.memorized.byteE", uint64(r.readByte()))
          c.put("spells.memorized.flag4", r.readBool())
          c.put("spells.memorized.flag8", r.readBool())
          c.put("spells.memorized.byteC", uint64(r.readByte()))
    if (c.flags and PupdSpellsPerDay) != 0:
      readLevelMaskList(r, c, "perDay")
    if (c.flags and PupdEffectIcons) != 0:
      let removed = int(r.readWord())
      c.put("icons.removed.count", uint64(removed))
      for i in 0 ..< removed:
        c.put("icons.removed", uint64(r.readWord()))
      let added = int(r.readWord())
      c.put("icons.added.count", uint64(added))
      for i in 0 ..< added:
        c.put("icons.added", uint64(r.readWord()))
        c.put("icons.added.on", r.readBool())
    if (c.flags and PupdFeats) != 0:
      # Tagged feat changes, then the feats that have uses left.
      let changed = int(r.readWord())
      c.put("feats.count", uint64(changed))
      for i in 0 ..< changed:
        c.put("feats.tag", $char(r.readByte()))
        c.put("feats.id", uint64(r.readWord()))
      let limited = int(r.readWord())
      c.put("featUses.count", uint64(limited))
      for i in 0 ..< limited:
        c.put("featUses.id", uint64(r.readWord()))
        c.put("featUses.left", uint64(r.readByte()))
    if (c.flags and PupdAutoMap) != 0:
      readAutoMap(r, c)
    if (c.flags and PupdActionQueue) != 0:
      readActionQueue(r, c)
    if (c.flags and PupdVisibility) != 0:
      # The player's visibility list against its last update: the nodes
      # dropped, then the new or changed ones with three flag bits each.
      let dropped = int(r.readDword())
      c.put("sight.dropped.count", uint64(dropped))
      for i in 0 ..< dropped:
        c.put("sight.dropped.id", uint64(r.readDword() and not ObjectIdListTypeFlag))
      let added = int(r.readDword())
      c.put("sight.added.count", uint64(added))
      for i in 0 ..< added:
        c.put("sight.added.id", uint64(r.readDword() and not ObjectIdListTypeFlag))
        for n in ["sight.added.flagA", "sight.added.flagB", "sight.added.flagC"]:
          c.put(n, r.readBool())
    if (c.flags and PupdAbilities) != 0:
      # Sent only with a last-update object and a stat block: the six base
      # values, then the six effective ones.
      let sent = r.readBool()
      c.put("stats.sent", sent)
      if sent:
        for part in ["base", "effective"]:
          for n in ["str", "dex", "con", "int", "wis", "cha"]:
            c.put("stats." & part & "." & n, uint64(r.readByte()))
    if (c.flags and PupdSpellLike) != 0:
      let records = int(r.readWord())
      c.put("like.count", uint64(records))
      for i in 0 ..< records:
        let op = r.readByte()
        c.put("like.op", $char(op))
        case op
        of 'S'.byte:
          c.put("like.size", uint64(r.readWord()))
        of 'U'.byte:
          c.put("like.index", uint64(r.readWord()))
          c.put("like.flag4", r.readBool())
          c.put("like.byte8", uint64(r.readByte()))
          c.put("like.id", uint64(r.readWord()))
        else:
          gap("spell-like op letter 0x" & op.int64.toHex(2) & " not decoded")
  else:
    c.kind = ockUnknown
    gap("unknown command letter 0x" & c.letter.int64.toHex(2))

proc parseGameObjUpdateImpl*(msg: string;
                            modelTypes: openArray[BaseModelType];
                            classes: openArray[ClassLayout];
                            beamVfx: openArray[uint16];
                            flag10Mask: uint64;
                            flag10Sites: var int;
                            f8ShapeMask: uint64;
                            f8Sites: var int;
                            mvMask: uint64;
                            mvSites: var int;
                            cnMask: uint64 = 0): ObjUpdate =
  result.winF10 = flag10Mask
  result.winF8 = f8ShapeMask
  result.winCn = cnMask
  result.winMv = mvMask
  if msg.len < CnwHeaderSize or byte(msg[0].ord) != GouServerToClient or
      byte(msg[1].ord) != GouMajor or byte(msg[2].ord) != GouMinor:
    raise newException(LegacyProtocolError,
                       "not a GameObjUpdate 0x50/0x05/0x01 message")
  var r = initCNWReader(msg)
  var site = 0
  var f8 = 0
  var mv = 0
  var cn = 0
  result.complete = true
  while r.bodyPos < r.body.len:
    var c = ObjCommand(letter: r.readByte(), decoded: true)
    try:
      # Two bits per flag10 site — items/placeables: 0 the five-BOOL
      # walk, 1 six, 2 zero (the *0xa0-null body the writer skips);
      # doors: 0 one BOOL, 1 two, 2 none. Two bits per f80000
      # site: 0 base (the wire's BOOL-led shape), 1 the partner flip,
      # 2 the writes-nothing path. One bit per item-create site: the
      # bare-strRef name (the writer's *0xa0-null path — no name bits).
      let f10 = int((flag10Mask shr (2 * site)) and 3'u64)
      let shape = int((f8ShapeMask shr (2 * f8)) and 3'u64)
      let mvOn = ((mvMask shr mv) and 1'u64) == 1'u64
      let cnOn = ((cnMask shr cn) and 1'u64) == 1'u64
      parseCommand(r, c, modelTypes, classes, beamVfx, f10, shape, mvOn,
                   cnOn)
      # Site indexing is structural — the flag10/f80000/mv/create-name
      # dimensions count their sites whether or not the chosen shape
      # emits fields, so the indexing stays stable across assignments.
      if (c.flags and UpdFlag10) != 0 and
          c.objType in {GouTypeItem, GouTypePlaceable, GouTypeDoor}:
        inc site
      if (c.letter == LCreate and c.objType == GouTypePlaceable) or
          ((c.flags and UpdFlag80000) != 0 and
           c.objType != GouTypeCreature):
        inc f8
      if (c.flags and UpdMovement) != 0 and
          c.objType in {GouTypeItem, GouTypePlaceable}:
        inc mv
      if c.letter == LCreate and c.objType == GouTypeItem:
        inc cn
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
  flag10Sites = site
  f8Sites = f8
  mvSites = mv
  if result.complete:
    # A final bit index of 0 means the last bit byte is completely used.
    let total = if r.bitHeader == 0'u64: 8 * r.bits.len
                else: 8 * (r.bits.len - 1) + int(r.bitHeader)
    if 8 * r.bitByteIdx + r.bitIdx != total:
      result.complete = false
      result.stopReason = "bit buffer not consumed exactly: " &
          $(total - (8 * r.bitByteIdx + r.bitIdx)) & " bits left"

proc betterRun(a, b: ObjUpdate): ObjUpdate =
  ## The run that got further wins: complete first, then more commands.
  if a.complete: a
  elif b.complete: b
  elif b.commands.len > a.commands.len: b
  else: a

iterator shapeEdits(count, dist: int): uint64 =
  ## Two-bit-per-site shape masks: exactly `dist` sites set to a
  ## non-base shape (1 = the partner/six shape, 2 = the no-body shape),
  ## sites ascending, shapes ascending within a site.
  case dist
  of 0:
    yield 0'u64
  of 1:
    for i in 0 ..< count:
      for s in 1'u64 .. 2'u64:
        yield s shl (2 * i)
  of 2:
    for i in 0 ..< count:
      for si in 1'u64 .. 2'u64:
        let a = si shl (2 * i)
        for j in i + 1 ..< count:
          for sj in 1'u64 .. 2'u64:
            yield a or (sj shl (2 * j))
  of 3:
    for i in 0 ..< count:
      for si in 1'u64 .. 2'u64:
        let a = si shl (2 * i)
        for j in i + 1 ..< count:
          for sj in 1'u64 .. 2'u64:
            let b = a or (sj shl (2 * j))
            for k in j + 1 ..< count:
              for sk in 1'u64 .. 2'u64:
                yield b or (sk shl (2 * k))
  of 4:
    for i in 0 ..< count:
      for si in 1'u64 .. 2'u64:
        let a = si shl (2 * i)
        for j in i + 1 ..< count:
          for sj in 1'u64 .. 2'u64:
            let b = a or (sj shl (2 * j))
            for k in j + 1 ..< count:
              for sk in 1'u64 .. 2'u64:
                let c = b or (sk shl (2 * k))
                for m in k + 1 ..< count:
                  for sm in 1'u64 .. 2'u64:
                    yield c or (sm shl (2 * m))
  of 5:
    for i in 0 ..< count:
      for si in 1'u64 .. 2'u64:
        let a = si shl (2 * i)
        for j in i + 1 ..< count:
          for sj in 1'u64 .. 2'u64:
            let b = a or (sj shl (2 * j))
            for k in j + 1 ..< count:
              for sk in 1'u64 .. 2'u64:
                let c = b or (sk shl (2 * k))
                for m in k + 1 ..< count:
                  for sm in 1'u64 .. 2'u64:
                    let d = c or (sm shl (2 * m))
                    for n in m + 1 ..< count:
                      for sn in 1'u64 .. 2'u64:
                        yield d or (sn shl (2 * n))
  else:
    discard

iterator bitEdits(count, dist: int): uint64 =
  ## One-bit-per-site masks: exactly `dist` sites set, ascending.
  case dist
  of 0:
    yield 0'u64
  of 1:
    for i in 0 ..< count:
      yield 1'u64 shl i
  of 2:
    for i in 0 ..< count:
      let a = 1'u64 shl i
      for j in i + 1 ..< count:
        yield a or (1'u64 shl j)
  else:
    discard

proc sweepFlag10(msg: string;
                 modelTypes: openArray[BaseModelType];
                 classes: openArray[ClassLayout];
                 beamVfx: openArray[uint16];
                 f8ShapeMask: uint64;
                 cnMask: uint64 = 0;
                 deep = false): ObjUpdate =
  ## The flag10 shape sweep: the all-five pass, then six/zero edits over
  ## the site assignments — one and two sites, then (with `deep`) three
  ## to five sites under a larger trial budget. Width grows with the
  ## best run's site count. With `f8ShapeMask` set the f80000 sites
  ## decode their per-site shapes; with `cnMask` set the item creates
  ## decode the bare-strRef name at their masked sites.
  var sites = 0
  var f8s = 0
  var mvs = 0
  var best = parseGameObjUpdateImpl(msg, modelTypes, classes, beamVfx,
                                    0'u64, sites, f8ShapeMask, f8s,
                                    0'u64, mvs, cnMask)
  if best.complete:
    return best
  var width = sites
  var trials = 0
  var cap = 1024
  var dists = 1 .. 2
  if deep:
    cap = 40000
    dists = 1 .. 5
  while width <= 12 and trials < cap:
    var nextWidth = width
    block tier:
      for dist in dists:
        for mask in shapeEdits(width, dist):
          inc trials
          var s = 0
          var fs = 0
          var ms = 0
          let run = parseGameObjUpdateImpl(msg, modelTypes, classes, beamVfx,
                                           mask, s, f8ShapeMask, fs,
                                           0'u64, ms, cnMask)
          if run.complete:
            return run
          if s > nextWidth: nextWidth = s
          best = betterRun(best, run)
          if best.complete:
            return best
          if trials >= cap:
            break tier
    if nextWidth == width:
      break
    width = nextWidth
  best

proc parseGameObjUpdate*(msg: string;
                         modelTypes: openArray[BaseModelType] = KnownBaseModelTypes;
                         classes: openArray[ClassLayout] = KnownClassLayouts;
                         beamVfx: openArray[uint16] = KnownBeamVfx): ObjUpdate =
  ## Decode a server `GameObjUpdate` (0x50/0x05/0x01) command stream.
  ## Raises `LegacyProtocolError` for any other message. An inventory slot
  ## add stops unless `modelTypes` has its base item, and a class sheet
  ## unless `classes` has each of its classes.
  ##
  ## Each item/placeable flag10 site is a wire-invisible shape choice —
  ## five BOOLs, six, or zero (the *0xa0-null body the writer skips,
  ## 5c9793) — and each door flag10 site one of one BOOL, two (the
  ## +0x3d4 != 0 walk, 5c9427/5c9757), or none — and each f80000 site
  ## a wire-invisible choice among the
  ## BOOL-led pair (set/clear, sharing the dword bytes) and the
  ## writes-nothing path (5c992c) — so a frame that stops on a
  ## non-truncation layout gap is re-parsed over the per-site
  ## assignments (flag10 edits go one to two sites at a time, width
  ## growing with the best run's site count; f80000 edits one to three
  ## sites, capped); a completing run wins, else the run that decoded
  ## more commands. A tier that gains no commands means every
  ## assignment died at the same cut, and the search stops there.
  var sites = 0
  var f8s = 0
  var mvs = 0
  var best = parseGameObjUpdateImpl(msg, modelTypes, classes, beamVfx,
                                    0'u64, sites, 0'u64, f8s, 0'u64, mvs)
  if best.complete:
    return best
  let baseLen = best.commands.len
  best = betterRun(best, sweepFlag10(msg, modelTypes, classes, beamVfx, 0'u64))
  if best.complete:
    return best
  # The deep flag10 repair runs only when the shallow sweep improved on
  # the base pass — a fragment cut improves under no assignment, so cut
  # frames never pay for the deep tiers; a frame whose ledger closes
  # only under several per-site choices (cbt_1/atk_1 close at three
  # zero and two six sites) does.
  if best.commands.len > baseLen:
    best = betterRun(best, sweepFlag10(msg, modelTypes, classes, beamVfx,
                                       0'u64, deep = true))
    if best.complete:
      return best
  # The f80000 shape edits: cheap tiers first — singles, then pairs;
  # triples only for small site counts so the enumeration stays bounded.
  # A tier that cannot decode more commands than the one before it means
  # every assignment dies at the same cut — a fragment's signature — and
  # deeper tiers are skipped, so cut frames stay cheap while real shape
  # ambiguities keep searching.
  var f8Count = f8s
  for dist in 1 .. 3:
    if f8Count < 1 or f8Count > 16:
      break
    if dist > 2 and f8Count > 10:
      break
    var tierBest = best
    for mask in shapeEdits(f8Count, dist):
      let run = sweepFlag10(msg, modelTypes, classes, beamVfx, mask)
      if run.complete:
        return run
      best = betterRun(best, run)
      if best.complete:
        return best
    if best.commands.len <= tierBest.commands.len:
      break
  # The item-create bare-name edits (the writer's *0xa0-null path — no
  # name bits, the strRef dword raw): singles then pairs, each combined
  # with the f80000 masks (bare names shift the bit stream the same way
  # the flag10/f80000 shapes do — cast_8 closes at two bare creates plus
  # one f80000 partner) and the flag10 sweep, improvement-gated per
  # tier. Site counts are recounted from the best run's decoded commands
  # each tier — a bare name on an early create is what exposes the later
  # creates (cast_8's second bare site is only visible after the first
  # improved the run).
  for cnDist in 1 .. 2:
    var cnCount = 0
    var f8Count2 = 0
    for c in best.commands:
      if c.letter == LCreate and c.objType == GouTypeItem:
        inc cnCount
      if (c.letter == LCreate and c.objType == GouTypePlaceable) or
          ((c.flags and UpdFlag80000) != 0 and c.objType != GouTypeCreature):
        inc f8Count2
    if cnCount < 1 or cnCount > 12:
      break
    var tierBest = best
    for cnMaskBit in bitEdits(cnCount, cnDist):
      block cnMaskBlock:
        # every f80000 edit depth runs under every create mask: cast_8
        # closes only at a bare-create pair × an f80000 pair × a flag10
        # single, and the intermediate depths improve nothing for it.
        for f8Dist in 0 .. 2:
          if f8Dist > 0 and (f8Count2 < 1 or f8Count2 > 16):
            break
          if f8Dist > 1 and f8Count2 > 10:
            break
          for f8MaskBit in shapeEdits(f8Count2, f8Dist):
            let run = sweepFlag10(msg, modelTypes, classes, beamVfx,
                                  f8MaskBit, cnMaskBit)
            if run.complete:
              return run
            best = betterRun(best, run)
            if best.complete:
              return best
    if best.commands.len <= tierBest.commands.len:
      break
  # The deep joint tail: every ladder above pairs only shallow flag10
  # edits (one to two sites) with the f80000/create-name masks — the deep
  # flag10 tiers run alone, under zero masks. A frame whose per-command
  # byte layout closes but whose final bit count only balances under
  # several deep flag10 edits AND an f80000 partner pair together
  # (cbt_0/atk_0 2027-01-01: zeros at four sites beside the partner pair,
  # the two item bare-name creates) sits between the ladders. This pass
  # walks the deep flag10 space under every f80000 shape pair, create
  # names pinned to the winner's choice, trial-capped — frames that close
  # above never reach it.
  var f10Count = 0
  var jf8Count = 0
  for c in best.commands:
    if (c.flags and UpdFlag10) != 0 and
        c.objType in {GouTypeItem, GouTypePlaceable, GouTypeDoor}:
      inc f10Count
    if (c.letter == LCreate and c.objType == GouTypePlaceable) or
        ((c.flags and UpdFlag80000) != 0 and c.objType != GouTypeCreature):
      inc jf8Count
  if f10Count in 1 .. 12 and jf8Count in 1 .. 16:
    var jTrials = 0
    block jointTail:
      for jF10Dist in 1 .. 5:
        for jF10Mask in shapeEdits(f10Count, jF10Dist):
          for jF8Dist in 0 .. 2:
            if jF8Dist > 1 and jf8Count > 10:
              break
            for jF8Mask in shapeEdits(jf8Count, jF8Dist):
              inc jTrials
              var s = 0
              var fs = 0
              var ms = 0
              let run = parseGameObjUpdateImpl(msg, modelTypes, classes,
                  beamVfx, jF10Mask, s, jF8Mask, fs, 0'u64, ms, best.winCn)
              if run.complete:
                return run
              best = betterRun(best, run)
              if jTrials >= 400000:
                break jointTail
  best
