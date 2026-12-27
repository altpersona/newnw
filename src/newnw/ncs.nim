## NCS bytecode loader + typed instruction decode (M1.1).
## Reuses neverwinter/nwscript/nwasm for raw instruction framing.

import std/streams

import neverwinter/nwscript/nwasm
export Opcode, Auxcode, Instr

const NcsMagic* = "NCS V1.0"
const NcsHeaderSize* = 13   # 8 magic + 1 version ('B') + 4 size (nwasm skips 13)

type
  NcsOpKind* = enum
    nkSimple
    nkConstInt
    nkConstFloat
    nkConstString
    nkConstObject
    nkConstLoc
    nkConstJson
    nkJump
    nkStoreState
    nkModifySp
    nkExecuteCommand
    nkStackCopy
    nkStackAssign
    nkIncDec
    nkDestruct
    nkStructCompare

  NcsOp* = object
    op*: Opcode
    aux*: Auxcode
    kind*: NcsOpKind
    offset*: int        # byte offset from start of instruction stream
    byteLen*: int
    intVal*: int32      # const int, jump delta, stack loc, state arg 1
    intVal2*: int32     # STORE_STATE arg 2
    uintVal*: uint32    # const object / location preset
    floatVal*: float32
    strVal*: string
    command*: uint16
    commandParam*: uint8
    wordVal*: uint16    # assignment size / struct compare size
    shortVal*: int16    # stack copy size
    s1*, s2*, s3*: uint16  # DESTRUCT sizes

  NcsProgram* = object
    hasHeader*: bool
    bodyOffset*: int    # bytes skipped before instruction stream (0 or 13)
    instructions*: seq[Instr]
    ops*: seq[NcsOp]

proc decodeInstr*(i: Instr, offset = 0): NcsOp =
  result.op = i.op
  result.aux = i.aux
  result.offset = offset
  result.byteLen = i.len

  case i.op
  of CONSTANT:
    case i.aux
    of TYPE_INTEGER:
      result.kind = nkConstInt
      if i.extra.len >= 4: result.intVal = unpackExtra[int32](i)
    of TYPE_FLOAT:
      result.kind = nkConstFloat
      if i.extra.len >= 4: result.floatVal = unpackExtra[float32](i)
    of TYPE_STRING:
      if i.extra.len >= 2:
        let n = int(unpackExtra[uint16](i))
        result.kind = nkConstString
        if i.extra.len >= 2 + n: result.strVal = i.extra[2 ..< 2 + n]
    of TYPE_OBJECT:
      result.kind = nkConstObject
      if i.extra.len >= 4: result.uintVal = unpackExtra[uint32](i)
    of TYPE_ENGST2:
      result.kind = nkConstLoc
      if i.extra.len >= 4: result.uintVal = unpackExtra[uint32](i)
    of TYPE_ENGST7:
      if i.extra.len >= 2:
        let n = int(unpackExtra[uint16](i))
        result.kind = nkConstJson
        if i.extra.len >= 2 + n: result.strVal = i.extra[2 ..< 2 + n]
    else:
      result.kind = nkSimple
  of JZ, JMP, JSR, JNZ:
    result.kind = nkJump
    if i.extra.len >= 4: result.intVal = unpackExtra[int32](i)
  of STORE_STATE:
    result.kind = nkStoreState
    if i.extra.len >= 8:
      result.intVal = unpackExtra[int32](i, 0)
      result.intVal2 = unpackExtra[int32](i, 4)
  of MODIFY_STACK_POINTER:
    result.kind = nkModifySp
    if i.extra.len >= 4: result.intVal = unpackExtra[int32](i)
  of EXECUTE_COMMAND:
    result.kind = nkExecuteCommand
    if i.extra.len >= 3:
      result.command = unpackExtra[uint16](i)
      result.commandParam = unpackExtra[uint8](i, 2)
  of RUNSTACK_COPY, RUNSTACK_COPY_BASE:
    result.kind = nkStackCopy
    if i.extra.len >= 6:
      result.intVal = unpackExtra[int32](i, 0)
      result.shortVal = unpackExtra[int16](i, 4)
  of ASSIGNMENT, ASSIGNMENT_BASE:
    result.kind = nkStackAssign
    if i.extra.len >= 6:
      result.intVal = unpackExtra[int32](i, 0)
      result.wordVal = unpackExtra[uint16](i, 4)
  of INCREMENT, DECREMENT, INCREMENT_BASE, DECREMENT_BASE:
    result.kind = nkIncDec
    if i.extra.len >= 4: result.intVal = unpackExtra[int32](i)
  of DE_STRUCT:
    result.kind = nkDestruct
    if i.extra.len >= 6:
      result.s1 = unpackExtra[uint16](i, 0)
      result.s2 = unpackExtra[uint16](i, 2)
      result.s3 = unpackExtra[uint16](i, 4)
  of EQUAL, NOT_EQUAL:
    if i.aux == TYPETYPE_STRUCT_STRUCT:
      result.kind = nkStructCompare
      if i.extra.len >= 2: result.wordVal = unpackExtra[uint16](i)
    else:
      result.kind = nkSimple
  else:
    result.kind = nkSimple

proc loadNcs*(data: string): NcsProgram =
  ## Load an NCS bytecode image (with optional "NCS V1.0" header) into
  ## framed instructions and typed ops. Raises ValueError on truncation.
  result.hasHeader = data.len >= 8 and data[0 ..< 8] == NcsMagic
  result.bodyOffset = if result.hasHeader: NcsHeaderSize else: 0
  if data.len < result.bodyOffset:
    raise newException(ValueError, "truncated NCS header")
  if data.len == result.bodyOffset:
    return

  var io = newStringStream(data)
  io.setPosition(result.bodyOffset)
  var offset = 0
  while io.getPosition < data.len:
    let pos = io.getPosition
    var ins: Instr
    try:
      ins = readInstr(io)
    except CatchableError as e:
      raise newException(ValueError,
        "NCS decode failed at body offset " & $(pos - result.bodyOffset) &
        ": " & e.msg)
    if io.getPosition <= pos:
      raise newException(ValueError, "NCS decoder made no progress at " &
        $(pos - result.bodyOffset))
    result.instructions.add ins
    result.ops.add decodeInstr(ins, offset)
    offset += ins.len

proc loadNcsFile*(path: string): NcsProgram =
  loadNcs(readFile(path))

proc summary*(o: NcsOp): string =
  result = $o.op & "." & $o.aux
  case o.kind
  of nkSimple: discard
  of nkConstInt, nkConstFloat, nkConstString, nkConstObject,
     nkConstLoc, nkConstJson: result.add " " & $o.byteLen & "B"
  of nkJump: result.add " " & $o.intVal
  of nkStoreState: result.add " " & $o.intVal & "," & $o.intVal2
  of nkModifySp: result.add " " & $o.intVal
  of nkExecuteCommand: result.add " " & $o.command & "," & $o.commandParam
  of nkStackCopy: result.add " " & $o.intVal & "," & $o.shortVal
  of nkStackAssign: result.add " " & $o.intVal & "," & $o.wordVal
  of nkIncDec: result.add " " & $o.intVal
  of nkDestruct: result.add " " & $o.s1 & "," & $o.s2 & "," & $o.s3
  of nkStructCompare: result.add " " & $o.wordVal
