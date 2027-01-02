## M3.5 WP1 tests: legacy CNWMessage codec and message builders/parsers
## against layouts read from the stock 8193.37.17 binaries.

import std/[unittest, strutils]
import newnw/legacy_cnw
import newnw/legacy_msg

proc hex(s: string): string =
  for c in s:
    result.add(toHex(ord(c), 2).toLowerAscii)

proc fromHex(s: string): string =
  var i = 0
  while i + 1 < s.len:
    result.add(char(parseHexInt(s[i .. i + 1])))
    i += 2

suite "CNWMessage codec":
  test "documented chat example matches byte-for-byte":
    # formats/legacy-protocol.md: client->server chat "abc12345", CNW len 20.
    # The engine's trailing bit byte low 5 bits are uninitialized garbage
    # (0x76 in the trace); the top 3 bits carry the final bit position (3).
    let msg = chatTalk("abc12345")
    check msg.len == 20
    check hex(msg[0 ..< 19]) == "70090113000000080000006162633132333435"
    check (ord(msg[19]) and 0xE0) == 0x60
    var r = initCNWReader(msg)
    check r.direction == 0x70'u8
    check r.major == 9'u8
    check r.minor == 1'u8
    check r.bitHeader == 3'u64
    check r.readCExoString(32) == "abc12345"

  test "empty writer finalizes header with only the 3-bit header":
    var w = initCNWWriter(0x70, 0x09, 0x01)
    check w.isEmptyMessage
    let msg = w.finish()
    check hex(msg) == "7009010700000060"

  test "two bools pack MSB-first after the 3-bit header":
    var w = initCNWWriter(0x70, 0x06, 0x01)
    w.writeBool(true)
    w.writeBool(true)
    let msg = w.finish()
    check msg.len == 8
    check hex(msg[3 ..< 7]) == "07000000"
    # top 3 bits = final bit position 5 (101), then bits at bit4/bit3.
    check ord(msg[7]) == 0b10111000
    var r = initCNWReader(msg)
    check r.readBool()
    check r.readBool()

  test "five bit fields fill the first bit byte exactly":
    var w = initCNWWriter(0x70, 0x06, 0x01)
    w.writeBits(0b10101'u64, 5)
    let msg = w.finish()
    check msg.len == 8
    # 3 header bits + 5 field bits = full byte; header now says 0.
    check ord(msg[7]) == 0b00010101
    var r = initCNWReader(msg)
    check r.bitHeader == 0'u64
    check r.readBits(5) == 0b10101'u64

  test "bit buffer spans multiple bytes":
    var w = initCNWWriter(0x70, 0x06, 0x01)
    w.writeBits(0b1111111111'u64, 10)
    w.writeBits(0b101'u64, 3)
    let msg = w.finish()
    # 3 + 13 = 16 bits -> 2 bytes; final bitIdx = 0.
    check msg.len == 7 + 2
    var r = initCNWReader(msg)
    check r.readBits(10) == 0b1111111111'u64
    check r.readBits(3) == 0b101'u64

  test "unsigned widths 1..64 split into raw chunks plus bit tail":
    const widths = [1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 15, 16, 17, 24, 31, 32,
                    33, 40, 48, 56, 63]
    var w = initCNWWriter(0x70, 0x01, 0x00)
    for width in widths:
      let mask = if width == 64: high(uint64)
                 else: (1'u64 shl width) - 1
      let v = (0xA5A5_5A5A_F00D_1234'u64 xor uint64(width * 0x9E3779B1)) and mask
      w.writeUnsigned(v, width)
    w.writeUnsigned(0x0123456789ABCDEF'u64, 64)
    let msg = w.finish()
    check (ord(msg[0]) and 0xFF) == 0x70
    var r = initCNWReader(msg)
    for width in widths:
      let mask = (1'u64 shl width) - 1
      let v = (0xA5A5_5A5A_F00D_1234'u64 xor uint64(width * 0x9E3779B1)) and mask
      check r.readUnsigned(width) == v
    check r.readUnsigned(64) == 0x0123456789ABCDEF'u64

  test "signed sign-magnitude and fixed-width ints round-trip":
    var w = initCNWWriter(0x70, 0x01, 0x00)
    w.writeSigned(-5, 8)
    w.writeSigned(5, 8)
    w.writeSigned(0, 8)
    w.writeSigned(-123456, 33)
    w.writeChar(-7)
    w.writeChar(int8(3))
    w.writeShort(-300)
    w.writeInt(-70000)
    w.writeInt64(-0x123456789ABCD'i64)
    w.writeDword64(0xDEADBEEFCAFEBABE'u64)
    let msg = w.finish()
    var r = initCNWReader(msg)
    check r.readSigned(8) == -5
    check r.readSigned(8) == 5
    check r.readSigned(8) == 0
    check r.readSigned(33) == -123456
    check r.readChar() == -7'i8
    check r.readChar() == 3'i8
    check r.readShort() == -300'i16
    check r.readInt() == -70000'i32
    check r.readInt64() == -0x123456789ABCD'i64
    check r.readDword64() == 0xDEADBEEFCAFEBABE'u64

  test "half-byte width byte/word encodings match engine splitting":
    # WriteBYTE(width 8) is raw; WriteWORD(value, width 12) splits into a
    # raw high byte + 4 low bits in the bit buffer.
    var w = initCNWWriter(0x70, 0x06, 0x1D)
    w.writeWord(0xABC'u16, 12)
    let msg = w.finish()
    check msg.len == 9
    check ord(msg[7]) == 0xAB
    # header bits = 3 + 4 = 7 -> top 3 bits 111, low nibble 0xC at bits 4..1.
    check ord(msg[8]) == 0b11111000
    var r = initCNWReader(msg)
    check r.readWord(12) == 0xABC'u16

  test "float, double, string, resref, bytes and sha1 round-trip":
    var w = initCNWWriter(0x70, 0x01, 0x00)
    w.writeFloat(12.5'f32)
    w.writeFloat(-0.25'f32)
    w.writeDouble(3.5'f64)
    w.writeCExoString("")
    w.writeCExoString("hello world")
    w.writeCResRef("prc8_tester")
    w.writeVoidPtr([1'u8, 2'u8, 3'u8])
    w.writeSha1([byte 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,
                 10, 11, 12, 13, 14, 15, 16, 17, 18, 19])
    let msg = w.finish()
    var r = initCNWReader(msg)
    check r.readFloat() == 12.5'f32
    check r.readFloat() == -0.25'f32
    check r.readDouble() == 3.5'f64
    check r.readCExoString(32) == ""
    check r.readCExoString(32) == "hello world"
    check r.readCResRef() == "prc8_tester"
    check r.readVoidPtr(3) == @[1'u8, 2'u8, 3'u8]
    check r.readSha1() == [byte 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,
                           10, 11, 12, 13, 14, 15, 16, 17, 18, 19]

  test "interleaved body and bit fields stay independent":
    var w = initCNWWriter(0x70, 0x01, 0x00)
    w.writeByte(0x11'u8, 8)
    w.writeBool(true)
    w.writeWord(0x2233'u16, 16)
    w.writeBits(0b101'u64, 3)
    w.writeDword(0x44556677'u32, 32)
    w.writeBool(false)
    w.writeCExoString("xy")
    let msg = w.finish()
    var r = initCNWReader(msg)
    check r.readByte(8) == 0x11'u8
    check r.readBool() == true
    check r.readWord(16) == 0x2233'u16
    check r.readBits(3) == 0b101'u64
    check r.readDword(32) == 0x44556677'u32
    check r.readBool() == false
    check r.readCExoString(32) == "xy"

  test "resref is zero-padded to 16 bytes":
    var w = initCNWWriter(0x70, 0x02, 0x02)
    w.writeCResRef("hero")
    let msg = w.finish()
    check msg.len == 7 + 16 + 1
    check hex(msg[7 .. 10]) == "6865726f"
    check hex(msg[11 .. 22]) == "00".repeat(12)

  test "truncated messages and bad offsets raise":
    expect LegacyProtocolError:
      discard initCNWReader("\x70\x09\x01")
    expect LegacyProtocolError:
      discard initCNWReader(fromHex("7009011300000008000000"))
    expect LegacyProtocolError:
      var w = initCNWWriter(0x70, 0x01, 0x00)
      w.writeCExoString("abc")
      let m = w.finish()
      var r = initCNWReader(m[0 ..< m.len - 1])
      discard r.readCExoString(32)

suite "legacy message builders":
  test "login local/dm raw character payloads":
    let raw = @[1'u8, 2'u8, 3'u8, 4'u8]
    let local = loginLocalCharacter(raw)
    check hex(local[0 ..< 7]) == "7002130f000000"
    check hex(local[7 ..< 11]) == "04000000"
    check local[11 ..< 15] == "\x01\x02\x03\x04"
    let p1 = parseLoginClient(local)
    check p1.minor == 0x13'u8
    check p1.raw == raw

    let dm = loginDmCharacter(raw)
    check byte(dm[2]) == 0x04'u8
    let p2 = parseLoginClient(dm)
    check p2.minor == 0x04'u8
    check p2.raw == raw

  test "login server character variants and resref padding":
    for (m, minor) in [(loginServerCharacter("hero", 0), 0x02'u8),
                       (loginServerCharacter("hero", 1), 0x0E'u8),
                       (loginServerCharacter("hero", 2), 0x11'u8)]:
      check byte(m[0]) == DirClientToServer
      check byte(m[1]) == MajorLogin
      check byte(m[2]) == minor
      check m.len == 7 + 16 + 1
      check hex(m[7 .. 10]) == "6865726f"
      let p = parseLoginClient(m)
      check p.minor == minor
      check p.resref == "hero"

  test "login character response bool bit":
    let yes = loginCharacterResponse(true)
    # body empty; 3 header bits + 1 bool bit -> bitIdx 4 -> 0x80 | 0x10.
    check hex(yes) == "70020b0700000090"
    check parseLoginClient(yes).flag == true
    let no = loginCharacterResponse(false)
    check hex(no) == "70020b0700000080"
    check parseLoginClient(no).flag == false

  test "login waypoint response and IFO request":
    let wp = loginWaypointResponse("start")
    let p = parseLoginClient(wp)
    check p.minor == 0x0D'u8
    check p.resref == "start"
    let ifo = loginIfoCharacter()
    check hex(ifo) == "70020f"
    check parseLoginClient(ifo).minor == 0x0F'u8

  test "server login replies":
    check hex(loginConfirm()) == "500205"
    check hex(loginGetWaypoint()) == "50020c"
    check hex(loginNeedCharacter()) == "500210"
    check parseLoginServer(loginConfirm()).kind == lsrConfirm
    check parseLoginServer(loginGetWaypoint()).kind == lsrGetWaypoint
    check parseLoginServer(loginNeedCharacter()).kind == lsrNeedCharacter
    let failMsg = loginFail(0x10'u32)
    check hex(failMsg[0 ..< 7]) == "5002120b000000"
    check hex(failMsg[7 ..< 11]) == "10000000"
    let parsed = parseLoginServer(failMsg)
    check parsed.kind == lsrFail
    check parsed.errorCode == 0x10'u32

  test "character list requests":
    let req = requestServerCharacterList()
    check hex(req) == "701101"
    check parseCharListRequest(req).minor == 0x01'u8
    let upd = requestCharacterListUpdate(7'u8, "zone")
    check byte(upd[2]) == 0x03'u8
    check ord(upd[7]) == 7
    check hex(upd[8 .. 11]) == "7a6f6e65"
    let p = parseCharListRequest(upd)
    check p.minor == 0x03'u8
    check p.byteVal == 7'u8
    check p.resref == "zone"

  test "enter / module / area tags":
    check isEmptyClientCombatMessage(moduleLoaded(), MajorModule, 0x02'u8)
    check isEmptyClientCombatMessage(runModule(), MajorModule, 0x07'u8)
    check isEmptyClientCombatMessage(areaLoaded(), MajorArea, 0x03'u8)
    check isEmptyClientCombatMessage(playModuleCharListStart(),
                                     MajorPlayModuleCharacterList, 0x01'u8)
    check isEmptyClientCombatMessage(playModuleCharListStop(),
                                     MajorPlayModuleCharacterList, 0x02'u8)
    let resp = playModuleCharListResponse(true, 0x11223344'u32)
    check byte(resp[0]) == DirServerToClient
    check byte(resp[1]) == MajorPlayModuleCharacterList
    check byte(resp[2]) == 0x03'u8
    let p = parsePlayModuleCharListResponse(resp)
    check p.ok == true
    check p.value == 0x11223344'u32

  test "walk-to-waypoint round-trips body and bool bits":
    let m = inputWalkToWayPoint(0x0000000A'u32, 1.5'f32, -2.25'f32, 3.0'f32,
                                0x42'u8, true, false, 0x99'u8, 0x0000000B'u32)
    check byte(m[1]) == MajorInput
    check byte(m[2]) == 0x01'u8
    # body: 4 + 12 + 1 + 1 + 4 = 22 bytes; mainEnd = 7 + 22 = 29.
    check byte(m[3]) == 29'u8
    let p = parseWalkToWayPoint(m)
    check p.objectId == 0x0000000A'u32
    check p.x == 1.5'f32
    check p.y == -2.25'f32
    check p.z == 3.0'f32
    check p.byteA == 0x42'u8
    check p.boolA == true
    check p.boolB == false
    check p.byteB == 0x99'u8
    check p.targetId == 0x0000000B'u32
    # 2 bool bits after the 3-bit header: bitIdx 5, top3=5, bit4=1, bit3=0.
    check ord(m[29]) == 0b10110000

  test "drive control round-trips floats, id and 12-bit word":
    let m = inputDriveControl(10.0'f32, -4.5'f32, 0x00001234'u32,
                              0xABC'u16, 0x11'u8, 0x22'u8)
    check byte(m[2]) == 0x1D'u8
    let p = parseDriveControl(m)
    check p.x == 10.0'f32
    check p.y == -4.5'f32
    check p.objectId == 0x00001234'u32
    check p.word12 == 0xABC'u16
    check p.byteA == 0x11'u8
    check p.byteB == 0x22'u8

  test "attack input carries one server object id":
    let m = inputAttack(0x00000778'u32)
    check byte(m[2]) == 0x02'u8
    let p = parseAttack(m)
    # ReadOBJECTIDServer masks the list-type bit back off.
    check p.targetId == 0x00000778'u32

  test "use-talent round-trips spell id with target or position":
    ## Writer truth 6655b0 case 0x23 (2027-01-01): BYTE flags bit0 = the
    ## OBJECTIDServer target rides the wire; bit1 = the x/y/z floats.
    ## The server reads only what the flags allow and fails the
    ## underflow check on leftovers.
    let m = inputUseTalentOnObject(218'u32, 0x00000778'u32, 0x05'u8)
    check byte(m[2]) == 0x23'u8
    let p = parseUseTalentOnObject(m)
    check p.spellId == 218'u32
    check p.byteA == 0x05'u8
    check p.targetId == 0x00000778'u32
    let l = inputUseTalentAtLocation(219'u32, 1.0'f32, 2.0'f32, 3.0'f32)
    let q = parseUseTalentAtLocation(l)
    check q.spellId == 219'u32
    check q.x == 1.0'f32 and q.y == 2.0'f32 and q.z == 3.0'f32
    var crossed = false
    try:
      discard parseUseTalentAtLocation(m)
    except LegacyProtocolError:
      crossed = true
    check crossed

  test "chat variants and server chat":
    for (m, minor) in [(chatTalk("hi"), 0x01'u8),
                       (chatShout("hi"), 0x02'u8),
                       (chatWhisper("hi"), 0x03'u8),
                       (chatParty("hi"), 0x06'u8),
                       (chatDm("hi"), 0x0E'u8)]:
      let p = parseChatClient(m)
      check p.minor == minor
      check p.text == "hi"
      check not p.hasTellTarget
    let tell = chatTell(0x00000005'u32, "psst")
    let pt = parseChatClient(tell)
    check pt.minor == 0x04'u8
    check pt.hasTellTarget
    check pt.tellTarget == 5'u32
    check pt.text == "psst"
    # Tell's leading bool is one bit: 3 header bits + 1 -> bitIdx 4 -> 0x80.
    check ord(tell[tell.len - 1]) == 0x80

    let srv = chatServerTalk(0x7FFFFFFE'u32, "hello")
    check byte(srv[0]) == DirServerToClient
    check byte(srv[1]) == MajorChat
    check byte(srv[2]) == 0x01'u8
    # OBJECTIDServer(0x7ffffffe) sets LISTTYPE_MASK -> 0xfffffffe (doc trace).
    check hex(srv[7 .. 10]) == "feffffff"
    check hex(srv[11 .. 14]) == "05000000"
    check srv[15 .. 19] == "hello"
    let ps = parseServerChat(srv)
    check ps.speakerId == 0x7FFFFFFE'u32
    check ps.text == "hello"

  test "dialog reply exact layout and round-trip":
    let m = dialogReply(0x0000000A'u32, 0x00000002'u32, 0x03'u8,
                        0x00000004'u32)
    check hex(m) == "701403140000000a00000002000000030400000060"
    let p = parseDialogReply(m)
    check p.creatureId == 0x0000000A'u32
    check p.replyId == 0x00000002'u32
    check p.byteVal == 0x03'u8
    check p.entryId == 0x00000004'u32

suite "M3.5 WP3 in-world handlers":
  test "CExoLocString inline and strref forms round-trip":
    var w = initCNWWriter(0x50'u8, 0x03'u8, 0x01'u8)
    w.writeCExoLocString(CExoLocString(text: "Area 001"))
    w.writeCExoLocString(CExoLocString(hasStrRef: true, strRef: 1234'u32,
                                       langBit: true))
    let m = w.finish()
    var r = initCNWReader(m)
    let a = r.readCExoLocString()
    check not a.hasStrRef
    check a.text == "Area 001"
    let b = r.readCExoLocString()
    check b.hasStrRef
    check b.strRef == 1234'u32
    check b.langBit
    check b.text.len == 0

  test "char-list response parses locstrings, resrefs and class pairs":
    var w = initCNWWriter(0x50'u8, 0x11'u8, 0x02'u8)
    w.writeWord(2'u16, 16)
    # entry 0: inline name, inline last name, one class
    w.writeCExoLocString(CExoLocString(text: "Hero"))
    w.writeCExoLocString(CExoLocString(text: "Tester"))
    w.writeCResRef("herochar", CnwResRefLen)
    w.writeByte(2'u8, 8)
    w.writeWord(0xFFFF'u16, 16)
    w.writeCResRef("po_hu_m_06_", CnwResRefLen)
    w.writeByte(1'u8, 8)
    w.writeInt(4'i32, 32)
    w.writeByte(1'u8, 8)
    # entry 1: strref name, zero classes, different portrait
    w.writeCExoLocString(CExoLocString(hasStrRef: true, strRef: 9'u32))
    w.writeCExoLocString(CExoLocString(text: "Ranger"))
    w.writeCResRef("ranger01", CnwResRefLen)
    w.writeByte(0'u8, 8)
    w.writeWord(3'u16, 16)
    w.writeCResRef("po_he_f_01_", CnwResRefLen)
    w.writeByte(0'u8, 8)
    let resp = parseCharListResponse(w.finish())
    check resp.entries.len == 2
    let e0 = resp.entries[0]
    check e0.firstName.text == "Hero"
    check e0.lastName.text == "Tester"
    check e0.resref == "herochar"
    check e0.byteA == 2'u8
    check e0.portraitId == 0xFFFF'u16
    check e0.portrait == "po_hu_m_06_"
    check e0.classes.len == 1
    check e0.classes[0].classId == 4'i32
    check e0.classes[0].level == 1'u8
    let e1 = resp.entries[1]
    check e1.firstName.hasStrRef and e1.firstName.strRef == 9'u32
    check e1.lastName.text == "Ranger"
    check e1.resref == "ranger01"
    check e1.byteA == 0'u8
    check e1.portraitId == 3'u16
    check e1.portrait == "po_he_f_01_"
    check e1.classes.len == 0

  test "Area_ClientArea prefix decodes token, floats, area id and name":
    var w = initCNWWriter(DirServerToClient, MajorArea, 0x01'u8)
    w.writeInt(190'i32, 32)
    w.writeFloat(72.0'f32)
    w.writeFloat(8.0'f32)
    w.writeFloat(5.0'f32)
    w.writeFloat(1.5'f32)
    w.writeBool(true)
    w.writeObjectIdServer(535'u32)
    w.writeCResRef("area001", CnwResRefLen)
    w.writeBool(false)
    w.writeCExoLocString(CExoLocString(text: "Test Area"))
    let snap = parseAreaClientArea(w.finish())
    check snap.token == 190'i32
    check snap.x == 72.0'f32
    check snap.y == 8.0'f32
    check snap.z == 5.0'f32
    check snap.facing == 1.5'f32
    check snap.flag
    check snap.areaId == 535'u32
    check snap.resref == "area001"
    check not snap.areaFlag
    check snap.name.text == "Test Area"

  test "input dialog builder and parser round-trip":
    let m = inputDialog(552'u32)
    check m.len == 12
    check byte(m[1]) == MajorInput
    check byte(m[2]) == 0x08'u8
    let p = parseInputDialog(m)
    check p.targetId == 552'u32

  test "dialog entry parses speaker, owner, player and text":
    var w = initCNWWriter(DirServerToClient, MajorDialog, 0x01'u8)
    w.writeObjectIdServer(552'u32)
    w.writeObjectIdServer(552'u32)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeCExoLocString(CExoLocString(text: "Hello there"))
    let e = parseDialogEntry(w.finish())
    check e.creatureId == 552'u32
    check e.ownerId == 552'u32
    check e.playerId == 0x7FFFFFFF'u32
    check e.text.text == "Hello there"

  test "dialog replies parse node, count and reply options":
    var w = initCNWWriter(DirServerToClient, MajorDialog, 0x02'u8)
    w.writeDword(0'u32, 32)
    w.writeBool(false)
    w.writeBool(true)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeDword(2'u32, 32)
    w.writeDword(0'u32, 32)
    w.writeCExoLocString(CExoLocString(text: "Yes"))
    w.writeDword(0'u32, 32)
    w.writeCExoLocString(CExoLocString(text: "No"))
    w.writeDword(1'u32, 32)
    let r = parseDialogReplies(w.finish())
    check r.nodeId == 0'u32
    check not r.flagA
    check r.flagB
    check r.objectId == 0x7FFFFFFF'u32
    check r.totalReplies == 2'u32
    check r.baseReplyId == 0'u32
    check r.replies.len == 2
    check r.replies[0].id == 0'u32
    check r.replies[0].text.text == "Yes"
    check r.replies[1].id == 1'u32
    check r.replies[1].text.text == "No"

suite "legacy area payload and auxiliary handlers (WP4)":
  test "full Area_ClientArea payload decodes environment, tiles and tail":
    var w = initCNWWriter(DirServerToClient, MajorArea, 0x01'u8)
    # client prefix
    w.writeInt(7'i32, 32)
    w.writeFloat(10.0'f32); w.writeFloat(20.0'f32)
    w.writeFloat(30.0'f32); w.writeFloat(1.25'f32)
    w.writeBool(true)
    w.writeObjectIdServer(535'u32)
    w.writeCResRef("area007", CnwResRefLen)
    w.writeBool(false)
    w.writeCExoLocString(CExoLocString(text: "Payload Area"))
    # PackAreaIntoMessage header
    w.writeInt(10'i32, 32); w.writeInt(20'i32, 32); w.writeInt(30'i32, 32)
    w.writeDword(4'u32, 32)
    w.writeDword(111'u32, 32); w.writeDword(222'u32, 32)
    w.writeFloat(0.1'f32); w.writeFloat(0.2'f32); w.writeFloat(0.3'f32)
    w.writeDword(9'u32, 32)
    w.writeByte(15'u8, 8)
    w.writeBool(false)
    w.writeDword(333'u32, 32); w.writeDword(444'u32, 32)
    w.writeFloat(0.4'f32); w.writeFloat(0.5'f32); w.writeFloat(0.6'f32)
    w.writeDword(555'u32, 32)
    w.writeByte(0'u8, 8)
    w.writeBool(true); w.writeBool(true); w.writeBool(false)
    w.writeByte(2'u8, 8)
    w.writeBool(false)
    w.writeByte(50'u8, 8)
    w.writeFloat(45.0'f32)
    w.writeInt(89'i32, 32)
    w.writeBool(true); w.writeBool(false); w.writeBool(true)
    for v in [45000'i32, 2'i32, 4'i32, 35'i32, 110'i32, 111'i32]:
      w.writeInt(v, 32)
    w.writeByte(42'u8, 8); w.writeByte(42'u8, 8)
    w.writeByte(1'u8, 8)
    w.writeDword(0'u32, 32)
    w.writeByte(13'u8, 8); w.writeByte(1'u8, 8); w.writeByte(6'u8, 8)
    w.writeDword(1372'u32, 32)
    w.writeByte(6'u8, 8); w.writeByte(18'u8, 8)
    w.writeByte(0'u8, 8); w.writeByte(0'u8, 8); w.writeByte(2'u8, 8)
    w.writeByte(0x33'u8, 8)
    w.writeBool(true)
    # tileset + node
    w.writeInt(2'i32, 32); w.writeInt(2'i32, 32)
    w.writeCResRef("tno01", CnwResRefLen)
    w.writeBool(false)
    w.writeInt(1'i32, 32)
    w.writeByte(7'u8, 8)
    w.writeCExoString("extra-node", 32)
    for i in 0 ..< 8: w.writeFloat(float32(i) * 0.5'f32)
    w.writeBool(true)
    # 4 tiles exercising the flag-gated bytes
    proc tile(w: var CNWWriter; id, ori, height: int32; flags: uint16;
              ml0, ml1, sl0, sl1, lb, a0, a1, a2: uint8) =
      w.writeInt(id, 32); w.writeInt(ori, 32); w.writeInt(height, 32)
      w.writeWord(flags, 16)
      if (flags and 0x01'u16) != 0: w.writeByte(ml0, 8)
      if (flags and 0x02'u16) != 0: w.writeByte(ml1, 8)
      w.writeByte(sl0, 8); w.writeByte(sl1, 8)
      if (flags and 0x10'u16) != 0: w.writeByte(lb, 8)
      if (flags and 0x20'u16) != 0: w.writeByte(a0, 8)
      if (flags and 0x40'u16) != 0: w.writeByte(a1, 8)
      if (flags and 0x80'u16) != 0: w.writeByte(a2, 8)
    w.tile(11'i32, 0'i32, 0'i32, 0x01'u16, 9, 0, 255, 254, 0, 0, 0, 0)
    w.tile(12'i32, 1'i32, 1'i32, 0x02'u16, 0, 8, 253, 252, 0, 0, 0, 0)
    w.tile(13'i32, 2'i32, 2'i32, 0x30'u16, 0, 0, 251, 250, 170, 77, 0, 0)
    w.tile(14'i32, 3'i32, 3'i32, 0xC0'u16, 0, 0, 249, 248, 0, 0, 78, 79)
    # area object list
    w.writeInt(1'i32, 32)
    w.writeObjectIdServer(900'u32)
    w.writeFloat(1.5'f32); w.writeFloat(2.5'f32); w.writeFloat(3.5'f32)
    w.writeBool(true)
    w.writeCExoLocString(CExoLocString(text: "Thing"))
    # map pins
    w.writeInt(1'i32, 32)
    w.writeInt(3'i32, 32)
    w.writeCExoString("Pin", 32)
    w.writeFloat(7.0'f32); w.writeFloat(8.0'f32); w.writeFloat(9.0'f32)
    # sound objects
    w.writeWord(1'u16, 16)
    w.writeObjectIdServer(901'u32)
    w.writeBool(true); w.writeBool(false); w.writeBool(true)
    w.writeByte(1'u8, 8); w.writeByte(2'u8, 8); w.writeByte(3'u8, 8)
    w.writeFloat(4.0'f32)
    w.writeDword(5'u32, 32)
    w.writeByte(6'u8, 8)
    w.writeDword(7'u32, 32); w.writeDword(8'u32, 32)
    w.writeFloat(9.0'f32); w.writeFloat(10.0'f32)
    w.writeBool(true); w.writeBool(false); w.writeBool(true)
    for i in 0 ..< 5: w.writeFloat(float32(i) + 11.0'f32)
    w.writeWord(1'u16, 16)
    w.writeCResRef("snd_loop", CnwResRefLen)
    # placeable lights
    w.writeWord(1'u16, 16)
    w.writeObjectIdServer(902'u32)
    w.writeWord(12'u16, 16)
    w.writeFloat(1.0'f32); w.writeFloat(2.0'f32); w.writeFloat(3.0'f32)
    w.writeWord(1'u16, 16)
    w.writeObjectIdServer(903'u32)
    w.writeWord(13'u16, 16)
    for i in 0 ..< 6: w.writeFloat(float32(i) + 1.0'f32)
    w.writeWord(0'u16, 16)
    w.writeWord(0'u16, 16)
    let s = parseAreaClientArea(w.finish())
    check s.token == 7'i32
    check s.resref == "area007"
    check s.name.text == "Payload Area"
    check s.spawnX == 10'i32 and s.spawnY == 20'i32 and s.spawnZ == 30'i32
    check s.areaFlags == 4'u32
    check s.moonAmbientColor == 111'u32
    check s.moonDiffuseColor == 222'u32
    check s.sunAmbientColor == 333'u32
    check s.sunDiffuseColor == 444'u32
    check s.sunFogColor == 555'u32
    check s.moonFogAmount == 15'u8
    check s.sunShadows and s.dayNightCycle and not s.moonShadows
    check s.playerVsPlayer == 2'u8
    check s.shadowOpacity == 50'u8
    check s.fogClipDist == 45.0'f32
    check s.envAudio == 89'i32
    check s.ambientBools == [true, false, true]
    check s.ambientInts == [45000'i32, 2'i32, 4'i32, 35'i32, 110'i32, 111'i32]
    check s.tileset == "tno01"
    check s.tilesetWidth == 2'i32 and s.tilesetHeight == 2'i32
    check s.tilesetByte == 0x33'u8 and s.tilesetBool
    check s.extraNodes.len == 1
    check s.extraNodes[0].kind == 7'u8
    check s.extraNodes[0].name == "extra-node"
    check s.extraNodes[0].values[7] == 3.5'f32
    check s.gridFlag
    check s.tiles.len == 4
    check s.tiles[0].tileId == 11'i32 and s.tiles[0].flags == 0x01'u16
    check s.tiles[0].mainLight == [9'u8, 0'u8]
    check s.tiles[0].sourceLight == [255'u8, 254'u8]
    check s.tiles[1].orientation == 1'i32 and s.tiles[1].height == 1'i32
    check s.tiles[1].mainLight == [0'u8, 8'u8]
    check s.tiles[2].lightingByte == 170'u8 and s.tiles[2].animLoop[0] == 77'u8
    check s.tiles[3].animLoop == [0'u8, 78'u8, 79'u8]
    check s.areaObjects.len == 1
    check s.areaObjects[0].id == 900'u32
    check s.areaObjects[0].name.text == "Thing"
    check s.mapPins.len == 1
    check s.mapPins[0].index == 3'i32 and s.mapPins[0].text == "Pin"
    check s.sounds.len == 1
    check s.sounds[0].id == 901'u32
    check s.sounds[0].resrefs == @["snd_loop"]
    check s.sounds[0].floatsC[4] == 15.0'f32
    check s.lightsOnCount == 1'u16 and s.lightsOn[0].id == 902'u32
    check s.lightsOn[0].word == 12'u16
    check s.lightsOn[0].floats[2] == 3.0'f32
    check s.specialLightCount == 1'u16 and s.specialLights[0].id == 903'u32
    check s.specialLights[0].floats[5] == 6.0'f32
    check s.tailWordA == 0'u16 and s.tailWordB == 0'u16

  test "Device echo request/response build and parse":
    let req = deviceEcho([1'u8, 2'u8, 3'u8, 4'u8])
    check byte(req[0]) == DirServerToClient
    check byte(req[1]) == 0x36'u8 and byte(req[2]) == 0x02'u8
    check parseDeviceEcho(req) == @[1'u8, 2'u8, 3'u8, 4'u8]
    let resp = deviceEcho([], response = true)
    check byte(resp[2]) == 0x03'u8
    check parseDeviceEcho(resp).len == 0

  test "GuiEvent_Disable builds and parses":
    let m = guiEventDisable(42'i32, true, 0x7FFFFFFF'u32)
    check byte(m[0]) == DirServerToClient
    check byte(m[1]) == 0x35'u8 and byte(m[2]) == 0x02'u8
    let p = parseGuiEventDisable(m)
    check p.eventId == 42'i32
    check p.disable
    check p.objectId == 0x7FFFFFFF'u32
