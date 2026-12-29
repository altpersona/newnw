import std/[unittest, os, options, streams, tables]

import neverwinter/nwscript/nwasm
import neverwinter/gff
import newnw/[ncs, nwvm, natives, world, fixture]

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

proc ret(a: var Asm) = discard a.emit(RET)

proc site(a: var Asm, body: string, frameBytes: int32 = 0) =
  ## Emits an action site the way the official compiler does (checked
  ## against its output 2026-12-28): STORE_STATE with aux 0x10, then a JMP
  ## over the inline body; the body starts at STORE_STATE offset + 0x10.
  ## `frameBytes` is the compiler's count of the capturing frame's locals.
  let jmpAt = a.emit(STORE_STATE, TYPE_ENGST0, i32be(0) & i32be(frameBytes)) + 10
  discard a.emit(JMP, Auxcode.NONE, i32be(0))
  a.bytes.add body
  let delta = i32be(int32(a.bytes.len - jmpAt))
  for k in 0 ..< 4: a.bytes[jmpAt + 2 + k] = delta[k]

proc printBody(s: string): string =
  var b: Asm
  discard b.cS(s); discard b.act(1, 1)   # PrintString
  b.ret
  b.bytes

proc selfBody(): string =
  var b: Asm
  # Natives pop their first declared parameter from the top of the stack.
  discard b.cI(0); discard b.cO(ObjSelfRaw)                     # GetName(self, 0)
  discard b.act(253, 2); discard b.act(1, 1)
  b.ret
  b.bytes

type Scripts = ref object
  code: Table[string, string]

proc newScripts(): Scripts =
  new(result)
  result.code = initTable[string, string]()

proc scriptWorld(s: Scripts): World =
  newWorld(proc (name: string): Option[string] =
             if s.code.hasKey(name): some(s.code[name]) else: none(string))

proc runAsm(w: World, selfId: uint32, a: Asm) =
  ## Runs assembled bytecode as a module-load event on `selfId`.
  let prog = loadNcs(a.bytes)
  w.dispatch(EventArgs(kind: evModuleLoad, selfId: selfId),
             proc () = discard execute(w.host.vm, newScript(w.host.vm, prog),
                                       ScriptState()))

proc logs(w: World): seq[string] = w.host.ctx.logs

proc gffBytes(root: GffRoot): string =
  let io = newStringStream("")
  write(io, root)
  io.data

proc resolverWith(files: Table[string, string]): ResourceResolver =
  proc get(resref, ext: string): Option[string] =
    if files.hasKey(resref & "." & ext): some(files[resref & "." & ext])
    else: none(string)
  get

proc scriptResolverWith(files: Table[string, string]):
    proc (name: string): Option[string] =
  proc get(name: string): Option[string] =
    if files.hasKey(name & ".ncs"): some(files[name & ".ncs"])
    else: none(string)
  get

suite "game clock":
  test "start time, default rate (2 real minutes per game hour), day rollover":
    let c = newGameClock(startYear = 1370, startMonth = 6, startDay = 10,
                         startHour = 13)
    check $c.parts == "1370/6/10 13:00:00.000"
    c.tick(60_000)                       # tick takes absolute sim time
    check $c.parts == "1370/6/10 13:30:00.000"
    c.tick(60_001)
    check c.parts.millisecond == 30      # 1 real ms = 30 game ms
    c.tick(3_660_000)                    # 61 real minutes = 30.5 game hours
    check $c.parts == "1370/6/11 19:30:00.000"

  test "real time when minPerHour is 0; month/year rollover at day 28":
    let rt = newGameClock(minPerHour = 0)
    rt.tick(1_001)
    check rt.parts.second == 1 and rt.parts.millisecond == 1
    let c = newGameClock(startYear = 1, startMonth = 12, startDay = 28,
                         startHour = 23)
    c.tick(120_000)
    check $c.parts == "2/1/1 0:00:00.000"

  test "setCalendar wraps overflow and only moves forward (engine doc example)":
    let c = newGameClock(startYear = 1350, startHour = 10)
    c.setCalendar(1350, 33, 10)
    check $c.parts == "1352/9/10 10:00:00.000"
    c.setCalendar(1350, 1, 1)
    check $c.parts == "1352/9/10 10:00:00.000"
    c.tick(60_000)                       # rate continues from the new anchor
    check $c.parts == "1352/9/10 10:30:00.000"

  test "setTime: earlier time lands next day; overflow spills (engine doc example)":
    let c = newGameClock(startDay = 3, startHour = 15)
    c.setTime(3, 0, 0, 0)
    check $c.parts == "0/1/4 3:00:00.000"
    let d = newGameClock(startDay = 3, startHour = 15)
    d.setTime(62, 250, 10, 10)
    check $d.parts == "0/1/5 18:10:10.010"

  test "day/night/dawn/dusk follow the module's dawn and dusk hours":
    for (h, day, dawn, dusk) in [(4'i32, false, false, false),
                                 (5'i32, true, true, false),
                                 (12'i32, true, false, false),
                                 (17'i32, true, false, false),
                                 (18'i32, false, false, true),
                                 (23'i32, false, false, false)]:
      let t = newGameClock(startHour = h, dawnHour = 5, duskHour = 18)
      check t.isDay == day
      check t.isNight == not day
      check t.isDawn == dawn
      check t.isDusk == dusk

suite "actions and the event loop":
  test "STORE_STATE captures an action frame that runs on its snapshot":
    let w = scriptWorld(newScripts())
    let modId = w.host.ctx.moduleId
    var b: Asm
    discard b.emit(RUNSTACK_COPY, Auxcode.NONE, i32be(-4) & u16be(4))  # push n
    discard b.act(4, 1)                          # PrintInteger
    b.ret
    var a: Asm
    discard a.cI(1)                              # n = 1 (slot 0)
    a.site(b.bytes)                              # DelayCommand(1.0, PrintInteger(n))
    discard a.cF(1.0); discard a.act(7, 2)
    discard a.emit(MODIFY_STACK_POINTER, Auxcode.NONE, i32be(-4))      # pop n
    discard a.cI(2)                              # the caller's stack moves on
    a.ret
    w.runAsm(modId, a)
    check w.host.errors.len == 0
    check w.delayed.len == 1
    check w.delayed[0].dueMs == 1000
    check w.logs.len == 0
    w.advance(999)
    check w.logs.len == 0
    w.advance(1)
    check w.logs == @["1"]
    check w.round == 0

  test "delayed commands fire in due order; assigned actions run on their subject":
    let w = scriptWorld(newScripts())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let a = ctx.addObject(okCreature, "bob", "Bob", "bob", area)
    let b = ctx.addObject(okCreature, "ann", "Ann", "ann", area)
    var s: Asm
    s.site(printBody("A3")); discard s.cF(3.0); discard s.act(7, 2)
    s.site(printBody("A1")); discard s.cF(1.0); discard s.act(7, 2)
    s.site(printBody("B")); discard s.cO(b); discard s.act(6, 2)   # AssignCommand
    s.ret
    w.runAsm(a, s)
    check w.host.errors.len == 0
    check w.logs.len == 0                      # nothing runs inline
    check ctx.objects[b].queue.len == 1
    w.advance(5000)
    check w.logs == @["A1", "B", "A3"]
    check w.delayed.len == 0

  test "DelayCommand(0.0) runs in the next pass, not inline":
    let w = scriptWorld(newScripts())
    var s: Asm
    s.site(printBody("late")); discard s.cF(0.0); discard s.act(7, 2)
    discard s.cS("now"); discard s.act(1, 1)
    s.ret
    w.runAsm(w.host.ctx.moduleId, s)
    check w.host.errors.len == 0
    check w.logs == @["now"]
    w.advance(0)
    check w.logs == @["now", "late"]

  test "OBJECT_SELF is the delaying object, or the assigned subject":
    let w = scriptWorld(newScripts())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let a = ctx.addObject(okCreature, "bob", "Bob", "bob", area)
    let b = ctx.addObject(okCreature, "ann", "Ann", "ann", area)
    var s: Asm
    s.site(selfBody()); discard s.cF(1.0); discard s.act(7, 2)
    s.site(selfBody()); discard s.cO(b); discard s.act(6, 2)
    s.ret
    w.runAsm(a, s)
    w.advance(5000)
    check w.logs == @["Bob", "Ann"]

  test "AssignCommand needs an action stack and a commandable subject":
    let w = scriptWorld(newScripts())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let b = ctx.addObject(okCreature, "ann", "Ann", "ann", area)
    var s: Asm
    discard s.cO(b); discard s.cI(0); discard s.act(162, 2)     # not commandable
    s.site(printBody("x")); discard s.cO(b); discard s.act(6, 2)
    s.site(printBody("m")); discard s.act(242, 0); discard s.act(6, 2)  # module
    s.site(printBody("a")); discard s.cO(area); discard s.act(6, 2)     # area
    discard s.cO(b); discard s.act(163, 1); discard s.act(4, 1)         # 0
    s.ret
    w.runAsm(w.host.ctx.moduleId, s)
    check w.host.errors.len == 0
    w.advance(10)
    check w.logs == @["0"]
    ctx.objects[b].commandable = true       # dropped actions stay dropped
    w.advance(10)
    check w.logs == @["0"]

  test "ActionDoCommand queues on OBJECT_SELF's front":
    let w = scriptWorld(newScripts())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let a = ctx.addObject(okCreature, "bob", "Bob", "bob", area)
    let b = ctx.addObject(okCreature, "ann", "Ann", "ann", area)
    var inner: Asm
    inner.site(printBody("inner")); discard inner.act(294, 1)
    inner.ret
    var s: Asm
    s.site(printBody("q1")); discard s.cO(a); discard s.act(6, 2)
    s.site(printBody("do")); discard s.act(294, 1)
    s.site(inner.bytes); discard s.cO(b); discard s.act(6, 2)
    s.ret
    w.runAsm(a, s)
    check w.host.errors.len == 0
    w.advance(10)
    check w.logs == @["do", "q1"]
    w.advance(0)                            # queued by an action: next pass
    check w.logs == @["do", "q1", "inner"]

  test "heartbeats fire every round, id order, after same-time delayed work":
    let scripts = newScripts()
    scripts.code["m_hb"] = printBody("m")
    scripts.code["a_hb"] = printBody("a")
    let w = scriptWorld(scripts)
    let ctx = w.host.ctx
    let modId = ctx.moduleId
    let area = ctx.addObject(okArea, "a1", "Area", "a1")
    let a = ctx.addObject(okCreature, "bob", "Bob", "bob", area)
    w.setHeartbeat(modId, "m_hb")
    w.setHeartbeat(a, "a_hb")
    check w.hbIds == @[modId, a]
    check w.nextHbMs == RoundMs
    check w.round == 0
    w.advance(5_999)
    check w.logs.len == 0
    w.advance(1)
    check w.logs == @["m", "a"]
    check w.round == 1
    var s: Asm                      # 6 s delay landing on the next boundary
    s.site(printBody("d")); discard s.cF(6.0); discard s.act(7, 2)
    s.ret
    w.runAsm(modId, s)
    w.advance(5_999)
    check w.logs == @["m", "a"]
    w.advance(1)
    check w.logs == @["m", "a", "d", "m", "a"]
    w.setHeartbeat(a, "")           # unregistered: only the module beats
    w.advance(RoundMs)
    check w.logs[^1] == "m" and w.logs.len == 6

  test "heartbeat scripts can chain through DelayCommand":
    let scripts = newScripts()
    var h: Asm
    discard h.cS("h"); discard h.act(1, 1)
    h.site(printBody("d")); discard h.cF(1.0); discard h.act(7, 2)
    h.ret
    scripts.code["hb"] = h.bytes
    let w = scriptWorld(scripts)
    w.setHeartbeat(w.host.ctx.moduleId, "hb")
    w.advance(13_000)
    check w.logs == @["h", "d", "h", "d"]
    check w.simMs == 13_000 and w.round == 2

  test "a runaway zero-delay chain is halted by the burst guard":
    var call: Asm
    discard call.cO(ObjSelfRaw); discard call.cS("loop"); discard call.act(8, 2)
    call.ret
    var h: Asm
    h.site(call.bytes); discard h.cF(0.0); discard h.act(7, 2)
    h.ret
    let scripts = newScripts()
    scripts.code["loop"] = h.bytes
    let w = scriptWorld(scripts)
    w.maxBurst = 50
    let modId = w.host.ctx.moduleId
    w.runHook(modId, "loop", evModuleLoad)
    check w.host.errors.len == 0
    w.advance(0)
    check w.host.errors == @["event burst limit exceeded at sim ms 0"]
    check w.haltedAt == 0 and w.delayed.len == 0
    w.advance(10)
    check w.simMs == 10 and w.haltedAt == -1
    check w.host.errors.len == 1

  test "official compiler output: action sites, nested ActionDoCommand, local snapshots":
    let scripts = newScripts()
    scripts.code["compiler_actions"] =
      readFile("tests/fixtures/compiler_actions.ncs")
    let w = scriptWorld(scripts)
    let ctx = w.host.ctx
    discard ctx.addObject(okCreature, "hero", "Hero", "hero", 0, true)
    w.runHook(ctx.moduleId, "compiler_actions", evModuleLoad)
    check w.host.errors.len == 0
    check w.logs.len == 0
    check w.delayed.len == 4
    w.advance(1_250)
    check w.logs == @["5", "stuff:Hero", "assigned"]
    w.advance(250)
    check w.logs[^1] == "chained"
    w.advance(500)
    check w.logs[^1] == "stuff:Hero"
    w.advance(1_000)
    check w.host.errors.len == 0
    check w.logs == @["5", "stuff:Hero", "assigned", "chained", "stuff:Hero",
                      "stuff:Hero", "9"]   # n and k are capture-time values
    check w.delayed.len == 0

suite "clock natives":
  test "time natives read the sim-driven calendar; SetTime/SetCalendar move it":
    let w = scriptWorld(newScripts())
    let modId = w.host.ctx.moduleId
    w.clock = newGameClock(startYear = 1370, startMonth = 6, startDay = 1,
                           startHour = 13)
    var a: Asm
    for cmd in [16'u16, 15, 13, 14, 17, 18, 19, 405, 406, 407, 408]:
      discard a.act(cmd, 0); discard a.act(4, 1)
    a.ret
    w.runAsm(modId, a)
    check w.host.errors.len == 0
    check w.logs == @["13", "1", "1370", "6", "0", "0", "0", "1", "0", "0", "0"]
    check w.host.vm.clock() == 0
    w.advance(120_000)               # one game hour at the default rate
    check w.host.vm.clock() == 120_000
    check w.clock.parts.hour == 14
    var s: Asm
    discard s.cI(0); discard s.cI(0); discard s.cI(0); discard s.cI(3)
    discard s.act(12, 4)             # SetTime(3,0,0,0): next day 03:00
    discard s.act(16, 0); discard s.act(4, 1)
    discard s.act(15, 0); discard s.act(4, 1)
    discard s.cI(10); discard s.cI(33); discard s.cI(1372); discard s.act(11, 3)
    discard s.act(13, 0); discard s.act(4, 1)
    discard s.act(14, 0); discard s.act(4, 1)
    discard s.cI(0); discard s.cI(0); discard s.cI(0); discard s.cI(5)
    discard s.act(12, 4)             # SetTime(5,0,0,0): same day 05:00
    discard s.act(407, 0); discard s.act(4, 1)
    discard s.act(405, 0); discard s.act(4, 1)
    s.ret
    w.runAsm(modId, s)
    check w.host.errors.len == 0
    check w.logs[11 .. ^1] == @["3", "2", "1374", "9", "1", "1"]

suite "area residency":
  test "residency and tag indexes follow moves and destruction":
    let ctx = newEngineCtx()
    let a1 = ctx.addObject(okArea, "area1", "Area One", "area01")
    let a2 = ctx.addObject(okArea, "area2", "Area Two", "area02")
    let c1 = ctx.addObject(okCreature, "orc", "C1", "c1", a1)
    let c2 = ctx.addObject(okCreature, "orc", "C2", "c2", a1)
    let w1 = ctx.addObject(okWaypoint, "wp", "W1", "", a1)
    let c3 = ctx.addObject(okCreature, "orc", "C3", "c3", a2)
    check ctx.areas == @[a1, a2]
    check ctx.residents[a1] == @[c1, c2, w1]
    check ctx.residents[a2] == @[c3]
    check ctx.tags["orc"] == @[c1, c2, c3]
    check ctx.objects[c1].nextHeartbeatMs == RoundMs
    check ctx.objects[c1].commandable

    check ctx.moveToArea(c2, a2)
    check ctx.residents[a1] == @[c1, w1]
    check ctx.residents[a2] == @[c3, c2]
    check ctx.getObj(c2).areaId == a2
    check not ctx.moveToArea(a1, a2)             # areas have no area
    check not ctx.moveToArea(c2, c3)             # target is not an area
    check not ctx.moveToArea(ObjInvalidRaw, a1)
    check not ctx.moveToArea(c2, ObjInvalidRaw)
    check ctx.moveToArea(c2, a2)                 # same area is a no-op

    check ctx.destroyObject(c1)
    check not ctx.destroyObject(c1)
    check ctx.residents[a1] == @[w1]
    check ctx.tags["orc"] == @[c2, c3]
    check ctx.getObj(c1).kind == okInvalid

  test "GetFirst/NextObjectInArea and GetObjectByTag natives":
    let w = scriptWorld(newScripts())
    let ctx = w.host.ctx
    let a1 = ctx.addObject(okArea, "area1", "Area One", "area01")
    let a2 = ctx.addObject(okArea, "area2", "Area Two", "area02")
    let c1 = ctx.addObject(okCreature, "orc", "C1", "c1", a1)
    let c2 = ctx.addObject(okCreature, "orc", "C2", "c2", a1)
    discard ctx.addObject(okWaypoint, "wp", "W1", "", a1)
    discard ctx.addObject(okCreature, "orc", "C3", "c3", a2)
    discard ctx.moveToArea(c2, a2)
    discard ctx.destroyObject(c1)
    var s: Asm
    discard s.cI(1); discard s.cO(ObjInvalidRaw); discard s.act(93, 2)
    discard s.act(5, 1)                           # self's area: C3
    discard s.cI(1); discard s.cO(ObjInvalidRaw); discard s.act(94, 2)
    discard s.act(5, 1)                           # C2
    discard s.cI(1); discard s.cO(ObjInvalidRaw); discard s.act(94, 2)
    discard s.act(5, 1)                           # end
    discard s.cI(32767); discard s.cO(a1); discard s.act(93, 2)
    discard s.act(5, 1)                           # W1
    discard s.cI(32767); discard s.cO(a1); discard s.act(94, 2)
    discard s.act(5, 1)                           # end
    discard s.cI(32); discard s.cO(a2); discard s.act(93, 2)
    discard s.act(5, 1)                           # no waypoint in area2
    discard s.cI(0); discard s.cS("orc"); discard s.act(200, 2)
    discard s.act(5, 1)                           # first orc: C2
    discard s.cI(1); discard s.cS("orc"); discard s.act(200, 2)
    discard s.act(5, 1)                           # C3
    discard s.cI(5); discard s.cS("orc"); discard s.act(200, 2)
    discard s.act(5, 1)                           # no fifth orc
    discard s.cI(0); discard s.cS("module"); discard s.act(200, 2)
    discard s.act(5, 1)                           # module is never returned
    discard s.act(548, 0); discard s.act(5, 1)    # no PC: not OBJECT_SELF
    s.ret
    w.runAsm(c2, s)
    check w.host.errors.len == 0
    check w.logs == @["C3", "C2", "OBJECT_INVALID", "W1", "OBJECT_INVALID",
                      "OBJECT_INVALID", "C2", "C3", "OBJECT_INVALID",
                      "OBJECT_INVALID", "OBJECT_INVALID"]

proc moduleIfo(name: string, withName: bool): GffRoot =
  result = newGffRoot("IFO ")
  if withName:
    let title = newCExoLocString()
    title.entries[0] = name
    result.putValue("Mod_Name", GffCExoLocString, title)
  result.putValue("Mod_Tag", GffCExoString, "MODULE")
  result.putValue("Mod_OnHeartbeat", GffResRef, GffResRef("m_hb"))
  result.putValue("Mod_StartYear", GffDword, GffDword(1370))
  result.putValue("Mod_StartMonth", GffByte, GffByte(6))
  result.putValue("Mod_StartDay", GffByte, GffByte(10))
  result.putValue("Mod_StartHour", GffByte, GffByte(13))
  result.putValue("Mod_DawnHour", GffByte, GffByte(3))
  result.putValue("Mod_DuskHour", GffByte, GffByte(18))
  result.putValue("Mod_MinPerHour", GffByte, GffByte(1))
  var areas = newGffList()
  for r in ["area01", "bare01"]:
    let s = newGffStruct()
    s.putValue("Area_Name", GffResRef, GffResRef(r))
    areas.add s
  result.putValue("Mod_Area_list", GffList, areas)
  var vars = newGffList()
  let v1 = newGffStruct()
  v1.putValue("Name", GffCExoString, "N")
  v1.putValue("Type", GffDword, GffDword(1))
  v1.putValue("Value", GffInt, GffInt(7))
  let v2 = newGffStruct()
  v2.putValue("Name", GffCExoString, "S")
  v2.putValue("Type", GffDword, GffDword(3))
  v2.putValue("Value", GffCExoString, "str")
  let v3 = newGffStruct()
  v3.putValue("Name", GffCExoString, "OBJ")
  v3.putValue("Type", GffDword, GffDword(4))
  vars.add v1
  vars.add v2
  vars.add v3
  result.putValue("VarTable", GffList, vars)

suite "module load":
  test "module.ifo drives the module object, clock, heartbeat, areas and locals":
    let are = newGffRoot("ARE ")
    are.putValue("Tag", GffCExoString, "Area Tag")
    let areName = newCExoLocString()
    areName.entries[0] = "Area One"
    are.putValue("Name", GffCExoLocString, areName)
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo("Synthetic Mod", true))
    files["area01.are"] = gffBytes(are)
    files["m_hb.ncs"] = printBody("hb")
    let w = newWorld(scriptResolverWith(files), moduleName = "Fallback")
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    let modId = ctx.moduleId
    check ctx.getObj(modId).name == "Synthetic Mod"
    check ctx.getObj(modId).tag == "MODULE"
    check ctx.getObj(modId).onHeartbeat == "m_hb"
    check w.hbIds == @[modId] and w.nextHbMs == RoundMs
    check $w.clock.parts == "1370/6/10 13:00:00.000"
    check w.clock.dawnHour == 3 and w.clock.duskHour == 18
    check w.clock.minPerHour == 1
    check ctx.areas.len == 2
    check ctx.getObj(ctx.areas[0]).kind == okArea
    check ctx.getObj(ctx.areas[0]).tag == "Area Tag"
    check ctx.getObj(ctx.areas[0]).name == "Area One"
    check ctx.getObj(ctx.areas[0]).resref == "area01"
    check ctx.getObj(ctx.areas[1]).tag == "bare01"    # ARE missing: resref
    check ctx.getObj(ctx.areas[1]).name == "bare01"
    var s: Asm                              # PrintInteger(GetLocalInt(module, "N"))
    discard s.cS("N"); discard s.act(242, 0); discard s.act(51, 2); discard s.act(4, 1)
    discard s.cS("S"); discard s.act(242, 0); discard s.act(53, 2); discard s.act(1, 1)
    discard s.cS("OBJ"); discard s.act(242, 0); discard s.act(51, 2); discard s.act(4, 1)
    s.ret
    w.runAsm(modId, s)
    check w.host.errors.len == 0
    check w.logs == @["7", "str", "0"]      # object variables are not loaded yet
    w.advance(RoundMs)
    check w.logs == @["7", "str", "0", "hb"]
    check w.clock.parts.minute == 6         # 6 s at 1 min/hour = 6 game minutes

  test "missing pieces: no module.ifo, no name entry, no areas":
    var empty = initTable[string, string]()
    let w1 = newWorld(scriptResolverWith(empty))
    check not loadModule(w1, resolverWith(empty))
    check w1.clock.minPerHour == 2 and w1.clock.dawnHour == 5   # defaults stay
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo("ignored", false))
    let w2 = newWorld(scriptResolverWith(files), moduleName = "Fallback")
    check loadModule(w2, resolverWith(files))
    check w2.host.ctx.getObj(w2.host.ctx.moduleId).name == "Fallback"

  test "PRC8_Tester module loads its 21 areas and ticks two rounds (local assets)":
    const assertionsPath = "tests/corpus/PRC8_Tester/assertions.json"
    if not fileExists(assertionsPath) or not dirExists("data/base"):
      skip()
    else:
      let assertions = loadAssertions(assertionsPath)
      if not fileExists(assertions.moduleFile):
        skip()
      else:
        let haks = prc8HakPaths()
        var missing = false
        for h in haks:
          if not fileExists(h): missing = true
        if missing:
          skip()
        else:
          let twoDb = if fileExists("data/db/prc8.sqlite"): "data/db/prc8.sqlite"
                      else: ""
          let run = runModuleFixture("data/base", haks, assertions.moduleFile,
            assertions.entryScript, "PRC8 Tester", twoDb, rounds = 2)
          let ctx = run.world.host.ctx
          check ctx.areas.len == 21           # Mod_Area_list entries (fixture-check.md)
          check ctx.getObj(ctx.moduleId).name.len > 0
          check run.world.simMs == 2 * RoundMs and run.world.round == 2
          check run.world.haltedAt == -1
          check run.errors.len == 0
          check run.stoppedAt.len == 0
          for ev in assertions.coveredEvents:
            check ev in run.events
