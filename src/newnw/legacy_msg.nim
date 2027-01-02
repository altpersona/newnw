## Stock NWN:EE 8193.37.17 CNWMessage builders and parsers (M3.5 WP1).
## Every layout below was read from the unstripped `nwserver-linux` /
## `nwmain-linux` binaries (`SendServerToPlayer*`, `SendPlayerToServer*`,
## `HandlePlayerToServer*`). See `formats/legacy-protocol.md`.
##
## Gameplay messages on major 0x02 (login), 0x03 (module), 0x04 (area),
## 0x06 (input/move), 0x09 (chat), 0x11 (char list), 0x14 (dialog) and
## 0x31 (play-module char list).

import ./legacy_cnw

export legacy_cnw

const
  DirClientToServer* = 0x70'u8
  DirServerToClient* = 0x50'u8

  MajorServerStatus* = 0x01'u8
  MajorLogin* = 0x02'u8
  MajorModule* = 0x03'u8
  MajorArea* = 0x04'u8
  MajorInput* = 0x06'u8
  MajorChat* = 0x09'u8
  MajorCharList* = 0x11'u8
  MajorDialog* = 0x14'u8
  MajorPlayModuleCharacterList* = 0x31'u8

  ObjectIdInvalid* = 0x7F000000'u32
  ObjectIdListTypeMask* = 0x80000000'u32

proc emptyMessage*(direction, major, minor: byte): string =
  ## A message with no CNWMessage buffer: the client/server wrappers pass
  ## NULL/len 0 and CNetLayer sends the 3-byte tag only.
  result = newString(3)
  result[0] = char(direction)
  result[1] = char(major)
  result[2] = char(minor)

proc requireHeader(msg: string; direction, major, minor: byte;
                   allowEmpty = false) =
  if msg.len == 3:
    if not allowEmpty:
      raise newException(LegacyProtocolError,
        "unexpected empty message " & $major & "/" & $minor)
    if byte(msg[0].ord) != direction or byte(msg[1].ord) != major or
        byte(msg[2].ord) != minor:
      raise newException(LegacyProtocolError, "message header mismatch")
  elif msg.len < CnwHeaderSize:
    raise newException(LegacyProtocolError,
      "message too short: " & $msg.len)
  else:
    if byte(msg[0].ord) != direction or byte(msg[1].ord) != major or
        byte(msg[2].ord) != minor:
      raise newException(LegacyProtocolError,
        "message header mismatch: got " & $byte(msg[0].ord) & "/" &
        $byte(msg[1].ord) & "/" & $byte(msg[2].ord) & ", want " & $direction &
        "/" & $major & "/" & $minor)

proc writeObjectIdServer*(w: var CNWWriter; id: uint32) =
  ## Mirrors CNWSMessage::WriteOBJECTIDServer: invalid id 0x7f000000 is
  ## written raw; every other id is ORed with LISTTYPE_MASK (0x80000000).
  let wire = if id == ObjectIdInvalid: id else: id or ObjectIdListTypeMask
  w.writeDword(wire, 32)

proc readObjectIdServer*(r: var CNWReader): uint32 =
  ## Mirrors CNWSMessage::ReadOBJECTIDServer (masks LISTTYPE_MASK).
  r.readDword(32) and not ObjectIdListTypeMask

proc writeObjectIdClient*(w: var CNWWriter; id: uint32) =
  ## Mirrors CNWCMessage::WriteOBJECTIDClient / the server's raw 4-byte
  ## OBJECTIDClient reads: raw little-endian object id, no mask.
  w.writeDword(id, 32)

proc readObjectIdClient*(r: var CNWReader): uint32 =
  r.readDword(32)

# ---------------------------------------------------------------------------
# Login — major 0x02

proc loginLocalCharacter*(raw: openArray[byte]): string =
  ## SendPlayerToServerLogin_LoginLocalCharacter(uchar*, uint): minor 0x13.
  var w = initCNWWriter(DirClientToServer, MajorLogin, 0x13)
  w.writeDword(uint32(raw.len), 32)
  w.writeVoidPtr(raw)
  result = w.finish()

proc loginDmCharacter*(raw: openArray[byte]): string =
  ## SendPlayerToServerLogin_LoginDMCharacter(uchar*, uint): minor 0x04.
  var w = initCNWWriter(DirClientToServer, MajorLogin, 0x04)
  w.writeDword(uint32(raw.len), 32)
  w.writeVoidPtr(raw)
  result = w.finish()

proc loginServerCharacter*(resref: string; variant = 0): string =
  ## SendPlayerToServerLogin_LoginServerCharacter(CResRef, int, int).
  ## variant 0 -> minor 0x02, 1 -> minor 0x0e, 2 -> minor 0x11.
  let minor =
    case variant
    of 0: 0x02'u8
    of 1: 0x0E'u8
    of 2: 0x11'u8
    else: raise newException(LegacyProtocolError,
      "unknown loginServerCharacter variant " & $variant)
  var w = initCNWWriter(DirClientToServer, MajorLogin, minor)
  w.writeCResRef(resref, CnwResRefLen)
  result = w.finish()

proc loginCharacterResponse*(ok: bool): string =
  ## SendPlayerToServerLogin_CharacterResponse(int): minor 0x0b, BOOL.
  var w = initCNWWriter(DirClientToServer, MajorLogin, 0x0B)
  w.writeBool(ok)
  result = w.finish()

proc loginWaypointResponse*(name: string): string =
  ## SendPlayerToServerLogin_LoginWaypointResponce(CExoString): minor 0x0d.
  var w = initCNWWriter(DirClientToServer, MajorLogin, 0x0D)
  w.writeCExoString(name, 32)
  result = w.finish()

proc loginIfoCharacter*(): string =
  ## SendPlayerToServerLogin_LoginIFOCharacter: minor 0x0f, no body.
  emptyMessage(DirClientToServer, MajorLogin, 0x0F)

proc loginConfirm*(): string =
  ## SendServerToPlayerLogin_Confirm: major 0x02 minor 0x05, no body.
  emptyMessage(DirServerToClient, MajorLogin, 0x05)

proc loginGetWaypoint*(): string =
  ## SendServerToPlayerLogin_GetWaypoint: major 0x02 minor 0x0c, no body.
  emptyMessage(DirServerToClient, MajorLogin, 0x0C)

proc loginNeedCharacter*(): string =
  ## SendServerToPlayerLogin_NeedCharacter: minor 0x10, no body.
  emptyMessage(DirServerToClient, MajorLogin, 0x10)

proc loginFail*(errorCode: uint32): string =
  ## SendServerToPlayerLogin_Fail: major 0x02 minor 0x12, DWORD error.
  var w = initCNWWriter(DirServerToClient, MajorLogin, 0x12)
  w.writeDword(errorCode, 32)
  result = w.finish()

type
  LoginServerReplyKind* = enum
    lsrConfirm, lsrGetWaypoint, lsrNeedCharacter, lsrFail

  LoginServerReply* = object
    kind*: LoginServerReplyKind
    errorCode*: uint32

proc parseLoginServer*(msg: string): LoginServerReply =
  if msg.len == 3 and byte(msg[0].ord) == DirServerToClient and
      byte(msg[1].ord) == MajorLogin:
    case byte(msg[2].ord)
    of 0x05: return LoginServerReply(kind: lsrConfirm)
    of 0x0C: return LoginServerReply(kind: lsrGetWaypoint)
    of 0x10: return LoginServerReply(kind: lsrNeedCharacter)
    else: discard
  requireHeader(msg, DirServerToClient, MajorLogin, 0x12)
  var r = initCNWReader(msg)
  result = LoginServerReply(kind: lsrFail, errorCode: r.readDword(32))

proc parseLoginClient*(msg: string): tuple[minor: byte, raw: seq[byte],
                                                     resref: string, flag: bool] =
  ## Server-side decode of the client login messages (major 0x02).
  if msg.len < 3:
    raise newException(LegacyProtocolError, "login message too short")
  if byte(msg[0].ord) != DirClientToServer or byte(msg[1].ord) != MajorLogin:
    raise newException(LegacyProtocolError, "not a client login message")
  result.minor = byte(msg[2].ord)
  case result.minor
  of 0x01, 0x04, 0x13:
    var r = initCNWReader(msg)
    let n = int(r.readDword(32))
    result.raw = r.readVoidPtr(n)
  of 0x02, 0x0E, 0x11:
    var r = initCNWReader(msg)
    result.resref = r.readCResRef(CnwResRefLen)
  of 0x0B:
    var r = initCNWReader(msg)
    result.flag = r.readBool()
  of 0x0D:
    var r = initCNWReader(msg)
    result.resref = r.readCExoString(32)
  of 0x0F:
    if msg.len != 3:
      raise newException(LegacyProtocolError, "IFO login must be empty")
  else:
    raise newException(LegacyProtocolError,
      "unknown login minor " & $result.minor)

# ---------------------------------------------------------------------------
# Character list — major 0x11

proc requestServerCharacterList*(): string =
  ## SendPlayerToServer_RequestServerCharacterList: minor 0x01, no body.
  emptyMessage(DirClientToServer, MajorCharList, 0x01)

proc requestCharacterListUpdate*(byteVal: uint8; resref: string): string =
  ## SendPlayerToServer_RequestCharacterListUpdate(uchar, CResRef): minor
  ## 0x03, BYTE + CResRef(16).
  var w = initCNWWriter(DirClientToServer, MajorCharList, 0x03)
  w.writeByte(byteVal, 8)
  w.writeCResRef(resref, CnwResRefLen)
  result = w.finish()

proc parseCharListRequest*(msg: string):
    tuple[minor: byte, byteVal: uint8, resref: string] =
  if msg.len < 3:
    raise newException(LegacyProtocolError, "char list message too short")
  if byte(msg[0].ord) != DirClientToServer or byte(msg[1].ord) != MajorCharList:
    raise newException(LegacyProtocolError, "not a client char list message")
  result.minor = byte(msg[2].ord)
  case result.minor
  of 0x01:
    if msg.len != 3:
      raise newException(LegacyProtocolError,
        "RequestServerCharacterList must be empty")
  of 0x03:
    var r = initCNWReader(msg)
    result.byteVal = r.readByte(8)
    result.resref = r.readCResRef(CnwResRefLen)
  else:
    raise newException(LegacyProtocolError,
      "unknown char list minor " & $result.minor)

type
  CharListClass* = object
    classId*: int32
    level*: uint8

  CharListEntry* = object
    ## Per-entry layout emitted by SendServerToPlayerCharList:
    ## CExoLocString (TURD_FirstName), CExoLocString (TURD_LastName),
    ## CResRef (character resref), BYTE, WORD (PM_PortraitId),
    ## CResRef (PM_Portrait), BYTE class count, then (INT, BYTE) pairs
    ## (QBMultiClass, ClassLevel).
    firstName*: CExoLocString
    lastName*: CExoLocString
    resref*: string
    byteA*: uint8
    portraitId*: uint16
    portrait*: string
    classes*: seq[CharListClass]

  CharListResponse* = object
    entries*: seq[CharListEntry]

proc parseCharListResponse*(msg: string): CharListResponse =
  requireHeader(msg, DirServerToClient, MajorCharList, 0x02)
  var r = initCNWReader(msg)
  let count = r.readWord(16)
  for i in 0 ..< int(count):
    var e: CharListEntry
    e.firstName = r.readCExoLocString()
    e.lastName = r.readCExoLocString()
    e.resref = r.readCResRef(CnwResRefLen)
    e.byteA = r.readByte(8)
    e.portraitId = r.readWord(16)
    e.portrait = r.readCResRef(CnwResRefLen)
    let n = int(r.readByte(8))
    for j in 0 ..< n:
      e.classes.add CharListClass(classId: r.readInt(32), level: r.readByte(8))
    result.entries.add e

# ---------------------------------------------------------------------------
# Enter/module/area — majors 0x03, 0x04, 0x31

proc moduleLoaded*(): string =
  ## SendPlayerToServerModule_ModuleLoaded: major 0x03 minor 0x02.
  emptyMessage(DirClientToServer, MajorModule, 0x02)

proc runModule*(): string =
  ## SendPlayerToServerModule_RunModule: major 0x03 minor 0x07.
  emptyMessage(DirClientToServer, MajorModule, 0x07)

proc areaLoaded*(): string =
  ## SendPlayerToServerArea_AreaLoaded: major 0x04 minor 0x03.
  emptyMessage(DirClientToServer, MajorArea, 0x03)

proc playModuleCharListStart*(): string =
  ## SendPlayerToServerPlayModuleCharacterList_Start: major 0x31 minor 0x01.
  emptyMessage(DirClientToServer, MajorPlayModuleCharacterList, 0x01)

proc playModuleCharListStop*(): string =
  ## SendPlayerToServerPlayModuleCharacterList_Stop: major 0x31 minor 0x02.
  emptyMessage(DirClientToServer, MajorPlayModuleCharacterList, 0x02)

proc playModuleCharListResponse*(ok: bool; value: uint32): string =
  ## SendServerToPlayerPlayModuleCharacterListResponse: major 0x31 minor
  ## 0x03, BOOL + DWORD.
  var w = initCNWWriter(DirServerToClient, MajorPlayModuleCharacterList, 0x03)
  w.writeBool(ok)
  w.writeDword(value, 32)
  result = w.finish()

proc parsePlayModuleCharListResponse*(msg: string):
    tuple[ok: bool, value: uint32] =
  requireHeader(msg, DirServerToClient, MajorPlayModuleCharacterList, 0x03)
  var r = initCNWReader(msg)
  result.ok = r.readBool()
  result.value = r.readDword(32)

proc isEmptyClientCombatMessage*(msg: string; major, minor: byte): bool =
  ## True when msg is the exact 3-byte empty tag for (major, minor).
  msg.len == 3 and byte(msg[0].ord) == DirClientToServer and
    byte(msg[1].ord) == major and byte(msg[2].ord) == minor

# ---------------------------------------------------------------------------
# Input/move — major 0x06

proc inputWalkToWayPoint*(objectId: uint32; x, y, z: float32;
                          byteA: uint8; boolA, boolB: bool; byteB: uint8;
                          targetId: uint32): string =
  ## SendPlayerToServerInput_WalkToWayPoint: minor 0x01. Fields in order:
  ## OBJECTIDClient, FLOAT x/y/z, BYTE, BOOL, BOOL, BYTE, OBJECTIDClient.
  var w = initCNWWriter(DirClientToServer, MajorInput, 0x01)
  w.writeObjectIdClient(objectId)
  w.writeFloat(x)
  w.writeFloat(y)
  w.writeFloat(z)
  w.writeByte(byteA, 8)
  w.writeBool(boolA)
  w.writeBool(boolB)
  w.writeByte(byteB, 8)
  w.writeObjectIdClient(targetId)
  result = w.finish()

proc inputDriveControl*(x, y: float32; objectId: uint32; word12: uint16;
                        byteA, byteB: uint8): string =
  ## SendPlayerToServerInput_DriveControl: minor 0x1d. Fields: FLOAT x/y,
  ## OBJECTIDClient, 12-bit WORD, BYTE, BYTE.
  var w = initCNWWriter(DirClientToServer, MajorInput, 0x1D)
  w.writeFloat(x)
  w.writeFloat(y)
  w.writeObjectIdClient(objectId)
  w.writeWord(word12, 12)
  w.writeByte(byteA, 8)
  w.writeByte(byteB, 8)
  result = w.finish()

type
  WalkToWayPoint* = object
    objectId*: uint32
    x*, y*, z*: float32
    byteA*: uint8
    boolA*, boolB*: bool
    byteB*: uint8
    targetId*: uint32

  DriveControl* = object
    x*, y*: float32
    objectId*: uint32
    word12*: uint16
    byteA*, byteB*: uint8

proc parseWalkToWayPoint*(msg: string): WalkToWayPoint =
  requireHeader(msg, DirClientToServer, MajorInput, 0x01)
  var r = initCNWReader(msg)
  result.objectId = r.readObjectIdClient()
  result.x = r.readFloat()
  result.y = r.readFloat()
  result.z = r.readFloat()
  result.byteA = r.readByte(8)
  result.boolA = r.readBool()
  result.boolB = r.readBool()
  result.byteB = r.readByte(8)
  result.targetId = r.readObjectIdClient()

proc parseDriveControl*(msg: string): DriveControl =
  requireHeader(msg, DirClientToServer, MajorInput, 0x1D)
  var r = initCNWReader(msg)
  result.x = r.readFloat()
  result.y = r.readFloat()
  result.objectId = r.readObjectIdClient()
  result.word12 = r.readWord(12)
  result.byteA = r.readByte(8)
  result.byteB = r.readByte(8)

proc inputAttack*(targetId: uint32): string =
  ## SendPlayerToServerInput minor 0x02 (`HandlePlayerToServerInputMessage`
  ## 6655b0 → `AddAttackActions(target, 0, 1, 0)`): one OBJECTIDServer.
  var w = initCNWWriter(DirClientToServer, MajorInput, 0x02)
  w.writeObjectIdServer(targetId)
  result = w.finish()

proc inputUseTalentOnObject*(spellId: uint32; targetId: uint32;
                             byteA: uint8 = 0): string =
  ## SendPlayerToServerInput minor 0x23, talent on object. Writer truth
  ## (case 0x23 of `HandlePlayerToServerInputMessage` 6655b0, RE
  ## 2027-01-01): DWORD spell id — a spells.2da row, gated server-side
  ## on `CNWSpellArray::GetSpell` — BYTE (passed through to the talent
  ## action), BYTE flags: bit0 target object id present, bit1 the x/y/z
  ## floats present. This variant sets bit0 only.
  var w = initCNWWriter(DirClientToServer, MajorInput, 0x23)
  w.writeDword(spellId)
  w.writeByte(byteA, 8)
  w.writeByte(1'u8, 8)
  w.writeObjectIdServer(targetId)
  result = w.finish()

proc inputUseTalentAtLocation*(spellId: uint32; x, y, z: float32;
                               byteA: uint8 = 0): string =
  ## minor 0x23 position variant (flags bit1 only): the three floats
  ## ride the wire only with the flag set (server truth 66651b — the
  ## reads are skipped otherwise, and leftover bytes fail the
  ## underflow check, rejecting the message silently).
  var w = initCNWWriter(DirClientToServer, MajorInput, 0x23)
  w.writeDword(spellId)
  w.writeByte(byteA, 8)
  w.writeByte(2'u8, 8)
  w.writeFloat(x)
  w.writeFloat(y)
  w.writeFloat(z)
  result = w.finish()

type
  Attack* = object
    targetId*: uint32

  UseTalentOnObject* = object
    spellId*: uint32
    byteA*: uint8
    targetId*: uint32

  UseTalentAtLocation* = object
    spellId*: uint32
    byteA*: uint8
    x*, y*, z*: float32

proc parseAttack*(msg: string): Attack =
  requireHeader(msg, DirClientToServer, MajorInput, 0x02)
  var r = initCNWReader(msg)
  result.targetId = r.readObjectIdServer()

proc parseUseTalentOnObject*(msg: string): UseTalentOnObject =
  requireHeader(msg, DirClientToServer, MajorInput, 0x23)
  var r = initCNWReader(msg)
  result.spellId = r.readDword()
  result.byteA = r.readByte(8)
  let flags = r.readByte(8)
  if (flags and 1'u8) == 0'u8:
    raise newException(LegacyProtocolError,
                       "not a talent-on-object input (flags bit0 clear)")
  result.targetId = r.readObjectIdServer()

proc parseUseTalentAtLocation*(msg: string): UseTalentAtLocation =
  requireHeader(msg, DirClientToServer, MajorInput, 0x23)
  var r = initCNWReader(msg)
  result.spellId = r.readDword()
  result.byteA = r.readByte(8)
  let flags = r.readByte(8)
  if (flags and 2'u8) == 0'u8:
    raise newException(LegacyProtocolError,
                       "not a talent-at-location input (flags bit1 clear)")
  result.x = r.readFloat()
  result.y = r.readFloat()
  result.z = r.readFloat()

# ---------------------------------------------------------------------------
# Chat — major 0x09

proc chatTalk*(text: string): string =
  ## SendPlayerToServerChat_Talk: major 0x09 minor 0x01, CExoString.
  var w = initCNWWriter(DirClientToServer, MajorChat, 0x01)
  w.writeCExoString(text, 32)
  result = w.finish()

proc chatShout*(text: string): string =
  ## SendPlayerToServerChat_Shout: minor 0x02, CExoString.
  var w = initCNWWriter(DirClientToServer, MajorChat, 0x02)
  w.writeCExoString(text, 32)
  result = w.finish()

proc chatWhisper*(text: string): string =
  ## SendPlayerToServerChat_Whisper: minor 0x03, CExoString.
  var w = initCNWWriter(DirClientToServer, MajorChat, 0x03)
  w.writeCExoString(text, 32)
  result = w.finish()

proc chatTell*(targetId: uint32; text: string): string =
  ## SendPlayerToServerChat_Tell: minor 0x04, BOOL(false) + DWORD target +
  ## CExoString.
  var w = initCNWWriter(DirClientToServer, MajorChat, 0x04)
  w.writeBool(false)
  w.writeDword(targetId, 32)
  w.writeCExoString(text, 32)
  result = w.finish()

proc chatParty*(text: string): string =
  ## SendPlayerToServerChat_Party: minor 0x06, CExoString.
  var w = initCNWWriter(DirClientToServer, MajorChat, 0x06)
  w.writeCExoString(text, 32)
  result = w.finish()

proc chatDm*(text: string): string =
  ## SendPlayerToServerChat_DungeonMaster: minor 0x0e, CExoString.
  var w = initCNWWriter(DirClientToServer, MajorChat, 0x0E)
  w.writeCExoString(text, 32)
  result = w.finish()

proc chatServerTalk*(speakerId: uint32; text: string): string =
  ## SendServerToPlayerChat_Talk: major 0x09 minor 0x01,
  ## WriteOBJECTIDServer + CExoString.
  var w = initCNWWriter(DirServerToClient, MajorChat, 0x01)
  w.writeObjectIdServer(speakerId)
  w.writeCExoString(text, 32)
  result = w.finish()

type
  ChatClientMessage* = object
    minor*: byte
    text*: string
    tellTarget*: uint32
    hasTellTarget*: bool

proc parseChatClient*(msg: string): ChatClientMessage =
  if msg.len < 4:
    raise newException(LegacyProtocolError, "chat message too short")
  if byte(msg[0].ord) != DirClientToServer or byte(msg[1].ord) != MajorChat:
    raise newException(LegacyProtocolError, "not a client chat message")
  result.minor = byte(msg[2].ord)
  var r = initCNWReader(msg)
  case result.minor
  of 0x01, 0x02, 0x03, 0x06, 0x0E:
    result.text = r.readCExoString(32)
  of 0x04:
    discard r.readBool()
    result.tellTarget = r.readDword(32)
    result.hasTellTarget = true
    result.text = r.readCExoString(32)
  else:
    raise newException(LegacyProtocolError,
      "unknown chat minor " & $result.minor)

proc parseServerChat*(msg: string): tuple[speakerId: uint32,
                                                     text: string] =
  requireHeader(msg, DirServerToClient, MajorChat, 0x01)
  var r = initCNWReader(msg)
  result.speakerId = r.readObjectIdServer()
  result.text = r.readCExoString(32)

proc inputDialog*(targetId: uint32): string =
  ## SendPlayerToServerInput_Dialog: major 0x06 minor 0x08, one OBJECTID.
  var w = initCNWWriter(DirClientToServer, MajorInput, 0x08)
  w.writeObjectIdClient(targetId)
  result = w.finish()

type
  InputDialog* = object
    targetId*: uint32

proc parseInputDialog*(msg: string): InputDialog =
  requireHeader(msg, DirClientToServer, MajorInput, 0x08)
  var r = initCNWReader(msg)
  result.targetId = r.readObjectIdClient()

# ---------------------------------------------------------------------------
# Enter area — major 0x04

type
  AreaTile* = object
    ## One `CNWTileSet` tile record from `PackAreaIntoMessage`'s tile grid
    ## (row-major, `tilesetWidth * tilesetHeight` entries):
    ## INT tile id, INT orientation, INT height, WORD flags, then
    ## flag-gated light/animation bytes.
    tileId*: int32
    orientation*: int32
    height*: int32
    flags*: uint16
    mainLight*: array[2, uint8]    # flags 0x01 / 0x02
    sourceLight*: array[2, uint8]  # always written
    lightingByte*: uint8           # flags 0x10
    animLoop*: array[3, uint8]     # flags 0x20 / 0x40 / 0x80

  AreaObjectRef* = object
    ## Entry in the area-object list written by PackAreaIntoMessage:
    ## OBJECTIDServer, x/y/z floats, BOOL, CExoLocString.
    id*: uint32
    x*, y*, z*: float32
    flag*: bool
    name*: CExoLocString

  AreaMapPin* = object
    ## `NW_MAP_PIN_*` script-variable pin: INT index, CExoString text,
    ## x/y/z floats.
    index*: int32
    text*: string
    x*, y*, z*: float32

  AreaSound* = object
    ## `CNWSSoundObject::PackIntoMessage`: OBJECTIDServer, three BOOLs,
    ## three BYTEs, FLOAT, DWORD, BYTE, DWORD, DWORD, two FLOATs, three
    ## BOOLs, five FLOATs, WORD resref count, count * CResRef(16).
    id*: uint32
    boolsA*: array[3, bool]
    bytesA*: array[3, uint8]
    floatA*: float32
    dwordA*: uint32
    byteB*: uint8
    dwordB*, dwordC*: uint32
    floatsB*: array[2, float32]
    boolsB*: array[3, bool]
    floatsC*: array[5, float32]
    resrefs*: seq[string]

  AreaLight* = object
    ## Placeable light entry: OBJECTIDServer, WORD (placeable+0x324), then
    ## 3 FLOATs (lights-on list) or 6 FLOATs (special-light list).
    id*: uint32
    word*: uint16
    floats*: array[6, float32]
    floatCount*: int

  AreaNode* = object
    ## Tileset extra node: BYTE kind, CExoString name, eight FLOATs.
    kind*: uint8
    name*: string
    values*: array[8, float32]

  AreaSnapshot* = object
    ## Full `SendServerToPlayerArea_ClientArea` (0x04/0x01) decoded:
    ## client prefix + `CNWSArea::PackAreaIntoMessage` payload.
    token*: int32
    x*, y*, z*, facing*: float32
    flag*: bool
    areaId*: uint32
    resref*: string
    areaFlag*: bool
    name*: CExoLocString
    # -- PackAreaIntoMessage header fields --------------------------------
    spawnX*, spawnY*, spawnZ*: int32  ## entry position truncated to ints
    areaFlags*: uint32                ## ARE "Flags"
    moonAmbientColor*: uint32
    moonDiffuseColor*: uint32
    moonLight*: array[3, float32]
    fieldA0*: uint32
    moonFogAmount*: uint8
    boolA8*: bool
    sunAmbientColor*: uint32
    sunDiffuseColor*: uint32
    sunLight*: array[3, float32]
    sunFogColor*: uint32
    sunFogAmount*: uint8
    sunShadows*: bool
    dayNightCycle*: bool
    moonShadows*: bool
    playerVsPlayer*: uint8
    bool100*: bool
    shadowOpacity*: uint8
    fogClipDist*: float32
    envAudio*: int32
    ambientBools*: array[3, bool]     ## ambient sound active/music flags
    ambientInts*: array[6, int32]     ## music/sound ids + delay/volume
    ambientBytes*: array[2, uint8]
    timeByte1*: uint8                 ## CNWSModule::GetTime outputs
    timeDword1*: uint32
    timeByte2*, timeByte3*, timeByte4*: uint8
    timeDword2*: uint32
    moduleByteA*, moduleByteB*: uint8
    areaByteE0*, areaByteE3*, areaByteE4*: uint8
    tilesetByte*: uint8               ## area tileset selector (0xff = none)
    tilesetBool*: bool                ## tileset override/present flag
    tilesetWidth*, tilesetHeight*: int32
    tileset*: string
    tilesetBool2*: bool               ## extra flag after tileset resref
    extraNodes*: seq[AreaNode]
    gridFlag*: bool
    tiles*: seq[AreaTile]
    areaObjects*: seq[AreaObjectRef]
    mapPins*: seq[AreaMapPin]
    sounds*: seq[AreaSound]
    lightsOnCount*: uint16
    lightsOn*: seq[AreaLight]
    specialLightCount*: uint16
    specialLights*: seq[AreaLight]
    tailWordA*, tailWordB*: uint16

proc parseAreaClientArea*(msg: string): AreaSnapshot =
  ## Parses the full 8193.37.17 Area_ClientArea message. A message ending
  ## right after the area name (the WP3 prefix-only fixture) returns with
  ## the extended fields left at defaults.
  requireHeader(msg, DirServerToClient, MajorArea, 0x01)
  var r = initCNWReader(msg)
  result.token = r.readInt(32)
  result.x = r.readFloat()
  result.y = r.readFloat()
  result.z = r.readFloat()
  result.facing = r.readFloat()
  result.flag = r.readBool()
  result.areaId = r.readObjectIdServer()
  result.resref = r.readCResRef(CnwResRefLen)
  result.areaFlag = r.readBool()
  result.name = r.readCExoLocString()
  if r.bodyRemaining <= 0:
    return

  # PackAreaIntoMessage header (server build >= 8193 rev 0x23/0x24 paths)
  result.spawnX = r.readInt(32)
  result.spawnY = r.readInt(32)
  result.spawnZ = r.readInt(32)
  result.areaFlags = r.readDword(32)
  result.moonAmbientColor = r.readDword(32)
  result.moonDiffuseColor = r.readDword(32)
  for i in 0 ..< 3: result.moonLight[i] = r.readFloat()
  result.fieldA0 = r.readDword(32)
  result.moonFogAmount = r.readByte(8)
  result.boolA8 = r.readBool()
  result.sunAmbientColor = r.readDword(32)
  result.sunDiffuseColor = r.readDword(32)
  for i in 0 ..< 3: result.sunLight[i] = r.readFloat()
  result.sunFogColor = r.readDword(32)
  result.sunFogAmount = r.readByte(8)
  result.sunShadows = r.readBool()
  result.dayNightCycle = r.readBool()
  result.moonShadows = r.readBool()
  result.playerVsPlayer = r.readByte(8)
  result.bool100 = r.readBool()
  result.shadowOpacity = r.readByte(8)
  result.fogClipDist = r.readFloat()
  result.envAudio = r.readInt(32)
  for i in 0 ..< 3: result.ambientBools[i] = r.readBool()
  for i in 0 ..< 6: result.ambientInts[i] = r.readInt(32)
  for i in 0 ..< 2: result.ambientBytes[i] = r.readByte(8)
  result.timeByte1 = r.readByte(8)
  result.timeDword1 = r.readDword(32)
  result.timeByte2 = r.readByte(8)
  result.timeByte3 = r.readByte(8)
  result.timeByte4 = r.readByte(8)
  result.timeDword2 = r.readDword(32)
  result.moduleByteA = r.readByte(8)
  result.moduleByteB = r.readByte(8)
  result.areaByteE0 = r.readByte(8)
  result.areaByteE3 = r.readByte(8)
  result.areaByteE4 = r.readByte(8)
  if result.areaByteE4 == 3'u8:
    for i in 0 ..< 6: discard r.readFloat()   # unused area color floats
  result.tilesetByte = r.readByte(8)
  result.tilesetBool = r.readBool()
  result.tilesetWidth = r.readInt(32)
  result.tilesetHeight = r.readInt(32)
  result.tileset = r.readCResRef(CnwResRefLen)
  result.tilesetBool2 = r.readBool()
  let nodeCount = r.readInt(32)
  for i in 0 ..< int(nodeCount):
    var node: AreaNode
    node.kind = r.readByte(8)
    node.name = r.readCExoString(32)
    for j in 0 ..< 8: node.values[j] = r.readFloat()
    result.extraNodes.add node
  result.gridFlag = r.readBool()
  let tileCount = int(result.tilesetWidth) * int(result.tilesetHeight)
  for i in 0 ..< tileCount:
    var t: AreaTile
    t.tileId = r.readInt(32)
    t.orientation = r.readInt(32)
    t.height = r.readInt(32)
    t.flags = r.readWord(16)
    if (t.flags and 0x01'u16) != 0: t.mainLight[0] = r.readByte(8)
    if (t.flags and 0x02'u16) != 0: t.mainLight[1] = r.readByte(8)
    t.sourceLight[0] = r.readByte(8)
    t.sourceLight[1] = r.readByte(8)
    if (t.flags and 0x10'u16) != 0: t.lightingByte = r.readByte(8)
    if (t.flags and 0x20'u16) != 0: t.animLoop[0] = r.readByte(8)
    if (t.flags and 0x40'u16) != 0: t.animLoop[1] = r.readByte(8)
    if (t.flags and 0x80'u16) != 0: t.animLoop[2] = r.readByte(8)
    result.tiles.add t

  # Area object list
  let objectCount = r.readInt(32)
  for i in 0 ..< int(objectCount):
    var o: AreaObjectRef
    o.id = r.readObjectIdServer()
    o.x = r.readFloat()
    o.y = r.readFloat()
    o.z = r.readFloat()
    o.flag = r.readBool()
    o.name = r.readCExoLocString()
    result.areaObjects.add o

  # Map pins (`NW_TOTAL_MAP_PINS` / `NW_MAP_PIN_*` script variables)
  let pinCount = r.readInt(32)
  for i in 0 ..< int(pinCount):
    var p: AreaMapPin
    p.index = r.readInt(32)
    p.text = r.readCExoString(32)
    p.x = r.readFloat()
    p.y = r.readFloat()
    p.z = r.readFloat()
    result.mapPins.add p

  # Sound objects
  let soundCount = int(r.readWord(16))
  for i in 0 ..< soundCount:
    var s: AreaSound
    s.id = r.readObjectIdServer()
    for j in 0 ..< 3: s.boolsA[j] = r.readBool()
    for j in 0 ..< 3: s.bytesA[j] = r.readByte(8)
    s.floatA = r.readFloat()
    s.dwordA = r.readDword(32)
    s.byteB = r.readByte(8)
    s.dwordB = r.readDword(32)
    s.dwordC = r.readDword(32)
    s.floatsB[0] = r.readFloat()
    s.floatsB[1] = r.readFloat()
    for j in 0 ..< 3: s.boolsB[j] = r.readBool()
    for j in 0 ..< 5: s.floatsC[j] = r.readFloat()
    let resrefCount = int(r.readWord(16))
    for j in 0 ..< resrefCount: s.resrefs.add r.readCResRef(CnwResRefLen)
    result.sounds.add s

  # Placeable lights (lights-on list and special-light list)
  result.lightsOnCount = r.readWord(16)
  for i in 0 ..< int(result.lightsOnCount):
    var l: AreaLight
    l.id = r.readObjectIdServer()
    l.word = r.readWord(16)
    l.floatCount = 3
    for j in 0 ..< 3: l.floats[j] = r.readFloat()
    result.lightsOn.add l
  result.specialLightCount = r.readWord(16)
  for i in 0 ..< int(result.specialLightCount):
    var l: AreaLight
    l.id = r.readObjectIdServer()
    l.word = r.readWord(16)
    l.floatCount = 6
    for j in 0 ..< 6: l.floats[j] = r.readFloat()
    result.specialLights.add l
  result.tailWordA = r.readWord(16)
  result.tailWordB = r.readWord(16)

# ---------------------------------------------------------------------------
# Auxiliary in-world handlers — majors 0x35 (GUI event) and 0x36 (device)

proc guiEventDisable*(eventId: int32; disable: bool; objectId: uint32): string =
  ## SendServerToPlayerGuiEvent_Disable: major 0x35 minor 0x02.
  ## Fields: INT event id, BOOL disable, OBJECTIDServer (build >= 8193).
  var w = initCNWWriter(DirServerToClient, 0x35'u8, 0x02'u8)
  w.writeInt(eventId, 32)
  w.writeBool(disable)
  w.writeObjectIdServer(objectId)
  result = w.finish()

type
  GuiEventDisable* = object
    eventId*: int32
    disable*: bool
    objectId*: uint32

proc parseGuiEventDisable*(msg: string): GuiEventDisable =
  requireHeader(msg, DirServerToClient, 0x35'u8, 0x02'u8)
  var r = initCNWReader(msg)
  result.eventId = r.readInt(32)
  result.disable = r.readBool()
  result.objectId = r.readObjectIdServer()

proc deviceEcho*(data: openArray[byte]; response = false): string =
  ## SendServerToPlayerDevice_EchoRequest (0x36/0x02) / EchoResponse
  ## (0x36/0x03): DWORD length + opaque payload bytes.
  var w = initCNWWriter(DirServerToClient, 0x36'u8,
    if response: 0x03'u8 else: 0x02'u8)
  w.writeDword(uint32(data.len), 32)
  w.writeVoidPtr(data)
  result = w.finish()

proc parseDeviceEcho*(msg: string): seq[byte] =
  if msg.len < 3 or byte(msg[0].ord) != DirServerToClient or
      byte(msg[1].ord) != 0x36'u8 or
      (byte(msg[2].ord) != 0x02'u8 and byte(msg[2].ord) != 0x03'u8):
    raise newException(LegacyProtocolError, "not a device echo message")
  var r = initCNWReader(msg)
  let n = int(r.readDword(32))
  result = r.readVoidPtr(n)

# ---------------------------------------------------------------------------
# Dialog — major 0x14

proc dialogReply*(creatureId, replyId: uint32; byteVal: uint8;
                  entryId: uint32): string =
  ## SendPlayerToServerDialog_Reply: major 0x14 minor 0x03. Fields:
  ## OBJECTIDClient, DWORD, BYTE, DWORD.
  var w = initCNWWriter(DirClientToServer, MajorDialog, 0x03)
  w.writeObjectIdClient(creatureId)
  w.writeDword(replyId, 32)
  w.writeByte(byteVal, 8)
  w.writeDword(entryId, 32)
  result = w.finish()

type
  DialogReply* = object
    creatureId*: uint32
    replyId*: uint32
    byteVal*: uint8
    entryId*: uint32

proc parseDialogReply*(msg: string): DialogReply =
  requireHeader(msg, DirClientToServer, MajorDialog, 0x03)
  var r = initCNWReader(msg)
  result.creatureId = r.readObjectIdClient()
  result.replyId = r.readDword(32)
  result.byteVal = r.readByte(8)
  result.entryId = r.readDword(32)

type
  DialogEntry* = object
    creatureId*, ownerId*, playerId*: uint32
    text*: CExoLocString

  DialogReplyOption* = object
    id*: uint32
    text*: CExoLocString

  DialogReplies* = object
    nodeId*: uint32
    flagA*, flagB*: bool
    objectId*: uint32
    totalReplies*: uint32
    baseReplyId*: uint32
    replies*: seq[DialogReplyOption]

proc parseDialogEntry*(msg: string): DialogEntry =
  requireHeader(msg, DirServerToClient, MajorDialog, 0x01)
  var r = initCNWReader(msg)
  result.creatureId = r.readObjectIdServer()
  result.ownerId = r.readObjectIdServer()
  result.playerId = r.readObjectIdServer()
  result.text = r.readCExoLocString()

proc parseDialogReplies*(msg: string): DialogReplies =
  requireHeader(msg, DirServerToClient, MajorDialog, 0x02)
  var r = initCNWReader(msg)
  result.nodeId = r.readDword(32)
  result.flagA = r.readBool()
  result.flagB = r.readBool()
  result.objectId = r.readObjectIdServer()
  result.totalReplies = r.readDword(32)
  result.baseReplyId = r.readDword(32)
  for i in 0 ..< int(result.totalReplies):
    var opt: DialogReplyOption
    opt.text = r.readCExoLocString()
    opt.id = r.readDword(32)
    result.replies.add opt
