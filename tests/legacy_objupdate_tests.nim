## M3.5 WP5 tests: GameObjUpdate command stream (0x50/0x05/0x01) against
## captured stock 8193.37.17 frames and the documented layouts.

import std/[unittest, strutils]
import newnw/legacy_msg
import newnw/legacy_objupdate

proc fromHex(s: string): string =
  var i = 0
  while i + 1 < s.len:
    result.add(char(parseHexInt(s[i .. i + 1])))
    i += 2

# Stock server frames captured 2026-12-29 against PRC8_Tester.
const
  capPlayerUpdate = "5005011800000049ffffffff01000d0014000000d70000008b"
  capSelfUpdate = "5005013a0000005505ffffffff07000000e81c20030013a80000803f" &
                  "000000000049ffffffff0020010000008c0700800000000044058c" &
                  "070080830d"
  capFlag8000 = ["5005011100000055052102008000800000db",
                 "5005011100000055051d02008000800000db"]

suite "GameObjUpdate command stream":
  test "live frame: player update flags 0x1 decodes to the exact end":
    let u = parseGameObjUpdate(fromHex(capPlayerUpdate))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockPlayerUpdate and c.letter == LPlayerUpdate
    check c.id == 0x7FFFFFFF'u32
    check c.flags == 0x1'u32 and c.decoded
    check c.fields.len == 4
    check c.fields[0].name == "short" and c.fields[0].ival == 13
    check c.fields[1].kind == ofkUInt and c.fields[1].uval == 20'u64
    check c.fields[2].kind == ofkInt and c.fields[2].ival == 215
    check c.fields[3].kind == ofkBool and c.fields[3].uval == 0'u64

  test "live frame: self update 0x7 position and orientation":
    let u = parseGameObjUpdate(fromHex(capSelfUpdate))
    check not u.complete
    check u.stopReason.contains("player update flags 0x00002000")
    check u.commands.len == 2
    let c = u.commands[0]
    check c.kind == ockUpdate and c.decoded
    check c.objType == 5'u8 and c.id == 0x7FFFFFFF'u32
    check c.flags == 0x7'u32
    check c.fields.len == 10
    check c.fields[0].fval == 74.0'f32
    check c.fields[1].fval == 8.0'f32
    check abs(c.fields[2].fval - 5.2345'f32) < 0.001'f32
    check c.fields[3].kind == ofkBool and c.fields[3].uval == 0'u64
    check c.fields[4].fval == 270.0'f32
    check c.fields[5].kind == ofkBool and c.fields[5].uval == 0'u64
    check c.fields[6].fval == 1.0'f32
    let p = u.commands[1]
    check p.kind == ockPlayerUpdate and not p.decoded
    check p.flags == 0x2000'u32

  test "live frames: creature update flag 0x8000 is three bools":
    for hex in capFlag8000:
      let u = parseGameObjUpdate(fromHex(hex))
      check u.complete
      check u.stopReason == ""
      check u.commands.len == 1
      let c = u.commands[0]
      check c.kind == ockUpdate and c.decoded
      check c.objType == 5'u8 and c.flags == 0x8000'u32
      check c.fields.len == 3
      check c.fields[0].uval == 1'u64
      check c.fields[1].uval == 1'u64
      check c.fields[2].uval == 0'u64

  test "built create, appearance, update, player update, destroy stream":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(1'u16)
    w.writeInt(0'i32)
    w.writeInt(0'i32)
    w.writeByte(byte('P'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeWord(0x0400'u16)
    w.writeBool(true)
    for s in ["Dell", "Davis"]:
      w.writeBool(false)
      w.writeCExoString(s)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeDword(0x7'u32)
    w.writeFloat(72.0'f32, 100.0'f32, 16)
    w.writeFloat(8.0'f32, 100.0'f32, 16)
    w.writeUnsigned(19275, 18)
    w.writeBool(false)
    w.writeFloat(270.0'f32, 10.0'f32, 12)
    w.writeBool(false)
    w.writeFloat(1.0'f32)
    w.writeWord(0'u16)
    w.writeByte(0'u8)
    w.writeWord(0xFFFF'u16)
    w.writeByte(byte('I'))
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeWord(0x1'u16)
    w.writeShort(13'i16)
    w.writeDword(20'u32)
    w.writeInt(215'i32)
    w.writeBool(true)
    w.writeByte(byte('D'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x8000078C'u32)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 5
    let a = u.commands[0]
    check a.kind == ockCreate and a.decoded
    check a.fields[0].fval == 72.0'f32 and a.fields[5].fval == 0.0'f32
    check a.fields[6].kind == ofkUInt and a.fields[6].uval == 1'u64
    check a.fields[7].name == "xform.count" and a.fields[7].ival == 0
    check a.fields[8].name == "xform.countAgain" and a.fields[8].ival == 0
    let p = u.commands[1]
    check p.kind == ockAppearance and p.flags == 0x400'u32
    check p.fields.len == 3
    check p.fields[0].kind == ofkBool and p.fields[0].uval == 1'u64
    check p.fields[1].kind == ofkLocString and p.fields[1].sval == "Dell"
    check p.fields[2].sval == "Davis"
    let c = u.commands[2]
    check c.kind == ockUpdate and c.flags == 0x7'u32 and c.decoded
    check c.fields.len == 10
    check c.fields[0].fval == 72.0'f32 and c.fields[1].fval == 8.0'f32
    check abs(c.fields[2].fval - 5.0'f32) < 0.01'f32
    check c.fields[3].uval == 0'u64
    check c.fields[4].fval == 270.0'f32
    check c.fields[5].kind == ofkBool and c.fields[5].uval == 0'u64
    check c.fields[6].fval == 1.0'f32
    check c.fields[7].uval == 0'u64 and c.fields[8].uval == 0'u64
    check c.fields[9].kind == ofkUInt and c.fields[9].uval == 0xFFFF'u64
    let i = u.commands[3]
    check i.kind == ockPlayerUpdate and i.decoded
    check i.fields[0].ival == 13 and i.fields[1].uval == 20'u64
    check i.fields[2].ival == 215 and i.fields[3].uval == 1'u64
    let d = u.commands[4]
    check d.kind == ockDestroy and d.objType == 5'u8
    check d.id == 0x78C'u32

  test "orientation as a locked vector":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(0x2'u32)
    w.writeBool(true)
    for q in [0'u32, 65535'u32, 32767'u32]:
      w.writeUnsigned(q, 16)
    w.writeBool(true)
    w.writeObjectIdServer(0x8000021D'u32)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.commands.len == 1
    let c = u.commands[0]
    check c.fields.len == 6
    check c.fields[0].kind == ofkBool and c.fields[0].uval == 1'u64
    check c.fields[1].fval == -2.0'f32
    check c.fields[2].fval == 2.0'f32
    check abs(c.fields[3].fval) < 0.001'f32
    check c.fields[4].kind == ofkBool and c.fields[4].uval == 1'u64
    check c.fields[5].kind == ofkUInt and c.fields[5].uval == 0x21D'u64

  test "visual transform entries are read up to the undecoded entry record":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(1'u16)
    w.writeInt(2'i32)
    w.writeInt(0x11'i32)
    w.writeInt(0x22'i32)
    w.writeInt(2'i32)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.commands.len == 1
    let a = u.commands[0]
    check a.kind == ockCreate and not a.decoded
    check a.fields.len == 11
    check a.fields[8].ival == 0x11 and a.fields[9].ival == 0x22
    check a.fields[10].ival == 2
    check u.stopReason.contains("visual transform entries (2) not decoded")

  test "undecoded layouts stop the stream with a reason":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(0x800'u32)
    w.writeByte(byte('D'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(1'u32)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.commands.len == 1
    check u.commands[0].kind == ockUpdate and not u.commands[0].decoded
    check u.commands[0].fields.len == 0
    check u.stopReason.contains("0x00000800")

  test "rejects other messages and truncated commands":
    expect LegacyProtocolError:
      discard parseGameObjUpdate("wrong")
    expect LegacyProtocolError:
      discard parseGameObjUpdate("\x50\x04\x01....body")
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('D'))
    w.writeByte(5'u8)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.stopReason.startsWith("truncated:")
