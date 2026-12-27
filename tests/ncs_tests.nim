import std/[unittest, os, strutils]

import neverwinter/nwscript/nwasm
import newnw/ncs

proc u16be(v: uint16): string =
  result = newString(2)
  result[0] = char(v shr 8)
  result[1] = char(v and 0xff)

proc i32be(v: int32): string =
  let u = cast[uint32](v)
  result = u16be(uint16(u shr 16)) & u16be(uint16(u and 0xffff))

proc f32be(v: float32): string = i32be(cast[int32](v))

proc enc(op: Opcode, aux: Auxcode = Auxcode.NONE, extra = ""): string =
  result = chr(ord(op)) & chr(ord(aux)) & extra

proc header(): string =
  NcsMagic & "B" & u16be(0) & u16be(0)   # 13 bytes, skipped by nwasm

proc decodeOne(op: Opcode, aux: Auxcode = Auxcode.NONE,
               extra = ""): NcsOp =
  let p = loadNcs(enc(op, aux, extra))
  check p.instructions.len == 1
  p.ops[0]

suite "NCS loader / decode":
  test "header skip, headerless input, truncation errors":
    let p1 = loadNcs(header() & enc(NO_OPERATION) & enc(ADD))
    check p1.hasHeader
    check p1.bodyOffset == 13
    check p1.ops.len == 2
    check p1.ops[0].offset == 0
    check p1.ops[1].offset == 2
    check p1.ops[0].kind == nkSimple

    let p2 = loadNcs(enc(NO_OPERATION))
    check not p2.hasHeader
    check p2.ops.len == 1

    expect ValueError:
      discard loadNcs(NcsMagic)
    expect ValueError:
      discard loadNcs(header() & enc(CONSTANT, TYPE_INTEGER, "\0\0"))

  test "constants decode I/F/S/O/ENGST2/ENGST7":
    var o = decodeOne(CONSTANT, TYPE_INTEGER, i32be(42))
    check o.kind == nkConstInt
    check o.intVal == 42

    o = decodeOne(CONSTANT, TYPE_FLOAT, f32be(1.5'f32))
    check o.kind == nkConstFloat
    check abs(o.floatVal - 1.5) < 1e-6

    o = decodeOne(CONSTANT, TYPE_STRING, u16be(3) & "abc")
    check o.kind == nkConstString
    check o.strVal == "abc"

    o = decodeOne(CONSTANT, TYPE_OBJECT, i32be(cast[int32](0xdeadbeef'u32)))
    check o.kind == nkConstObject
    check o.uintVal == 0xdeadbeef'u32

    o = decodeOne(CONSTANT, TYPE_ENGST2, i32be(7))
    check o.kind == nkConstLoc
    check o.uintVal == 7'u32

    o = decodeOne(CONSTANT, TYPE_ENGST7, u16be(2) & "{}")
    check o.kind == nkConstJson
    check o.strVal == "{}"

  test "control flow and stack ops":
    var o = decodeOne(JMP, NONE, i32be(-16))
    check o.kind == nkJump
    check o.intVal == -16
    check decodeOne(JZ, NONE, i32be(8)).intVal == 8
    check decodeOne(JNZ, NONE, i32be(12)).intVal == 12
    check decodeOne(JSR, NONE, i32be(4)).intVal == 4

    o = decodeOne(EXECUTE_COMMAND, TYPE_VOID, u16be(0x1234) & chr(5))
    check o.kind == nkExecuteCommand
    check o.command == 0x1234'u16
    check o.commandParam == 5'u8

    o = decodeOne(STORE_STATE, NONE, i32be(10) & i32be(20))
    check o.kind == nkStoreState
    check o.intVal == 10
    check o.intVal2 == 20

    o = decodeOne(MODIFY_STACK_POINTER, NONE, i32be(-8))
    check o.kind == nkModifySp
    check o.intVal == -8

    o = decodeOne(RUNSTACK_COPY, TYPE_INTEGER, i32be(8) & u16be(4))
    check o.kind == nkStackCopy
    check o.intVal == 8
    check o.shortVal == 4

    o = decodeOne(ASSIGNMENT, TYPE_INTEGER, i32be(12) & u16be(8))
    check o.kind == nkStackAssign
    check o.intVal == 12
    check o.wordVal == 8

    o = decodeOne(INCREMENT, TYPE_INTEGER, i32be(4))
    check o.kind == nkIncDec
    check o.intVal == 4
    check decodeOne(DECREMENT_BASE, TYPE_INTEGER, i32be(-8)).kind == nkIncDec

    o = decodeOne(DE_STRUCT, NONE, u16be(1) & u16be(2) & u16be(3))
    check o.kind == nkDestruct
    check o.s1 == 1 and o.s2 == 2 and o.s3 == 3

    o = decodeOne(EQUAL, TYPETYPE_STRUCT_STRUCT, u16be(16))
    check o.kind == nkStructCompare
    check o.wordVal == 16
    check decodeOne(EQUAL, TYPETYPE_INTEGER_INTEGER).kind == nkSimple

  test "every opcode decodes (per-opcode coverage)":
    var covered = 0
    for op in Opcode:
      var aux = Auxcode.NONE
      var extra = ""
      case op
      of CONSTANT: aux = TYPE_INTEGER; extra = i32be(7)
      of EXECUTE_COMMAND: aux = TYPE_VOID; extra = u16be(1) & chr(0)
      of JZ, JMP, JSR, JNZ: extra = i32be(4)
      of ASSIGNMENT, ASSIGNMENT_BASE: extra = i32be(4) & u16be(4)
      of RUNSTACK_COPY, RUNSTACK_COPY_BASE: extra = i32be(4) & u16be(4)
      of INCREMENT, DECREMENT, INCREMENT_BASE, DECREMENT_BASE:
        extra = i32be(4)
      of STORE_STATE: extra = i32be(1) & i32be(2)
      of MODIFY_STACK_POINTER: extra = i32be(4)
      of DE_STRUCT: extra = u16be(1) & u16be(2) & u16be(3)
      of EQUAL, NOT_EQUAL:
        aux = TYPETYPE_STRUCT_STRUCT
        extra = u16be(4)
      else: discard
      let o = decodeOne(op, aux, extra)
      check o.op == op
      check o.byteLen == 2 + extra.len
      discard summary(o)
      inc covered
    check covered == ord(high(Opcode)) - ord(low(Opcode)) + 1

  test "real corpus sample ncs (local extract; skipped if absent)":
    const dir = "/tmp/tester_mod"
    if not dirExists(dir):
      skip()
    else:
      var count = 0
      for kind, path in walkDir(dir):
        if kind == pcFile and path.endsWith(".ncs"):
          let p = loadNcsFile(path)
          check p.hasHeader
          check p.ops.len > 0
          var lastOff = -1
          for o in p.ops:
            check o.offset > lastOff
            lastOff = o.offset
          inc count
      check count > 0
