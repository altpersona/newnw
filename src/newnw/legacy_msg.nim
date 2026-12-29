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
  AreaSnapshot* = object
    ## Header prefix of `SendServerToPlayerArea_ClientArea` (0x04/0x01):
    ## INT token, x/y/z/facing floats, BOOL, area OBJECTID, CResRef,
    ## BOOL, CExoLocString area name; the remainder is tile/object data.
    token*: int32
    x*, y*, z*, facing*: float32
    flag*: bool
    areaId*: uint32
    resref*: string
    areaFlag*: bool
    name*: CExoLocString

proc parseAreaClientArea*(msg: string): AreaSnapshot =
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
