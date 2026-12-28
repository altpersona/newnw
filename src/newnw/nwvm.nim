## NWScript bytecode VM core (M1.2).
## Semantics follow the reference NCS VM conventions (4-byte stack slots,
## negative SP/BP offsets, jump offsets relative to instruction start).
## No engine access except explicitly registered natives; engine clock is
## injected.

import std/tables

import newnw/ncs
import neverwinter/nwscript/nwasm

type
  VmError* = object of CatchableError

  VmValueKind* = enum
    vkInt, vkFloat, vkString, vkObject, vkLocation, vkVector, vkAction, vkEffect,
    vkItemProperty

  VmAction* = ref object
    ## An NWScript action: a code entry in a program plus a snapshot of the
    ## frame that captured it, so delayed/assigned code reads the same locals.
    program*: NcsProgram
    entryOffset*: int         # STORE_STATE offset + aux (compiler contract)
    stack*: seq[VmValue]      # captured frame, slots 0..sp
    bp*: int
    sp*: int

  VmValue* = object
    case kind*: VmValueKind
    of vkInt: intVal*: int32
    of vkFloat: floatVal*: float32
    of vkString: strVal*: string
    of vkObject: objVal*: uint32
    of vkLocation: locVal*: uint32
    of vkVector: vecVal*: array[3, float32]
    of vkAction: actVal*: VmAction
    of vkEffect: effectVal*: uint32
    of vkItemProperty: ipVal*: uint32

  NativeKind* = enum nkInt, nkFloat, nkString, nkObject, nkVector, nkLocation,
                    nkAction, nkEffect, nkItemProperty
  NativeRet* = enum nrVoid, nrInt, nrFloat, nrString, nrObject, nrVector,
                    nrLocation, nrAction, nrEffect, nrItemProperty

  Vm* = ref object
    natives*: Table[uint16, VmNative]
    maxSteps*: int64
    maxStackSlots*: int
    maxCallDepth*: int
    clock*: proc(): int64       # injected engine clock (arbitrary units)
    steps*: int64
    storedState*: ScriptState

  VmNative* = object
    name*: string
    argKinds*: seq[NativeKind]
    retKind*: NativeRet
    handler*: proc(vm: Vm, args: seq[VmValue]): VmValue

  ScriptState* = object
    globals*: seq[VmValue]
    locals*: seq[VmValue]
    entryOffset*: int

  VmScript* = ref object
    vm*: Vm
    program*: NcsProgram
    offsetToPc*: Table[int, int]
    pc*: int
    stack*: seq[VmValue]
    sp*: int                    # top slot index; -1 = empty
    bp*: int                    # base slot index; -1 = none
    retStack*: seq[int]
    finished*: bool
    result*: VmValue
    savedAction*: VmAction   # action captured by the last STORE_STATE

proc vmInt*(v: int32): VmValue = VmValue(kind: vkInt, intVal: v)
proc vmFloat*(v: float32): VmValue = VmValue(kind: vkFloat, floatVal: v)
proc vmString*(s: string): VmValue = VmValue(kind: vkString, strVal: s)
proc vmObject*(o: uint32): VmValue = VmValue(kind: vkObject, objVal: o)
proc vmLocation*(l: uint32): VmValue = VmValue(kind: vkLocation, locVal: l)
proc vmVector*(x, y, z: float32): VmValue =
  VmValue(kind: vkVector, vecVal: [x, y, z])
proc vmAction*(a: VmAction): VmValue = VmValue(kind: vkAction, actVal: a)
proc vmEffect*(e: uint32): VmValue = VmValue(kind: vkEffect, effectVal: e)
proc vmItemProperty*(h: uint32): VmValue =
  VmValue(kind: vkItemProperty, ipVal: h)

proc `$`*(v: VmValue): string =
  case v.kind
  of vkInt: $v.intVal
  of vkFloat: $v.floatVal
  of vkString: "\"" & v.strVal & "\""
  of vkObject: "obj:" & $v.objVal
  of vkLocation: "loc:" & $v.locVal
  of vkVector: "(" & $v.vecVal[0] & "," & $v.vecVal[1] & "," &
               $v.vecVal[2] & ")"
  of vkAction: "action:" & $v.actVal.entryOffset
  of vkEffect: "eff:" & $v.effectVal
  of vkItemProperty: "ip:" & $v.ipVal

proc newVm*(maxSteps: int64 = 1_000_000, maxStackSlots = 4096,
            maxCallDepth = 1024): Vm =
  result = Vm(maxSteps: maxSteps, maxStackSlots: maxStackSlots,
              maxCallDepth: maxCallDepth,
              clock: proc(): int64 = 0,
              natives: initTable[uint16, VmNative]())

proc defineNative*(vm: Vm, id: uint16, name: string,
                   argKinds: seq[NativeKind], retKind: NativeRet,
                   handler: proc(vm: Vm, args: seq[VmValue]): VmValue) =
  vm.natives[id] = VmNative(name: name, argKinds: argKinds,
                            retKind: retKind, handler: handler)

proc newScript*(vm: Vm, program: NcsProgram): VmScript =
  result = VmScript(vm: vm, program: program, sp: -1, bp: -1)
  for i, op in program.ops:
    result.offsetToPc[op.offset] = i

# ---- stack primitives (slot-addressed, like xoreos NCSStack) ----

proc pushSlot(s: VmScript, v: VmValue) =
  if s.sp + 1 >= s.vm.maxStackSlots:
    raise newException(VmError, "VM stack overflow (maxStackSlots=" &
      $s.vm.maxStackSlots & ")")
  inc s.sp
  if s.sp < s.stack.len:
    s.stack[s.sp] = v
  else:
    s.stack.add v

proc popSlot(s: VmScript): VmValue =
  if s.sp < 0:
    raise newException(VmError, "VM stack underflow")
  result = s.stack[s.sp]
  dec s.sp

proc topSlot(s: VmScript): VmValue =
  if s.sp < 0:
    raise newException(VmError, "VM stack underflow")
  s.stack[s.sp]

proc getStackPtrBytes(s: VmScript): int =
  (s.sp + 1) * -4

proc setStackPtrBytes(s: VmScript, pos: int) =
  if pos > 0 or (pos mod 4) != 0:
    raise newException(VmError, "illegal stack pointer " & $pos)
  let newSp = (pos div -4) - 1
  if newSp + 1 > s.vm.maxStackSlots:
    raise newException(VmError, "VM stack overflow (maxStackSlots=" &
      $s.vm.maxStackSlots & ")")
  if newSp >= 0:
    while s.stack.len <= newSp:
      s.stack.add VmValue(kind: vkInt, intVal: 0)
  s.sp = newSp

proc getBasePtrBytes(s: VmScript): int =
  (s.bp + 1) * -4

proc setBasePtrBytes(s: VmScript, pos: int) =
  if pos > 0 or (pos mod 4) != 0:
    raise newException(VmError, "illegal base pointer " & $pos)
  s.bp = (pos div -4) - 1

proc relSpIndex(s: VmScript, pos: int32): int =
  if pos > -4 or (int(pos) mod 4) != 0:
    raise newException(VmError, "illegal SP offset " & $pos)
  let idx = s.sp + 1 - (int(-pos) div 4)
  if idx < 0 or idx > s.sp:
    raise newException(VmError, "SP offset " & $pos & " out of range")
  idx

proc relBpIndex(s: VmScript, pos: int32): int =
  if pos > -4 or (int(pos) mod 4) != 0:
    raise newException(VmError, "illegal BP offset " & $pos)
  let idx = s.bp + 1 - (int(-pos) div 4)
  if idx < 0 or idx > s.bp:
    raise newException(VmError, "BP offset " & $pos & " out of range")
  idx

proc getRelSP(s: VmScript, pos: int32): VmValue =
  s.stack[s.relSpIndex(pos)]

proc setRelSP(s: VmScript, pos: int32, v: VmValue) =
  s.stack[s.relSpIndex(pos)] = v

proc getRelBP(s: VmScript, pos: int32): VmValue =
  s.stack[s.relBpIndex(pos)]

proc setRelBP(s: VmScript, pos: int32, v: VmValue) =
  s.stack[s.relBpIndex(pos)] = v

proc takeInt(s: VmScript): int32 =
  let v = s.popSlot()
  if v.kind != vkInt:
    raise newException(VmError, "expected int on stack, got " & $v.kind)
  v.intVal

proc takeFloat(s: VmScript): float32 =
  let v = s.popSlot()
  if v.kind != vkFloat:
    raise newException(VmError, "expected float on stack, got " & $v.kind)
  v.floatVal

proc takeString(s: VmScript): string =
  let v = s.popSlot()
  if v.kind != vkString:
    raise newException(VmError, "expected string on stack, got " & $v.kind)
  v.strVal

proc pushVector(s: VmScript, x, y, z: float32) =
  # xoreos layout: push x, then y, then z (top = z)
  s.pushSlot(vmFloat(x))
  s.pushSlot(vmFloat(y))
  s.pushSlot(vmFloat(z))

proc takeVector(s: VmScript): tuple[x, y, z: float32] =
  let z = s.takeFloat()
  let y = s.takeFloat()
  let x = s.takeFloat()
  (x, y, z)

proc sameValue(a, b: VmValue): bool =
  if a.kind != b.kind: return false
  case a.kind
  of vkInt: a.intVal == b.intVal
  of vkFloat: a.floatVal == b.floatVal
  of vkString: a.strVal == b.strVal
  of vkObject: a.objVal == b.objVal
  of vkLocation: a.locVal == b.locVal
  of vkVector: a.vecVal == b.vecVal
  of vkAction: a.actVal == b.actVal
  of vkEffect: a.effectVal == b.effectVal
  of vkItemProperty: a.ipVal == b.ipVal

proc auxIntInt(aux: Auxcode): bool = aux == TYPETYPE_INTEGER_INTEGER
proc auxFloatFloat(aux: Auxcode): bool = aux == TYPETYPE_FLOAT_FLOAT
proc auxIntFloat(aux: Auxcode): bool = aux == TYPETYPE_INTEGER_FLOAT
proc auxFloatInt(aux: Auxcode): bool = aux == TYPETYPE_FLOAT_INTEGER
proc auxStringString(aux: Auxcode): bool = aux == TYPETYPE_STRING_STRING
proc auxVectorVector(aux: Auxcode): bool = aux == TYPETYPE_VECTOR_VECTOR
proc auxVectorFloat(aux: Auxcode): bool = aux == TYPETYPE_VECTOR_FLOAT
proc auxFloatVector(aux: Auxcode): bool = aux == TYPETYPE_FLOAT_VECTOR

proc ashr32(v: int32, n: int32): int32 =
  ## Arithmetic shift right (NWScript shift ops are signed shifts).
  if n < 0: return 0
  if n >= 32: return (if v < 0: -1'i32 else: 0'i32)
  result = v shr n
  if v < 0:
    result = result or (not 0'i32 shl (32 - n))

proc doArith(s: VmScript, op: Opcode, aux: Auxcode) =
  case op
  of ADD:
    if auxIntInt(aux):
      let b = s.takeInt(); let a = s.takeInt()
      s.pushSlot(vmInt(a +% b))
    elif auxFloatFloat(aux):
      let b = s.takeFloat(); let a = s.takeFloat()
      s.pushSlot(vmFloat(a + b))
    elif auxIntFloat(aux):
      let b = s.takeFloat(); let a = s.takeInt()
      s.pushSlot(vmFloat(float32(a) + b))
    elif auxFloatInt(aux):
      let b = s.takeInt(); let a = s.takeFloat()
      s.pushSlot(vmFloat(a + float32(b)))
    elif auxStringString(aux):
      let b = s.takeString(); let a = s.takeString()
      s.pushSlot(vmString(a & b))
    elif auxVectorVector(aux):
      let b = s.takeVector(); let a = s.takeVector()
      s.pushVector(a.x + b.x, a.y + b.y, a.z + b.z)
    else:
      raise newException(VmError, "ADD bad aux " & $aux)
  of SUB:
    if auxIntInt(aux):
      let b = s.takeInt(); let a = s.takeInt()
      s.pushSlot(vmInt(a -% b))
    elif auxFloatFloat(aux):
      let b = s.takeFloat(); let a = s.takeFloat()
      s.pushSlot(vmFloat(a - b))
    elif auxIntFloat(aux):
      let b = s.takeFloat(); let a = s.takeInt()
      s.pushSlot(vmFloat(float32(a) - b))
    elif auxFloatInt(aux):
      let b = s.takeInt(); let a = s.takeFloat()
      s.pushSlot(vmFloat(a - float32(b)))
    elif auxVectorVector(aux):
      let b = s.takeVector(); let a = s.takeVector()
      s.pushVector(a.x - b.x, a.y - b.y, a.z - b.z)
    else:
      raise newException(VmError, "SUB bad aux " & $aux)
  of MUL:
    if auxIntInt(aux):
      let b = s.takeInt(); let a = s.takeInt()
      s.pushSlot(vmInt(a *% b))
    elif auxFloatFloat(aux):
      let b = s.takeFloat(); let a = s.takeFloat()
      s.pushSlot(vmFloat(a * b))
    elif auxIntFloat(aux):
      let b = s.takeFloat(); let a = s.takeInt()
      s.pushSlot(vmFloat(float32(a) * b))
    elif auxFloatInt(aux):
      let b = s.takeInt(); let a = s.takeFloat()
      s.pushSlot(vmFloat(a * float32(b)))
    elif auxVectorFloat(aux):
      let b = s.takeFloat(); let a = s.takeVector()
      s.pushVector(a.x * b, a.y * b, a.z * b)
    elif auxFloatVector(aux):
      let b = s.takeVector(); let a = s.takeFloat()
      s.pushVector(a * b.x, a * b.y, a * b.z)
    else:
      raise newException(VmError, "MUL bad aux " & $aux)
  of DIV:
    if auxIntInt(aux):
      let b = s.takeInt(); let a = s.takeInt()
      if b == 0: raise newException(VmError, "integer divide by zero")
      if a == low(int32) and b == -1:
        raise newException(VmError, "integer divide overflow")
      s.pushSlot(vmInt(a div b))
    elif auxFloatFloat(aux):
      let b = s.takeFloat(); let a = s.takeFloat()
      if b == 0.0'f32: raise newException(VmError, "float divide by zero")
      s.pushSlot(vmFloat(a / b))
    elif auxIntFloat(aux):
      let b = s.takeFloat(); let a = s.takeInt()
      if b == 0.0'f32: raise newException(VmError, "float divide by zero")
      s.pushSlot(vmFloat(float32(a) / b))
    elif auxFloatInt(aux):
      let b = s.takeInt(); let a = s.takeFloat()
      if b == 0: raise newException(VmError, "float divide by zero")
      s.pushSlot(vmFloat(a / float32(b)))
    elif auxVectorFloat(aux):
      let b = s.takeFloat(); let a = s.takeVector()
      if b == 0.0'f32: raise newException(VmError, "float divide by zero")
      s.pushVector(a.x / b, a.y / b, a.z / b)
    elif auxFloatVector(aux):
      let b = s.takeVector(); let a = s.takeFloat()
      if b.x == 0.0'f32 or b.y == 0.0'f32 or b.z == 0.0'f32:
        raise newException(VmError, "float divide by zero")
      s.pushVector(a / b.x, a / b.y, a / b.z)
    else:
      raise newException(VmError, "DIV bad aux " & $aux)
  of MODULUS:
    if not auxIntInt(aux): raise newException(VmError, "MOD bad aux")
    let b = s.takeInt(); let a = s.takeInt()
    if b == 0: raise newException(VmError, "modulus by zero")
    if a < 0 or b < 0: raise newException(VmError, "modulus by negative")
    s.pushSlot(vmInt(a mod b))
  else:
    raise newException(VmError, "not arithmetic op " & $op)

proc resolveJump(s: VmScript, op: NcsOp): int =
  let target = op.offset + int(op.intVal)
  if not s.offsetToPc.hasKey(target):
    raise newException(VmError, "jump target " & $target &
      " is not an instruction boundary")
  s.offsetToPc[target]

proc popForKind(s: VmScript, k: NativeKind): VmValue =
  case k
  of nkInt: vmInt(s.takeInt())
  of nkFloat: vmFloat(s.takeFloat())
  of nkString: vmString(s.takeString())
  of nkObject:
    let v = s.popSlot()
    if v.kind == vkObject: return v
    if v.kind == vkInt: return vmObject(cast[uint32](v.intVal))
    raise newException(VmError, "expected object on stack, got " & $v.kind)
  of nkLocation:
    let v = s.popSlot()
    if v.kind == vkLocation: return v
    if v.kind == vkInt: return vmLocation(cast[uint32](v.intVal))
    raise newException(VmError, "expected location on stack, got " & $v.kind)
  of nkAction:
    let v = s.popSlot()
    if v.kind == vkAction: return v
    raise newException(VmError, "expected action on stack, got " & $v.kind)
  of nkVector:
    let v = s.takeVector()
    vmVector(v.x, v.y, v.z)
  of nkEffect:
    let v = s.popSlot()
    if v.kind == vkEffect: return v
    if v.kind == vkInt: return vmEffect(cast[uint32](v.intVal))
    raise newException(VmError, "expected effect on stack, got " & $v.kind)
  of nkItemProperty:
    let v = s.popSlot()
    if v.kind == vkItemProperty: return v
    if v.kind == vkInt: return vmItemProperty(cast[uint32](v.intVal))
    raise newException(VmError, "expected itemproperty on stack, got " &
      $v.kind)

proc pushReturn(s: VmScript, k: NativeRet, v: VmValue) =
  case k
  of nrVoid: discard
  of nrInt: s.pushSlot(vmInt(v.intVal))
  of nrFloat: s.pushSlot(vmFloat(v.floatVal))
  of nrString: s.pushSlot(vmString(v.strVal))
  of nrObject: s.pushSlot(vmObject(v.objVal))
  of nrLocation: s.pushSlot(vmLocation(v.locVal))
  of nrVector: s.pushVector(v.vecVal[0], v.vecVal[1], v.vecVal[2])
  of nrAction: s.pushSlot(v)
  of nrEffect: s.pushSlot(vmEffect(v.effectVal))
  of nrItemProperty: s.pushSlot(vmItemProperty(v.ipVal))

proc runAction(s: VmScript, op: NcsOp) =
  let vm = s.vm
  if not vm.natives.hasKey(op.command):
    raise newException(VmError, "unimplemented native command " &
      $op.command & " (argc " & $op.commandParam & ")")
  let spec = vm.natives[op.command]
  if op.commandParam != uint8(spec.argKinds.len):
    raise newException(VmError, "native " & spec.name & " arg count mismatch: " &
      $op.commandParam & " vs " & $spec.argKinds.len)
  var args = newSeq[VmValue](spec.argKinds.len)
  for i in 0 ..< spec.argKinds.len:
    let kind = spec.argKinds[i]
    if kind == nkAction:
      # Action arguments are not stack values: the compiler emits
      # STORE_STATE before the call and the action travels in its state.
      if s.savedAction.isNil:
        raise newException(VmError, "native " & spec.name &
          " expects an action but no STORE_STATE was executed")
      args[i] = vmAction(s.savedAction)
      s.savedAction = nil
    else:
      args[i] = s.popForKind(kind)
  let ret = spec.handler(vm, args)
  s.pushReturn(spec.retKind, ret)

proc execOp(s: VmScript, op: NcsOp): int =
  ## Executes one instruction; returns the next pc (-1 means use pc+1).
  result = -1
  case op.op
  of NO_OPERATION, STORE_IP:
    discard

  of JMP:
    result = s.resolveJump(op)
  of JZ:
    let cond = s.takeInt()
    if cond == 0: result = s.resolveJump(op)
  of JNZ:
    let cond = s.takeInt()
    if cond != 0: result = s.resolveJump(op)
  of JSR:
    if s.retStack.len >= s.vm.maxCallDepth:
      raise newException(VmError, "VM call depth exceeded")
    s.retStack.add s.pc + 1
    result = s.resolveJump(op)
  of RET:
    if s.retStack.len == 0:
      s.finished = true
      s.result = if s.sp >= 0: s.topSlot() else: vmInt(0)
    else:
      result = s.retStack.pop()

  of RUNSTACK_ADD:
    case op.aux
    of TYPE_INTEGER: s.pushSlot(vmInt(0))
    of TYPE_FLOAT: s.pushSlot(vmFloat(0))
    of TYPE_STRING: s.pushSlot(vmString(""))
    of TYPE_OBJECT: s.pushSlot(vmObject(0))
    of TYPE_ENGST0:
      s.pushSlot(vmEffect(0))
    of TYPE_ENGST4:
      s.pushSlot(vmItemProperty(0))
    of TYPE_ENGST1..TYPE_ENGST3, TYPE_ENGST5..TYPE_ENGST9:
      s.pushSlot(vmLocation(0))
    else:
      raise newException(VmError, "RSADD bad aux " & $op.aux)

  of CONSTANT:
    case op.kind
    of nkConstInt: s.pushSlot(vmInt(op.intVal))
    of nkConstFloat: s.pushSlot(vmFloat(op.floatVal))
    of nkConstString: s.pushSlot(vmString(op.strVal))
    of nkConstObject: s.pushSlot(vmObject(op.uintVal))
    of nkConstLoc: s.pushSlot(vmLocation(op.uintVal))
    of nkConstJson: s.pushSlot(vmString(op.strVal))
    else:
      raise newException(VmError, "CONSTANT bad kind " & $op.kind)

  of MODIFY_STACK_POINTER:
    s.setStackPtrBytes(s.getStackPtrBytes() - int(op.intVal))

  of INCREMENT, DECREMENT, INCREMENT_BASE, DECREMENT_BASE:
    let delta = if op.op in {INCREMENT, INCREMENT_BASE}: 1'i32 else: -1'i32
    let isBase = op.op in {INCREMENT_BASE, DECREMENT_BASE}
    let idx = if isBase: s.relBpIndex(op.intVal)
              else: s.relSpIndex(op.intVal)
    let v = s.stack[idx]
    if v.kind != vkInt:
      raise newException(VmError, "INC/DEC on non-int")
    s.stack[idx] = vmInt(v.intVal + delta)

  of SAVE_BASE_POINTER:
    s.pushSlot(vmInt(int32(s.getBasePtrBytes())))
    s.setBasePtrBytes(s.getStackPtrBytes())
  of RESTORE_BASE_POINTER:
    let v = s.takeInt()
    s.setBasePtrBytes(int(v))

  of RUNSTACK_COPY:
    let offset = op.intVal
    let size = int(op.shortVal)
    if size < 0 or (size mod 4) != 0:
      raise newException(VmError, "CPTOPSP bad size")
    var left = size
    while left > 0:
      s.pushSlot(s.getRelSP(offset))
      left -= 4
  of RUNSTACK_COPY_BASE:
    var offset = int32(op.intVal - 4)
    let size = int(op.shortVal)
    if size < 0 or (size mod 4) != 0:
      raise newException(VmError, "CPTOPBP bad size")
    var left = size
    while left > 0:
      s.pushSlot(s.getRelBP(offset))
      offset += 4
      left -= 4
  of ASSIGNMENT:
    var offset = op.intVal
    let size = int(op.wordVal)
    if (size mod 4) != 0:
      raise newException(VmError, "CPDOWNSP bad size")
    var startPos = -size
    var left = size
    while left > 0:
      s.setRelSP(offset, s.getRelSP(int32(startPos)))
      startPos += 4
      offset += 4
      left -= 4
  of ASSIGNMENT_BASE:
    var offset = int32(op.intVal - 4)
    let size = int(op.wordVal)
    if (size mod 4) != 0:
      raise newException(VmError, "CPDOWNBP bad size")
    var startPos = -size
    var left = size
    while left > 0:
      s.setRelBP(offset, s.getRelSP(int32(startPos)))
      startPos += 4
      offset += 4
      left -= 4

  of LOGICAL_AND:
    let b = s.takeInt(); let a = s.takeInt()
    s.pushSlot(vmInt(if a != 0 and b != 0: 1 else: 0))
  of LOGICAL_OR:
    let b = s.takeInt(); let a = s.takeInt()
    s.pushSlot(vmInt(if a != 0 or b != 0: 1 else: 0))
  of INCLUSIVE_OR:
    let b = s.takeInt(); let a = s.takeInt()
    s.pushSlot(vmInt(a or b))
  of EXCLUSIVE_OR:
    let b = s.takeInt(); let a = s.takeInt()
    s.pushSlot(vmInt(a xor b))
  of BOOLEAN_AND:
    let b = s.takeInt(); let a = s.takeInt()
    s.pushSlot(vmInt(a and b))
  of BOOLEAN_NOT:
    let a = s.takeInt()
    s.pushSlot(vmInt(if a == 0: 1 else: 0))
  of ONES_COMPLEMENT:
    let a = s.takeInt()
    s.pushSlot(vmInt(not a))
  of NEGATION:
    case op.aux
    of TYPE_INTEGER:
      let a = s.takeInt(); s.pushSlot(vmInt(-a))
    of TYPE_FLOAT:
      let a = s.takeFloat(); s.pushSlot(vmFloat(-a))
    else:
      raise newException(VmError, "NEG bad aux " & $op.aux)

  of EQUAL, NOT_EQUAL, GEQ, GT, LT, LEQ:
    if op.op in {EQUAL, NOT_EQUAL} and op.kind == nkStructCompare:
      let n = int(op.wordVal) div 4
      var a = newSeq[VmValue](n)
      var b = newSeq[VmValue](n)
      for i in 0 ..< n: a[i] = s.popSlot()
      for i in 0 ..< n: b[i] = s.popSlot()
      var eq = true
      for i in 0 ..< n:
        if not sameValue(a[i], b[i]): eq = false; break
      s.pushSlot(vmInt(if (if op.op == EQUAL: eq else: not eq): 1 else: 0))
    else:
      let b = s.popSlot()
      let a = s.popSlot()
      case op.op
      of EQUAL, NOT_EQUAL:
        let eq = sameValue(a, b)
        s.pushSlot(vmInt(if (if op.op == EQUAL: eq else: not eq): 1 else: 0))
      of GEQ, GT, LT, LEQ:
        var res: bool
        if op.aux == TYPETYPE_INTEGER_INTEGER:
          if a.kind != vkInt or b.kind != vkInt:
            raise newException(VmError, "int compare on non-int")
          res = case op.op
            of GEQ: a.intVal >= b.intVal
            of GT: a.intVal > b.intVal
            of LT: a.intVal < b.intVal
            else: a.intVal <= b.intVal
        elif op.aux == TYPETYPE_FLOAT_FLOAT:
          if a.kind != vkFloat or b.kind != vkFloat:
            raise newException(VmError, "float compare on non-float")
          res = case op.op
            of GEQ: a.floatVal >= b.floatVal
            of GT: a.floatVal > b.floatVal
            of LT: a.floatVal < b.floatVal
            else: a.floatVal <= b.floatVal
        else:
          raise newException(VmError, "compare bad aux " & $op.aux)
        s.pushSlot(vmInt(if res: 1 else: 0))
      else: discard

  of SHIFT_LEFT:
    let shift = int(s.takeInt())
    let a = s.takeInt()
    s.pushSlot(vmInt(a shl (shift and 31)))
  of SHIFT_RIGHT:
    let shift = int(s.takeInt())
    let a = s.takeInt()
    if a < 0:
      s.pushSlot(vmInt(-ashr32(-a, int32(shift))))
    else:
      s.pushSlot(vmInt(ashr32(a, int32(shift))))
  of USHIFT_RIGHT:
    let shift = int(s.takeInt())
    let a = s.takeInt()
    s.pushSlot(vmInt(ashr32(a, int32(shift))))

  of ADD, SUB, MUL, DIV, MODULUS:
    doArith(s, op.op, op.aux)

  of DE_STRUCT:
    let stackSize = int(op.s1)
    let dontRemoveOffset = int(op.s2)
    let dontRemoveSize = int(op.s3)
    if (stackSize mod 4) != 0 or (dontRemoveOffset mod 4) != 0 or
       (dontRemoveSize mod 4) != 0:
      raise newException(VmError, "DESTRUCT bad sizes")
    var tmp: seq[VmValue] = @[]
    var left = stackSize
    while left > 0:
      if left <= dontRemoveOffset + dontRemoveSize and
         left > dontRemoveOffset:
        tmp.add s.topSlot()
      discard s.popSlot()
      left -= 4
    for i in countdown(tmp.high, 0):
      s.pushSlot(tmp[i])

  of STORE_STATE:
    let sizeBP = int(op.intVal)
    let sizeSP = int(op.intVal2)
    if (sizeBP mod 4) != 0 or (sizeSP mod 4) != 0:
      raise newException(VmError, "STORE_STATE bad sizes")
    var st = ScriptState(entryOffset: op.offset + ord(op.aux))
    # the saved windows never reach past the live stack
    var posBP = -4'i32
    var n = min(sizeBP, (s.bp + 1) * 4)
    while n > 0:
      st.globals.add s.getRelBP(posBP)
      posBP -= 4
      n -= 4
    var posSP = -4'i32
    n = min(sizeSP, (s.sp + 1) * 4)
    while n > 0:
      st.locals.add s.getRelSP(posSP)
      posSP -= 4
      n -= 4
    # Official compiler contract (verified 2026-12-28 against its output):
    # an action site is `STORE_STATE 0,<frame bytes>` + aux 0x10, then a JMP
    # over the inline action body; the body starts at offset + aux.
    # Action values are not stack values (scriptcompfinalcode.cpp): the
    # state stays in the VM and a native with an nkAction parameter takes
    # it; the stack is left untouched.
    if op.aux == Auxcode.NONE:
      st.entryOffset = op.offset + op.byteLen
    s.vm.storedState = st
    var frame: seq[VmValue] = @[]
    if s.sp >= 0: frame = s.stack[0 .. s.sp]
    s.savedAction = VmAction(program: s.program,
                             entryOffset: st.entryOffset,
                             stack: frame, bp: s.bp, sp: s.sp)

  of EXECUTE_COMMAND:
    s.runAction(op)

proc runFrom(vm: Vm, s: VmScript, entryOffset: int): VmValue

proc execute*(vm: Vm, s: VmScript, state: ScriptState,
              entryOffset = 0): VmValue =
  ## Runs the script from `entryOffset` with state globals/locals pushed,
  ## stops on RET with empty return stack (or end of code).
  s.stack.setLen(0)
  s.sp = -1
  s.bp = -1
  s.retStack.setLen(0)
  vm.steps = 0

  # Globals are pushed in reverse so globals[0] ends on top; BP is anchored
  # there, then locals are pushed in reverse (matches xoreos NCSFile::run).
  for i in countdown(state.globals.high, 0):
    s.pushSlot(state.globals[i])
  s.setBasePtrBytes(s.getStackPtrBytes())
  for i in countdown(state.locals.high, 0):
    s.pushSlot(state.locals[i])

  runFrom(vm, s, entryOffset)

proc executeAction*(vm: Vm, a: VmAction): VmValue =
  ## Runs a captured action on its own frame snapshot with an empty return
  ## stack (its final RET ends the run).
  let s = newScript(vm, a.program)
  s.stack = a.stack
  s.sp = a.sp
  s.bp = a.bp
  s.retStack.setLen(0)
  vm.steps = 0
  runFrom(vm, s, a.entryOffset)

proc runFrom(vm: Vm, s: VmScript, entryOffset: int): VmValue =
  s.finished = false
  s.result = vmInt(0)
  if not s.offsetToPc.hasKey(entryOffset):
    raise newException(VmError, "entry offset " & $entryOffset &
      " is not an instruction boundary")
  s.pc = s.offsetToPc[entryOffset]

  while not s.finished:
    if vm.maxSteps > 0 and vm.steps >= vm.maxSteps:
      raise newException(VmError, "VM step limit exceeded (" &
        $vm.maxSteps & " instructions)")
    inc vm.steps
    if s.pc < 0 or s.pc >= s.program.ops.len:
      s.finished = true
      s.result = if s.sp >= 0: s.topSlot() else: vmInt(0)
      break
    let op = s.program.ops[s.pc]
    let nextPc = s.execOp(op)
    if not s.finished:
      s.pc = if nextPc >= 0: nextPc else: s.pc + 1

  result = s.result
