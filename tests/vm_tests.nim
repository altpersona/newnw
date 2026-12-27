import std/[unittest, strutils, os]

import neverwinter/nwscript/nwasm
import newnw/[ncs, nwvm]

proc u16be(v: uint16): string =
  result = newString(2)
  result[0] = char(v shr 8)
  result[1] = char(v and 0xff)

proc i32be(v: int32): string =
  let u = cast[uint32](v)
  u16be(uint16(u shr 16)) & u16be(uint16(u and 0xffff))

proc f32be(v: float32): string = i32be(cast[int32](v))

type Asm = object
  bytes: string

proc emit(a: var Asm, op: Opcode, aux: Auxcode = Auxcode.NONE,
          extra = ""): int =
  result = a.bytes.len
  a.bytes.add chr(ord(op)) & chr(ord(aux)) & extra

proc cI(a: var Asm, v: int32): int =
  a.emit(CONSTANT, TYPE_INTEGER, i32be(v))

proc cF(a: var Asm, v: float32): int =
  a.emit(CONSTANT, TYPE_FLOAT, f32be(v))

proc cS(a: var Asm, s: string): int =
  a.emit(CONSTANT, TYPE_STRING, u16be(uint16(s.len)) & s)

proc act(a: var Asm, cmd: uint16, argc: uint8,
         aux: Auxcode = TYPE_VOID): int =
  a.emit(EXECUTE_COMMAND, aux, u16be(cmd) & chr(argc))

proc op0(a: var Asm, op: Opcode): int = a.emit(op, Auxcode.NONE)

proc runAsm(a: Asm, vm: Vm = newVm(),
            state: ScriptState = ScriptState(),
            entryOffset = 0): VmValue =
  let prog = loadNcs(a.bytes)
  let s = newScript(vm, prog)
  execute(vm, s, state, entryOffset)

proc eval(a: Asm): VmValue = runAsm(a)

proc intOf(a: Asm): int32 =
  let v = eval(a)
  doAssert v.kind == vkInt, "expected int, got " & $v.kind
  v.intVal

proc floatOf(a: Asm): float32 =
  let v = eval(a)
  doAssert v.kind == vkFloat, "expected float, got " & $v.kind
  v.floatVal

proc strOf(a: Asm): string =
  let v = eval(a)
  doAssert v.kind == vkString, "expected string, got " & $v.kind
  v.strVal

proc subHandler(vm: Vm, args: seq[VmValue]): VmValue =
  vmInt(args[0].intVal - args[1].intVal)

proc clockHandler(vm: Vm, args: seq[VmValue]): VmValue =
  vmInt(int32(vm.clock()))

proc vecRetHandler(vm: Vm, args: seq[VmValue]): VmValue =
  vmVector(1.0'f32, 2.0'f32, float32(args[0].intVal))

var vmlog: seq[string]

proc hGetPlaceable(vm: Vm, args: seq[VmValue]): VmValue =
  vmlog.add "GetPlaceableLastClickedBy"
  vmObject(0x1234'u32)

proc hGiveGold(vm: Vm, args: seq[VmValue]): VmValue =
  vmlog.add "GiveGold:" & $args[0].objVal & ":" & $args[1].intVal
  vmInt(0)

proc hFloatText(vm: Vm, args: seq[VmValue]): VmValue =
  vmlog.add "FloatText:" & args[0].strVal & ":" & $args[1].objVal &
            ":" & $args[2].intVal & ":" & $args[3].intVal
  vmInt(0)

suite "NWScript VM":
  test "integer/float/string arithmetic":
    block:
      var a: Asm
      discard a.cI(2); discard a.cI(3)
      discard a.emit(ADD, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 5
    block:
      var a: Asm
      discard a.cI(10); discard a.cI(4)
      discard a.emit(SUB, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 6
    block:
      var a: Asm
      discard a.cI(6); discard a.cI(7)
      discard a.emit(MUL, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 42
    block:
      var a: Asm
      discard a.cI(7); discard a.cI(2)
      discard a.emit(DIV, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 3
    block:
      var a: Asm
      discard a.cI(7); discard a.cI(3)
      discard a.emit(MODULUS, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cF(1.5'f32); discard a.cF(2.25'f32)
      discard a.emit(ADD, TYPETYPE_FLOAT_FLOAT); discard a.op0(RET)
      check abs(a.floatOf - 3.75'f32) < 1e-6
    block:
      var a: Asm
      discard a.cI(2); discard a.cF(1.5'f32)
      discard a.emit(ADD, TYPETYPE_INTEGER_FLOAT); discard a.op0(RET)
      check abs(a.floatOf - 3.5'f32) < 1e-6
    block:
      var a: Asm
      discard a.cS("ab"); discard a.cS("cd")
      discard a.emit(ADD, TYPETYPE_STRING_STRING); discard a.op0(RET)
      check a.strOf == "abcd"
    block:
      var a: Asm
      discard a.cF(1); discard a.cF(2); discard a.cF(3)
      discard a.cF(0.5'f32); discard a.cF(0.5'f32); discard a.cF(0.5'f32)
      discard a.emit(ADD, TYPETYPE_VECTOR_VECTOR); discard a.op0(RET)
      check abs(a.floatOf - 3.5'f32) < 1e-6  # top slot is z
    block:
      var a: Asm
      discard a.cF(1); discard a.cF(2); discard a.cF(3)
      discard a.cF(2.0'f32)
      discard a.emit(MUL, TYPETYPE_VECTOR_FLOAT); discard a.op0(RET)
      check abs(a.floatOf - 6.0'f32) < 1e-6

  test "comparisons, logic, shifts":
    block:
      var a: Asm
      discard a.cI(2); discard a.cI(3)
      discard a.emit(LT, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cI(3); discard a.cI(3)
      discard a.emit(GEQ, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cF(2.5'f32); discard a.cF(1.5'f32)
      discard a.emit(GT, TYPETYPE_FLOAT_FLOAT); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cS("x"); discard a.cS("x")
      discard a.emit(EQUAL, TYPETYPE_STRING_STRING); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cI(1); discard a.cI(2)
      discard a.emit(NOT_EQUAL, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cI(1); discard a.cI(0)
      discard a.emit(LOGICAL_OR, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cI(1); discard a.cI(0)
      discard a.emit(LOGICAL_AND, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 0
    block:
      var a: Asm
      discard a.cI(0); discard a.emit(BOOLEAN_NOT, TYPE_INTEGER)
      discard a.op0(RET)
      check a.intOf == 1
    block:
      var a: Asm
      discard a.cI(0); discard a.emit(ONES_COMPLEMENT, TYPE_INTEGER)
      discard a.op0(RET)
      check a.intOf == -1
    block:
      var a: Asm
      discard a.cI(1); discard a.cI(4)
      discard a.emit(SHIFT_LEFT, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 16
    block:
      var a: Asm
      discard a.cI(7); discard a.cI(1)
      discard a.emit(USHIFT_RIGHT, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 3
    block:
      var a: Asm
      discard a.cI(-8); discard a.cI(1)
      discard a.emit(SHIFT_RIGHT, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == -4

  test "stack pointers, copies, inc, base pointer, destruct":
    block:  # CPTOPSP -8,4 copies slot below top and pushes it
      var a: Asm
      discard a.cI(5); discard a.cI(9)
      discard a.emit(RUNSTACK_COPY, Auxcode.NONE, i32be(-8) & u16be(4))
      discard a.emit(ADD, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 14
    block:  # CPDOWNSP -8,4 overwrites below-top; MOVSP -4 discards top
      var a: Asm
      discard a.cI(1); discard a.cI(2)
      discard a.emit(ASSIGNMENT, Auxcode.NONE, i32be(-8) & u16be(4))
      discard a.emit(MODIFY_STACK_POINTER, Auxcode.NONE, i32be(-4))
      discard a.cI(5)
      discard a.emit(ADD, TYPETYPE_INTEGER_INTEGER); discard a.op0(RET)
      check a.intOf == 7
    block:  # INCREMENT top
      var a: Asm
      discard a.cI(10)
      discard a.emit(INCREMENT, TYPE_INTEGER, i32be(-4)); discard a.op0(RET)
      check a.intOf == 11
    block:  # SAVE/RESTORE base pointer with a popped local
      var a: Asm
      discard a.cI(5)
      discard a.op0(SAVE_BASE_POINTER)
      discard a.cI(9)
      discard a.emit(MODIFY_STACK_POINTER, Auxcode.NONE, i32be(-4))
      discard a.op0(RESTORE_BASE_POINTER)
      discard a.op0(RET)
      check a.intOf == 5
    block:  # DESTRUCT keeps the middle slot
      var a: Asm
      discard a.cI(1); discard a.cI(2); discard a.cI(3)
      discard a.emit(DE_STRUCT, Auxcode.NONE,
                     u16be(12) & u16be(4) & u16be(4))
      discard a.op0(RET)
      check a.intOf == 2

  test "jumps and subroutines":
    block:  # JZ taken: skip const 99
      var a: Asm
      discard a.cI(0)
      discard a.emit(JZ, Auxcode.NONE, i32be(12))
      discard a.cI(99)
      discard a.cI(7)
      discard a.op0(RET)
      check a.intOf == 7
    block:  # JNZ taken: skip const 99
      var a: Asm
      discard a.cI(1)
      discard a.emit(JNZ, Auxcode.NONE, i32be(12))
      discard a.cI(99)
      discard a.cI(42)
      discard a.op0(RET)
      check a.intOf == 42
    block:  # JNZ not taken
      var a: Asm
      discard a.cI(0)
      discard a.emit(JNZ, Auxcode.NONE, i32be(12))
      discard a.cI(7)
      discard a.op0(RET)
      check a.intOf == 7
    block:  # JMP forward
      var a: Asm
      discard a.cI(1)
      discard a.emit(JMP, Auxcode.NONE, i32be(12))
      discard a.cI(99)
      discard a.cI(42)
      discard a.op0(RET)
      check a.intOf == 42
    block:  # JSR + RET
      var a: Asm
      discard a.emit(JSR, Auxcode.NONE, i32be(8))
      discard a.op0(RET)
      discard a.cI(42)
      discard a.op0(RET)
      check a.intOf == 42

  test "ACTION native dispatch, return kinds, injected clock":
    block:
      var vm = newVm()
      vm.defineNative(300, "sub", @[nkInt, nkInt], nrInt, subHandler)
      var a: Asm
      discard a.cI(3)    # arg1
      discard a.cI(10)   # arg0 (top)
      discard a.act(300, 2)
      discard a.op0(RET)
      check execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState()).intVal == 7
    block:
      var vm = newVm()
      vm.clock = proc(): int64 = 1234
      vm.defineNative(301, "now", @[], nrInt, clockHandler)
      var a: Asm
      discard a.act(301, 0)
      discard a.op0(RET)
      check execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState()).intVal == 1234
    block:
      var vm = newVm()
      vm.defineNative(302, "vec", @[nkInt], nrVector, vecRetHandler)
      var a: Asm
      discard a.cI(5)
      discard a.act(302, 1)
      discard a.op0(RET)
      let r = execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState())
      check r.kind == vkFloat
      check abs(r.floatVal - 5.0'f32) < 1e-6   # top slot is z
    block:
      var a: Asm
      discard a.act(999, 0)
      discard a.op0(RET)
      var vm = newVm()
      expect VmError:
        discard execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState())

  test "resource limits: steps, stack, call depth":
    block:
      var a: Asm
      discard a.emit(JMP, Auxcode.NONE, i32be(0))
      var vm = newVm(maxSteps = 100)
      try:
        discard execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState())
        check false
      except VmError as e:
        check e.msg.contains("step limit")
    block:
      var a: Asm
      discard a.cI(1); discard a.cI(2); discard a.cI(3); discard a.cI(4)
      discard a.op0(RET)
      var vm = newVm(maxStackSlots = 3)
      try:
        discard execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState())
        check false
      except VmError as e:
        check e.msg.contains("stack overflow")
    block:
      var a: Asm
      discard a.emit(JSR, Auxcode.NONE, i32be(0))
      discard a.op0(RET)
      var vm = newVm(maxCallDepth = 4)
      try:
        discard execute(vm, newScript(vm, loadNcs(a.bytes)), ScriptState())
        check false
      except VmError as e:
        check e.msg.contains("call depth")

  test "real compiled script executes with stub natives (local; skipped if absent)":
    const ncsPath = "/tmp/tester_mod/clickforgold.ncs"
    if not fileExists(ncsPath):
      skip()
    else:
      vmlog.setLen(0)
      var vm = newVm()
      vm.defineNative(826, "GetPlaceableLastClickedBy", @[], nrObject, hGetPlaceable)
      vm.defineNative(322, "GiveGoldToCreature", @[nkObject, nkInt], nrVoid, hGiveGold)
      vm.defineNative(526, "FloatingTextStringOnCreature",
                      @[nkString, nkObject, nkInt, nkInt], nrVoid, hFloatText)
      let prog = loadNcsFile(ncsPath)
      let s = newScript(vm, prog)
      discard execute(vm, s, ScriptState())
      check vmlog == @[
        "GetPlaceableLastClickedBy",
        "GiveGold:4660:30000",
        "FloatText:Granted Gold:4660:0:1"]

  test "script state globals/locals, entry offset, STORE_STATE":
    block:  # top after state push is locals[0]
      var a: Asm
      discard a.op0(RET)
      var state = ScriptState(globals: @[vmInt(10)], locals: @[vmInt(20)])
      let r = runAsm(a, newVm(), state)
      check r.intVal == 20
    block:  # CPTOPSP -8 reaches globals[0]
      var a: Asm
      discard a.emit(RUNSTACK_COPY, Auxcode.NONE, i32be(-8) & u16be(4))
      discard a.op0(RET)
      var state = ScriptState(globals: @[vmInt(10)], locals: @[vmInt(20)])
      let r = runAsm(a, newVm(), state)
      check r.intVal == 10
    block:  # entry offset selects a second function
      var a: Asm
      discard a.cI(1)
      discard a.op0(RET)   # offsets 0..7
      discard a.cI(2)
      discard a.op0(RET)   # offsets 8..
      let r = runAsm(a, newVm(), ScriptState(), entryOffset = 8)
      check r.intVal == 2
    block:  # STORE_STATE captures globals/locals
      var a: Asm
      discard a.emit(STORE_STATE, TYPE_VOID, i32be(4) & i32be(4))
      discard a.op0(RET)
      var vm = newVm()
      var state = ScriptState(globals: @[vmInt(7)], locals: @[vmInt(8)])
      discard runAsm(a, vm, state)
      check vm.storedState.globals.len == 1
      check vm.storedState.globals[0].intVal == 7
      check vm.storedState.locals.len == 1
      check vm.storedState.locals[0].intVal == 8
