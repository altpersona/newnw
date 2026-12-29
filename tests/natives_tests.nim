import std/unittest

import neverwinter/nwscript/nwasm
import newnw/[ncs, nwvm, natives]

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

proc cO(a: var Asm, id: uint32): int =
  a.emit(CONSTANT, TYPE_OBJECT, i32be(cast[int32](id)))

proc act(a: var Asm, cmd: uint16, argc: uint8): int =
  a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc run(ctx: EngineCtx, vm: Vm, a: Asm): VmValue =
  let prog = loadNcs(a.bytes)
  let s = newScript(vm, prog)
  execute(vm, s, ScriptState())

type World = tuple[ctx: EngineCtx, vm: Vm, moduleId, areaId, npcId, pcId: uint32]

proc newWorld(): World =
  let ctx = newEngineCtx()
  let moduleId = ctx.addObject(okModule, "mod", "Test Module", "testmod")
  let areaId = ctx.addObject(okArea, "area01", "Test Area", "area01")
  let npcId = ctx.addObject(okCreature, "gob", "Goblin", "goblin01", areaId)
  let pcId = ctx.addObject(okCreature, "hero", "Hero", "hero_res", areaId, true)
  let vm = newVm()
  installV1Natives(vm, ctx)
  (ctx, vm, moduleId, areaId, npcId, pcId)

suite "native surface v1":
  test "logging natives PrintInteger/PrintString/PrintFloat/PrintObject":
    let w = newWorld()
    var a: Asm
    discard a.cI(42); discard a.act(4, 1)
    discard a.cS("hello"); discard a.act(1, 1)
    discard a.cI(2); discard a.cI(6); discard a.cF(1.5'f32); discard a.act(2, 3)
    discard a.cO(w.pcId); discard a.act(5, 1)
    discard run(w.ctx, w.vm, a)
    check w.ctx.logs == @["42", "hello", "  1.50", "Hero"]

  test "object queries: area/tag/resref/name/isPC/valid/type/module":
    let w = newWorld()
    w.ctx.events.selfId = w.pcId
    var a: Asm
    discard a.cO(0); discard a.act(24, 1); discard a.act(5, 1)      # GetArea(self) -> PrintObject
    discard a.cO(w.pcId); discard a.act(168, 1); discard a.act(1, 1) # GetTag
    discard a.cO(w.pcId); discard a.act(582, 1); discard a.act(1, 1) # GetResRef
    discard a.cI(0); discard a.cO(w.pcId); discard a.act(253, 2); discard a.act(1, 1) # GetName
    discard a.cO(w.pcId); discard a.act(217, 1); discard a.act(4, 1) # GetIsPC
    discard a.cO(1); discard a.act(42, 1); discard a.act(4, 1)      # GetIsObjectValid(1) -> 0
    discard a.cO(w.pcId); discard a.act(106, 1); discard a.act(4, 1) # GetObjectType -> creature 1
    discard a.act(242, 0); discard a.act(5, 1)                      # GetModule -> PrintObject
    discard run(w.ctx, w.vm, a)
    check w.ctx.logs == @["Test Area", "hero", "hero_res", "Hero", "1",
                          "0", "1", "Test Module"]

  test "object local variables int/string get/set and defaults":
    let w = newWorld()
    var a: Asm
    discard a.cI(7); discard a.cS("x"); discard a.cO(w.moduleId); discard a.act(55, 3)
    discard a.cS("x"); discard a.cO(w.moduleId); discard a.act(51, 2); discard a.act(4, 1)
    discard a.cS("abc"); discard a.cS("s"); discard a.cO(w.moduleId); discard a.act(57, 3)
    discard a.cS("s"); discard a.cO(w.moduleId); discard a.act(53, 2); discard a.act(1, 1)
    discard a.cS("missing"); discard a.cO(w.moduleId); discard a.act(51, 2); discard a.act(4, 1)
    discard run(w.ctx, w.vm, a)
    check w.ctx.logs == @["7", "abc", "0"]

  test "event dispatch and event argument natives":
    let w = newWorld()
    var a: Asm
    # PrintString(GetName(GetEnteringObject(), 0))
    discard a.cI(0); discard a.act(25, 0); discard a.act(253, 2); discard a.act(1, 1)
    # PrintString(GetName(GetSpellTargetObject(), 0))
    discard a.cI(0); discard a.act(47, 0); discard a.act(253, 2); discard a.act(1, 1)
    let prog = loadNcs(a.bytes)
    let ev = EventArgs(kind: evAreaEnter, selfId: w.areaId, otherId: w.pcId,
                       spellTargetId: w.npcId)
    discard runEvent(w.ctx, w.vm, prog, ev)
    check w.ctx.logs == @["Hero", "Goblin"]

  test "IntToString / StringToInt conversions":
    let w = newWorld()
    var a: Asm
    discard a.cI(123); discard a.act(92, 1); discard a.act(1, 1)     # "123"
    discard a.cS("45"); discard a.act(232, 1); discard a.act(4, 1)   # 45
    discard a.cS("abc"); discard a.act(232, 1); discard a.act(4, 1)  # 0
    discard run(w.ctx, w.vm, a)
    check w.ctx.logs == @["123", "45", "0"]

  test "GetGameDifficulty, NWNXGetIsAvailable and FeetToMeters":
    let w = newWorld()
    var a: Asm
    discard a.act(513, 0); discard a.act(4, 1)                       # 2 (Normal)
    discard a.act(1151, 0); discard a.act(4, 1)                      # 0 (no NWNX)
    discard a.cI(4); discard a.cI(0); discard a.cF(10.0'f32)
    discard a.act(218, 1); discard a.act(2, 3)  # PrintFloat(FeetToMeters(10), 0, 4)
    discard run(w.ctx, w.vm, a)
    check w.ctx.logs == @["2", "0", "3.0480"]
    w.ctx.gameDifficulty = 4
    var b: Asm
    discard b.act(513, 0); discard b.act(4, 1)
    discard run(w.ctx, w.vm, b)
    check w.ctx.logs[^1] == "4"
