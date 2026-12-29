import std/[options, os, tables, unittest]

import neverwinter/nwscript/nwasm
import newnw/[nwvm, natives, world, campaign, ncs]

proc u16be(v: uint16): string =
  result = newString(2)
  result[0] = char(v shr 8)
  result[1] = char(v and 0xff)

proc i32be(v: int32): string =
  let u = cast[uint32](v)
  u16be(uint16(u shr 16)) & u16be(uint16(u and 0xffff))

type Asm = object
  bytes: string

proc emit(a: var Asm, op: Opcode, aux: Auxcode = Auxcode.NONE,
          extra = ""): int =
  result = a.bytes.len
  a.bytes.add chr(ord(op)) & chr(ord(aux)) & extra

proc cI(a: var Asm, v: int32) =
  discard a.emit(CONSTANT, TYPE_INTEGER, i32be(v))

proc cO(a: var Asm, id: uint32) =
  discard a.emit(CONSTANT, TYPE_OBJECT, i32be(cast[int32](id)))

proc cS(a: var Asm, s: string) =
  discard a.emit(CONSTANT, TYPE_STRING,
                 u16be(uint16(s.len)) & s)

proc act(a: var Asm, cmd: uint16, argc: uint8) =
  discard a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc ret(a: var Asm) = discard a.emit(RET)

proc worldWith(scripts: Table[string, string] = initTable[string, string]()):
    World =
  newWorld(proc (name: string): Option[string] =
    if scripts.hasKey(name): some(scripts[name]) else: none(string))

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

proc areaFor(w: World): uint32 =
  let ctx = w.host.ctx
  for id in ctx.areas:
    if ctx.objects.hasKey(id): return id
  # module has no areas in a bare world; add one
  ctx.addObject(okArea, "area1", "Area One", "area1")

suite "local variable types":
  test "location values round-trip through locals":
    let w = worldWith()
    let area = w.areaFor()
    let ctx = w.host.ctx
    let obj = ctx.addObject(okCreature, "npc", "NPC", "npc", areaId = area)
    let v = call(w, 215, vmVector(10.0'f32, 20.0'f32, 3.0'f32),
                 vmObject(area), vmFloat(1.5'f32))
    check v.kind == vkLocation
    discard call(w, 152, vmObject(obj), vmString("start"), v)
    let got = call(w, 153, vmObject(obj), vmString("start"))
    check got.kind == vkLocation
    check call(w, 224, got).objVal == area
    let pos = call(w, 223, got)
    check pos.kind == vkVector
    check pos.vecVal[0] == 10.0'f32
    check pos.vecVal[1] == 20.0'f32
    check pos.vecVal[2] == 3.0'f32
    check call(w, 225, got).floatVal == 1.5'f32
    # Distance between locations and objects.
    let v2 = call(w, 215, vmVector(13.0'f32, 24.0'f32, 3.0'f32),
                  vmObject(area), vmFloat(0.0'f32))
    check call(w, 298, v, v2).floatVal == 5.0'f32
    discard call(w, 269, vmObject(obj), vmString("start"))
    check call(w, 153, vmObject(obj), vmString("start")).locVal == 0'u32

  test "deleting locals of every type and string/JSON defaults":
    let w = worldWith()
    let ctx = w.host.ctx
    let obj = ctx.addObject(okCreature, "npc2", "NPC2", "npc2")
    discard call(w, 55, vmObject(obj), vmString("i"), vmInt(7))
    discard call(w, 56, vmObject(obj), vmString("f"), vmFloat(2.5'f32))
    discard call(w, 57, vmObject(obj), vmString("s"), vmString("hi"))
    discard call(w, 58, vmObject(obj), vmString("o"), vmObject(obj))
    discard call(w, 998, vmObject(obj), vmString("j"), vmString("{\"a\":1}"))
    check call(w, 51, vmObject(obj), vmString("i")).intVal == 7
    check call(w, 52, vmObject(obj), vmString("f")).floatVal == 2.5'f32
    check call(w, 53, vmObject(obj), vmString("s")).strVal == "hi"
    check call(w, 54, vmObject(obj), vmString("o")).objVal == obj
    check call(w, 997, vmObject(obj), vmString("j")).strVal == "{\"a\":1}"
    check call(w, 997, vmObject(obj), vmString("missing")).strVal == "null"
    discard call(w, 265, vmObject(obj), vmString("i"))
    discard call(w, 266, vmObject(obj), vmString("f"))
    discard call(w, 267, vmObject(obj), vmString("s"))
    discard call(w, 268, vmObject(obj), vmString("o"))
    discard call(w, 999, vmObject(obj), vmString("j"))
    check call(w, 51, vmObject(obj), vmString("i")).intVal == 0
    check call(w, 52, vmObject(obj), vmString("f")).floatVal == 0.0'f32
    check call(w, 53, vmObject(obj), vmString("s")).strVal == ""
    check call(w, 54, vmObject(obj), vmString("o")).objVal == ObjInvalidRaw2
    check call(w, 997, vmObject(obj), vmString("j")).strVal == "null"

  test "object position and distance natives":
    let w = worldWith()
    let ctx = w.host.ctx
    let area = w.areaFor()
    let a = ctx.addObject(okCreature, "a", "A", "a", areaId = area)
    let b = ctx.addObject(okCreature, "b", "B", "b", areaId = area)
    ctx.objects[a].posX = 0
    ctx.objects[a].posY = 0
    ctx.objects[a].posZ = 0
    ctx.objects[b].posX = 3
    ctx.objects[b].posY = 4
    ctx.objects[b].posZ = 0
    check call(w, 41, vmObject(a), vmObject(b)).floatVal == 5.0'f32
    check call(w, 151, vmObject(a), vmObject(b)).floatVal == 5.0'f32
    let p = call(w, 27, vmObject(b))
    check p.vecVal[0] == 3.0'f32
    check p.vecVal[1] == 4.0'f32

suite "user-defined events and event controls":
  test "EventUserDefined is an opaque cookie; GetUserDefinedEventNumber defaults to 0":
    let w = worldWith()
    check call(w, 132, vmInt(42)).intVal == 42
    check call(w, 247).intVal == 0

  test "SignalEvent runs the target's OnUserDefined script with the number":
    var b: Asm
    b.act(247, 0)                 # GetUserDefinedEventNumber() -> stack
    b.cS("ev")
    b.cO(ObjSelfRaw)
    b.act(55, 3)                  # SetLocalInt(self, "ev", result)
    b.ret
    var scripts = initTable[string, string]()
    scripts["user_ev"] = b.bytes
    let w = worldWith(scripts)
    let ctx = w.host.ctx
    let hero = ctx.addObject(okCreature, "hero", "Hero", "hero", isPC = true)
    ctx.objects[hero].onUserDefined = "user_ev"
    discard call(w, 131, vmObject(hero), call(w, 132, vmInt(77)))
    check call(w, 51, vmObject(hero), vmString("ev")).intVal == 77

  test "Get/SetEventScript slot table and module heartbeat mirror":
    let w = worldWith()
    let ctx = w.host.ctx
    let npc = ctx.addObject(okCreature, "npc3", "NPC3", "npc3")
    discard call(w, 886, vmObject(npc), vmInt(1001), vmString("OnUser"))
    check call(w, 885, vmObject(npc), vmInt(1001)).strVal == "onuser"
    discard call(w, 886, vmObject(npc), vmInt(1001), vmString(""))
    check call(w, 885, vmObject(npc), vmInt(1001)).strVal == ""
    discard call(w, 886, vmObject(ctx.moduleId), vmInt(0), vmString("mod_hb"))
    check ctx.objects[ctx.moduleId].onHeartbeat == "mod_hb"
    check call(w, 885, vmObject(ctx.moduleId), vmInt(0)).strVal == "mod_hb"

suite "campaign variables":
  test "int/float/string/location/JSON set, get, overwrite, delete":
    let s = openCampaignDb("")
    defer: closeCampaignDb(s)
    s.campaignSetInt("db1", "n", 12)
    s.campaignSetFloat("db1", "f", 3.5'f32)
    s.campaignSetString("db1", "s", "abc")
    s.campaignSetJson("db1", "j", "[1,2]")
    s.campaignSetLocation("db1", "l",
      Location(areaId: 7, x: 1.5'f32, y: -2.0'f32, z: 0.25'f32,
               facing: 3.0'f32))
    check s.campaignGetInt("db1", "n") == 12
    check s.campaignGetFloat("db1", "f") == 3.5'f32
    check s.campaignGetString("db1", "s") == "abc"
    check s.campaignGetJson("db1", "j") == "[1,2]"
    check s.campaignGetJson("db1", "missing") == "null"
    let l = s.campaignGetLocation("db1", "l")
    check l.areaId == 7'u32
    check l.x == 1.5'f32
    check l.y == -2.0'f32
    check l.facing == 3.0'f32
    # Overwriting changes type; wrong-type gets return the neutral default.
    s.campaignSetInt("db1", "s", 9)
    check s.campaignGetString("db1", "s") == ""
    check s.campaignGetInt("db1", "s") == 9
    s.campaignDelete("db1", "n")
    check s.campaignGetInt("db1", "n") == 0
    s.campaignSetInt("db2", "x", 1)
    s.campaignDestroyDb("db1")
    check s.campaignGetInt("db1", "s") == 0
    check s.campaignGetInt("db2", "x") == 1
    check s.campaignDatabases == @["db2"]

  test "SQLite file-backed campaign DB persists across reopen":
    let path = getTempDir() / ("newnw_campaign_test_" &
      $getCurrentProcessId() & ".sqlite")
    for suffix in ["", "-wal", "-shm"]:
      if fileExists(path & suffix): removeFile(path & suffix)
    block:
      let s = openCampaignDb(path)
      s.campaignSetInt("world", "quest", 4)
      s.campaignSetString("world", "note", "saved")
      closeCampaignDb(s)
    block:
      let s = openCampaignDb(path)
      check s.campaignGetInt("world", "quest") == 4
      check s.campaignGetString("world", "note") == "saved"
      check not s.memory
      closeCampaignDb(s)
    for suffix in ["", "-wal", "-shm"]:
      if fileExists(path & suffix): removeFile(path & suffix)

  test "campaign natives through a World use its lazy in-memory store":
    let w = worldWith()
    let area = w.areaFor()
    let ctx = w.host.ctx
    let pc = ctx.addObject(okCreature, "pc", "PC", "pc", isPC = true)
    let loc = call(w, 215, vmVector(1.0'f32, 2.0'f32, 3.0'f32),
                   vmObject(area), vmFloat(0.5'f32))
    discard call(w, 590, vmString("mydb"), vmString("k"), vmInt(99), vmObject(pc))
    check call(w, 596, vmString("mydb"), vmString("k"), vmObject(pc)).intVal == 99
    discard call(w, 589, vmString("mydb"), vmString("f"), vmFloat(1.25'f32),
         vmObject(pc))
    check call(w, 595, vmString("mydb"), vmString("f"), vmObject(pc)).floatVal == 1.25'f32
    discard call(w, 593, vmString("mydb"), vmString("s"), vmString("v"),
         vmObject(pc))
    check call(w, 599, vmString("mydb"), vmString("s"), vmObject(pc)).strVal == "v"
    discard call(w, 592, vmString("mydb"), vmString("l"), loc, vmObject(pc))
    let gl = call(w, 598, vmString("mydb"), vmString("l"), vmObject(pc))
    check gl.kind == vkLocation
    check call(w, 224, gl).objVal == area
    check call(w, 225, gl).floatVal == 0.5'f32
    discard call(w, 1002, vmString("mydb"), vmString("j"), vmString("{\"x\":2}"),
         vmObject(pc))
    check call(w, 1003, vmString("mydb"), vmString("j"),
               vmObject(pc)).strVal == "{\"x\":2}"
    discard call(w, 601, vmString("mydb"), vmString("k"), vmObject(pc))
    check call(w, 596, vmString("mydb"), vmString("k"), vmObject(pc)).intVal == 0
    discard call(w, 594, vmString("mydb"))
    check call(w, 599, vmString("mydb"), vmString("s"),
               vmObject(pc)).strVal == ""
    let path = getTempDir() / ("newnw_world_campaign_" &
      $getCurrentProcessId() & ".sqlite")
    for suffix in ["", "-wal", "-shm"]:
      if fileExists(path & suffix): removeFile(path & suffix)
    let w2 = newWorld(proc (name: string): Option[string] = none(string),
                      campaignPath = path)
    let ctx2 = w2.host.ctx
    let pc2 = ctx2.addObject(okCreature, "pc", "PC", "pc", isPC = true)
    discard call(w2, 590, vmString("p"), vmString("q"), vmInt(5), vmObject(pc2))
    w2.campaignDb.closeCampaignDb()
    let s = openCampaignDb(path)
    check s.campaignGetInt("p", "q") == 5
    closeCampaignDb(s)
    for suffix in ["", "-wal", "-shm"]:
      if fileExists(path & suffix): removeFile(path & suffix)

  test "campaign object blobs share the variable namespace (vtype 5)":
    let s = openCampaignDb("")
    defer: closeCampaignDb(s)
    s.campaignSetObject("db", "cache", "{\"kind\":\"okCreature\"}")
    check s.campaignGetObject("db", "cache") == "{\"kind\":\"okCreature\"}"
    check s.campaignGetObject("db", "missing") == ""
    check s.campaignGetString("db", "cache") == ""   # typed getters miss
    s.campaignSetInt("db", "cache", 3)
    check s.campaignGetObject("db", "cache") == ""   # overwritten by int
    check s.campaignGetInt("db", "cache") == 3
    s.campaignSetObject("db", "cache", "{\"kind\":\"okItem\"}")
    check s.campaignGetObject("db", "cache") == "{\"kind\":\"okItem\"}"
    check s.campaignGetInt("db", "cache") == 0
    s.campaignDestroyDb("db")
    check s.campaignGetObject("db", "cache") == ""
