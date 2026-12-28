import std/[algorithm, math, options, os, streams, strutils, tables,
            unittest]

import neverwinter/[resman, resref, gff]
import neverwinter/nwscript/nwasm
import newnw/[ncs, nwvm, natives, world, space, layers, save]

const
  WalkMat = 3
  StoneMat = 6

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
  discard a.emit(CONSTANT, TYPE_STRING, u16be(uint16(s.len)) & s)

proc act(a: var Asm, cmd: uint16, argc: uint8) =
  discard a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc ret(a: var Asm) = discard a.emit(RET)

proc markerBody(s: string): string =
  var b: Asm
  b.cS(s)
  b.act(1, 1)
  b.ret
  b.bytes

proc tagOfNativeBody(nativeId: uint16): string =
  ## Prints GetTag(<nativeId>()): GetEnteringObject, GetLastUsedBy, etc.
  var b: Asm
  b.act(nativeId, 0)
  b.act(168, 1)   # GetTag
  b.act(1, 1)     # PrintString
  b.ret
  b.bytes

proc tagOfSelfNativeBody(nativeId: uint16): string =
  ## Prints GetTag(<nativeId>(OBJECT_SELF)) for natives taking an object.
  var b: Asm
  b.cO(ObjSelfRaw)
  b.act(nativeId, 1)
  b.act(168, 1)
  b.act(1, 1)
  b.ret
  b.bytes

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

proc noneScript(): proc (name: string): Option[string] =
  proc get(name: string): Option[string] = none(string)
  get

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

proc meshText(verts: seq[array[3, float32]],
              faces: seq[tuple[a, b, c: int, mat: int]],
              name = "probe", node = "aabb walkmesh"): string =
  result = "#MAXWALKMESH ASCII\r\nbeginwalkmeshgeom " & name & "\r\n"
  result.add "node " & node & "\r\n"
  result.add "  verts " & $verts.len & "\r\n"
  for v in verts:
    result.add "    " & $v[0] & " " & $v[1] & " " & $v[2] & "\r\n"
  result.add "  faces " & $faces.len & "\r\n"
  for f in faces:
    result.add "    " & $f.a & " " & $f.b & " " & $f.c & " 0 0 0 0 " &
      $f.mat & "\r\n"
  result.add "endnode\r\nendwalkmeshgeom " & name & "\r\n"

proc squareMesh(size = 5.0'f32, mat = 3, z = 0.0'f32): string =
  let s = size
  meshText(@[[ -s, -s, z], [s, -s, z], [s, s, z], [-s, s, z]],
           @[(0, 1, 2, mat), (0, 2, 3, mat)])

proc areRoot(tag, name: string, tileset = "", width = 0'i32, height = 0'i32,
             tiles: seq[tuple[id, orient, height: int32]] = @[],
             onEnter = "", onExit = "",
             onHeartbeat = ""): GffRoot =
  result = newGffRoot("ARE ")
  result.putValue("Tag", GffCExoString, tag)
  let nm = newCExoLocString()
  nm.entries[0] = name
  result.putValue("Name", GffCExoLocString, nm)
  if tileset.len > 0:
    result.putValue("Tileset", GffResRef, GffResRef(tileset))
    result.putValue("Width", GffInt, width)
    result.putValue("Height", GffInt, height)
    var tl = newGffList()
    for t in tiles:
      let s = newGffStruct()
      s.putValue("Tile_ID", GffInt, t.id)
      s.putValue("Tile_Orientation", GffInt, t.orient)
      s.putValue("Tile_Height", GffInt, t.height)
      tl.add s
    result.putValue("Tile_List", GffList, tl)
  if onEnter.len > 0:
    result.putValue("OnEnter", GffResRef, GffResRef(onEnter))
  if onExit.len > 0:
    result.putValue("OnExit", GffResRef, GffResRef(onExit))
  if onHeartbeat.len > 0:
    result.putValue("OnHeartbeat", GffResRef, GffResRef(onHeartbeat))

proc setText(interior = true, tiles: seq[tuple[id: int32, model: string]]):
    string =
  result = "[GENERAL]\nName=TESTTS\nType=SET\nVersion=V1.0\n" &
    "Interior=" & (if interior: "1" else: "0") & "\n\n"
  for t in tiles:
    result.add "[TILE" & $t.id & "]\nModel=" & t.model & "\n\n"

proc moduleIfo(areas: seq[string], entryArea = "", entryX = 0.0'f32,
               entryY = 0.0'f32, entryZ = 0.0'f32): GffRoot =
  result = newGffRoot("IFO ")
  let nm = newCExoLocString()
  nm.entries[0] = "Space Test Module"
  result.putValue("Mod_Name", GffCExoLocString, nm)
  result.putValue("Mod_Tag", GffCExoString, "SPACE")
  var al = newGffList()
  for a in areas:
    let s = newGffStruct()
    s.putValue("Area_Name", GffResRef, GffResRef(a))
    al.add s
  result.putValue("Mod_Area_list", GffList, al)
  if entryArea.len > 0:
    result.putValue("Mod_Entry_Area", GffResRef, GffResRef(entryArea))
    result.putValue("Mod_Entry_X", GffFloat, entryX)
    result.putValue("Mod_Entry_Y", GffFloat, entryY)
    result.putValue("Mod_Entry_Z", GffFloat, entryZ)
    result.putValue("Mod_Entry_Dir_X", GffFloat, 1.0'f32)
    result.putValue("Mod_Entry_Dir_Y", GffFloat, 0.0'f32)

proc gitWaypoint(tag: string, x, y, z: float32,
                 xo = 0.0'f32, yo = 0.0'f32): GffStruct =
  result = newGffStruct()
  result.putValue("TemplateResRef", GffResRef, GffResRef("wp_t"))
  result.putValue("Tag", GffCExoString, tag)
  result.putValue("XPosition", GffFloat, x)
  result.putValue("YPosition", GffFloat, y)
  result.putValue("ZPosition", GffFloat, z)
  result.putValue("XOrientation", GffFloat, xo)
  result.putValue("YOrientation", GffFloat, yo)

proc gitDoor(tag: string, x, y: float32, linkedTo = "",
             linkedFlags = 0, locked = false, keyRequired = false,
             keyName = "", onOpen = "", onFailToOpen = ""): GffStruct =
  result = newGffStruct()
  result.putValue("TemplateResRef", GffResRef, GffResRef("door_t"))
  result.putValue("Tag", GffCExoString, tag)
  result.putValue("X", GffFloat, x)
  result.putValue("Y", GffFloat, y)
  result.putValue("Z", GffFloat, 0.0'f32)
  result.putValue("Bearing", GffFloat, 0.0'f32)
  result.putValue("Locked", GffByte, if locked: 1'u8 else: 0'u8)
  result.putValue("KeyRequired", GffByte, if keyRequired: 1'u8 else: 0'u8)
  result.putValue("KeyName", GffCExoString, keyName)
  result.putValue("LinkedTo", GffCExoString, linkedTo)
  result.putValue("LinkedToFlags", GffByte, uint8(linkedFlags))
  result.putValue("OnOpen", GffResRef, GffResRef(onOpen))
  result.putValue("OnFailToOpen", GffResRef, GffResRef(onFailToOpen))

proc gitTrigger(tag: string, x, y: float32,
                poly: seq[array[2, float32]], linkedTo = "",
                linkedFlags = 0, onEnter = "", onExit = ""): GffStruct =
  result = newGffStruct()
  result.putValue("TemplateResRef", GffResRef, GffResRef("trig_t"))
  result.putValue("Tag", GffCExoString, tag)
  result.putValue("XPosition", GffFloat, x)
  result.putValue("YPosition", GffFloat, y)
  result.putValue("ZPosition", GffFloat, 0.0'f32)
  result.putValue("XOrientation", GffFloat, 0.0'f32)
  result.putValue("YOrientation", GffFloat, 0.0'f32)
  var geom = newGffList()
  for p in poly:
    let ps = newGffStruct()
    ps.putValue("PointX", GffFloat, p[0])
    ps.putValue("PointY", GffFloat, p[1])
    ps.putValue("PointZ", GffFloat, 0.0'f32)
    geom.add ps
  result.putValue("Geometry", GffList, geom)
  result.putValue("LinkedTo", GffCExoString, linkedTo)
  result.putValue("LinkedToFlags", GffByte, uint8(linkedFlags))
  result.putValue("ScriptOnEnter", GffResRef, GffResRef(onEnter))
  result.putValue("ScriptOnExit", GffResRef, GffResRef(onExit))

proc gitPlaceable(tag: string, x, y: float32, useable = true,
                  locked = false, onUsed = ""): GffStruct =
  result = newGffStruct()
  result.putValue("TemplateResRef", GffResRef, GffResRef("plc_t"))
  result.putValue("Tag", GffCExoString, tag)
  let nm = newCExoLocString()
  nm.entries[0] = "Chest"
  result.putValue("LocName", GffCExoLocString, nm)
  result.putValue("X", GffFloat, x)
  result.putValue("Y", GffFloat, y)
  result.putValue("Z", GffFloat, 0.0'f32)
  result.putValue("Bearing", GffFloat, 0.0'f32)
  result.putValue("Useable", GffByte, if useable: 1'u8 else: 0'u8)
  result.putValue("Locked", GffByte, if locked: 1'u8 else: 0'u8)
  result.putValue("OnUsed", GffResRef, GffResRef(onUsed))

proc gitRoot(waypoints: seq[GffStruct] = @[],
             doors: seq[GffStruct] = @[],
             triggers: seq[GffStruct] = @[],
             placeables: seq[GffStruct] = @[]): GffRoot =
  result = newGffRoot("GIT ")
  proc mkList(items: seq[GffStruct]): GffList =
    result = newGffList()
    for s in items: result.add s
  result.putValue("WaypointList", GffList, mkList(waypoints))
  result.putValue("Door List", GffList, mkList(doors))
  result.putValue("TriggerList", GffList, mkList(triggers))
  result.putValue("Placeable List", GffList, mkList(placeables))
  result.putValue("Creature List", GffList, mkList(@[]))

suite "walkmesh and tileset parsers (M2.7)":
  test "parses ASCII WOK geometry and materials":
    let text = meshText(@[[0.0'f32, 0, 0], [10, 0, 0], [10, 10, 0],
                          [0, 10, 0]],
                        @[(0, 1, 2, 3), (0, 2, 3, 6)])
    let m = parseWalkMesh(text)
    check m.name == "probe"
    check m.verts.len == 4
    check m.faces.len == 2
    check m.faces[0].material == 3
    check m.faces[1].material == 6
    check isWalkableMaterial(3) and not isWalkableMaterial(6)
    check not isWalkableMaterial(15) and not isWalkableMaterial(16)

  test "PWK/DWK dummy-only and trimesh nodes; binary rejected":
    let dwk = meshText(@[[-1.0'f32, -0.1, 0], [1, -0.1, 0], [1, 0.1, 0],
                         [-1, 0.1, 0]], @[(0, 1, 2, 7), (0, 2, 3, 7)],
                        "door", "trimesh mesh")
    check parseWalkMesh(dwk).faces.len == 2
    let dummyOnly = "#NWmax PWKMESH  ASCII\nnode dummy x\n  position 0 0 0\n" &
      "endnode\n"
    check parseWalkMesh(dummyOnly).isEmpty
    expect ValueError:
      discard parseWalkMesh("BMC V1.0WOK " & repeat('\0', 32))

  test "parses a tileset .set definition":
    let ts = parseTileset(setText(true, @[(0'i32, "tile_a"),
                                          (116'i32, "tic01_o20_01")]))
    check ts.name == "TESTTS"
    check ts.interior and ts.haveInterior
    check ts.tileModels[0] == "tile_a"
    check ts.tileModels[116] == "tic01_o20_01"

  test "composes an area walkmesh from tiles with orientation and offsets":
    var files = initTable[string, string]()
    files["testts.set"] = setText(true, @[(1'i32, "tile01")])
    files["tile01.wok"] = squareMesh(5.0'f32, WalkMat)
    let are = areRoot("A", "Area A", "testts", 2, 1,
      @[(1'i32, 0'i32, 0'i32), (1'i32, 1'i32, 0'i32)])
    let sp = buildAreaSpace(0x1000'u32, gffBytes(are), resolverWith(files))
    check sp.width == 2 and sp.height == 1
    check sp.interior and not sp.natural and not sp.aboveGround
    check sp.errors.len == 0
    check sp.faces.len == 4
    var minx = high(float32)
    var maxx = low(float32)
    var miny = high(float32)
    var maxy = low(float32)
    for f in sp.faces:
      for v in [f.v0, f.v1, f.v2]:
        minx = min(minx, v[0])
        maxx = max(maxx, v[0])
        miny = min(miny, v[1])
        maxy = max(maxy, v[1])
    check abs(minx) < 1e-3'f32 and abs(maxx - 20.0'f32) < 1e-3'f32
    check abs(miny) < 1e-3'f32 and abs(maxy - 10.0'f32) < 1e-3'f32
    check locateFace(sp, 2.0'f32, 8.0'f32) >= 0
    check locateFace(sp, 18.0'f32, 8.0'f32) >= 0
    check locateFace(sp, -2.0'f32, 5.0'f32) < 0
    check abs(pointZ(sp, 5.0'f32, 5.0'f32)) < 1e-3'f32

  test "real base-game WOK, tileset and demo module (local assets)":
    if not dirExists("data/base"): skip()
    let stack = buildDefaultStack("data/base",
      moduleFile = "data/base/data/mod/DockerDemo.mod")
    let rm = stack.rm
    let wokRr = newResolvedResRef("tic01_j01_01.wok")
    check rm[wokRr].isSome
    let mesh = parseWalkMesh(rm[wokRr].get().readAll())
    check mesh.faces.len == 56
    var mats: seq[int32] = @[]
    for f in mesh.faces:
      if f.material notin mats: mats.add f.material
    mats.sort()
    check mats == @[2'i32, 4, 7]
    let setRr = newResolvedResRef("tic01.set")
    let ts = parseTileset(rm[setRr].get().readAll())
    check ts.interior and ts.tileModels[116] == "tic01_o20_01"
    let w = newWorld(noneScript())
    check loadModule(w, resourceResolver(rm))
    let ctx = w.host.ctx
    check ctx.areas.len == 1
    let areaId = ctx.areas[0]
    check ctx.objects[areaId].tag == "Start"
    check w.spaces.hasKey(areaId)
    let sp = w.spaces[areaId]
    check sp.width == 4 and sp.height == 4 and sp.faces.len > 0
    check sp.interior
    var placeables = 0
    for id in ctx.residents.getOrDefault(areaId, @[]):
      if ctx.objects[id].kind == okPlaceable: inc placeables
    check placeables == 6
    check ctx.startLocation.areaId == areaId
    check abs(ctx.startLocation.x - 17.014'f32) < 0.01'f32

suite "pathfinding":
  test "A* walks around a non-walk barrier on the walkmesh":
    var files = initTable[string, string]()
    files["testts.set"] = setText(false, @[(1'i32, "full"),
                                           (2'i32, "corr"),
                                           (3'i32, "wall")])
    files["full.wok"] = squareMesh(5.0'f32, WalkMat)
    files["wall.wok"] = squareMesh(5.0'f32, StoneMat)
    # Corridor tile: bottom strip y in [-5,-3] walkable, upper part nonwalk.
    files["corr.wok"] = meshText(
      @[[-5.0'f32, -5, 0], [5, -5, 0], [5, -3, 0], [-5, -3, 0],
        [-5, -3, 0], [5, -3, 0], [5, 5, 0], [-5, 5, 0]],
      @[(0, 1, 2, WalkMat), (0, 2, 3, WalkMat),
        (4, 5, 6, StoneMat), (4, 6, 7, StoneMat)])
    let are = areRoot("A", "Area A", "testts", 3, 1,
      @[(1'i32, 0'i32, 0'i32), (2'i32, 0'i32, 0'i32),
        (1'i32, 0'i32, 0'i32)])
    let sp = buildAreaSpace(0x1000'u32, gffBytes(are), resolverWith(files))
    check sp.errors.len == 0
    check sp.faces.len == 8
    # Faces are adjacent along shared edges.
    var linked = 0
    for f in sp.faces:
      for link in f.links: inc linked
    check linked > 0
    let path = findPath(sp, [5.0'f32, 8.0'f32, 0.0'f32],
                        [25.0'f32, 8.0'f32, 0.0'f32])
    check path.len >= 3
    check abs(path[0][0] - 5.0'f32) < 0.01'f32
    check abs(path[^1][0] - 25.0'f32) < 0.01'f32
    # Every intermediate waypoint stays in the corridor (world y <= 2.1).
    var detour = 0.0'f32
    for i in 1 ..< path.len:
      let dx = path[i][0] - path[i - 1][0]
      let dy = path[i][1] - path[i - 1][1]
      detour += sqrt(dx * dx + dy * dy)
      if i < path.len - 1:
        check path[i][1] <= 2.2'f32
    check detour > 20.0'f32

  test "unreachable walkmesh gives an empty path":
    var files = initTable[string, string]()
    files["testts.set"] = setText(false, @[(1'i32, "full"),
                                           (3'i32, "wall")])
    files["full.wok"] = squareMesh(5.0'f32, WalkMat)
    files["wall.wok"] = squareMesh(5.0'f32, StoneMat)
    let are = areRoot("A", "Area A", "testts", 3, 1,
      @[(1'i32, 0'i32, 0'i32), (3'i32, 0'i32, 0'i32),
        (1'i32, 0'i32, 0'i32)])
    let sp = buildAreaSpace(0x1000'u32, gffBytes(are), resolverWith(files))
    let path = findPath(sp, [5.0'f32, 5.0'f32, 0.0'f32],
                        [25.0'f32, 5.0'f32, 0.0'f32])
    check path.len == 0

suite "trigger geometry":
  test "point-in-polygon includes interior and boundary, excludes outside":
    let poly: seq[array[2, float32]] = @[[0.0'f32, 0.0'f32],
                                         [4.0'f32, 0.0'f32],
                                         [4.0'f32, 4.0'f32],
                                         [0.0'f32, 4.0'f32]]
    check pointInPolygon(poly, 2.0'f32, 2.0'f32)
    check pointInPolygon(poly, 0.0'f32, 2.0'f32)     # edge
    check pointInPolygon(poly, 4.0'f32, 4.0'f32)     # corner
    check not pointInPolygon(poly, 5.0'f32, 2.0'f32)
    check not pointInPolygon(poly, 2.0'f32, -0.5'f32)

suite "space objects, movement and transitions":
  test "GIT loading, start location and query natives":
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"], "area01",
                                             2.0'f32, 3.0'f32, 0.0'f32))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    var git = gitRoot()
    git["WaypointList", GffList] = @[gitWaypoint("WP_B", 20.0'f32, 30.0'f32,
      0.0'f32, 0.0'f32, 1.0'f32)]
    git["Door List", GffList] = @[gitDoor("DOOR_A", 2.0'f32, 2.0'f32,
      "WP_B", 2, locked = true, keyRequired = true, keyName = "key1")]
    git["TriggerList", GffList] = @[gitTrigger("TRIG_A", 5.0'f32, 5.0'f32,
      @[[0.0'f32, 0.0'f32], [3.0'f32, 0.0'f32], [3.0'f32, 3.0'f32],
        [0.0'f32, 3.0'f32]], "WP_B", 2,
      onEnter = "trig_enter", onExit = "trig_exit")]
    git["Placeable List", GffList] = @[gitPlaceable("CHEST", 4.0'f32, 4.0'f32,
      useable = true, locked = false, onUsed = "chest_used")]
    files["area01.git"] = gffBytes(git)
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    let areaId = ctx.areas[0]
    let wp = call(w, 197, vmString("WP_B")).objVal
    check wp != 0'u32
    check ctx.objects[wp].kind == okWaypoint
    check ctx.objects[wp].posX == 20.0'f32
    check ctx.objects[wp].posY == 30.0'f32
    check abs(ctx.objects[wp].facing - 1.570796'f32) < 0.01'f32
    let door = call(w, 197, vmString("DOOR_A")).objVal
    check door == ObjInvalidRaw2                 # GetWaypointByTag filters
    var doorId = 0'u32
    var trigId = 0'u32
    var chestId = 0'u32
    for id, o in ctx.objects:
      case o.tag
      of "DOOR_A": doorId = id
      of "TRIG_A": trigId = id
      of "CHEST": chestId = id
      else: discard
    check doorId != 0'u32 and trigId != 0'u32 and chestId != 0'u32
    check ctx.objects[doorId].kind == okDoor and ctx.objects[doorId].locked
    check ctx.objects[trigId].kind == okTrigger
    check ctx.objects[trigId].triggerPoly.len == 4
    check ctx.objects[chestId].kind == okPlaceable
    check ctx.objects[chestId].useable
    check ctx.objects[doorId].transitionTo == "WP_B"
    check ctx.objects[doorId].transitionTarget == wp
    check ctx.objects[trigId].transitionTarget == wp
    check call(w, 198, vmObject(doorId)).objVal == wp
    let loc = call(w, 411)
    check loc.kind == vkLocation
    let sl = ctx.locations[loc.locVal]
    check sl.areaId == areaId
    check sl.x == 2.0'f32 and sl.y == 3.0'f32
    # SetTransitionTarget overrides the link.
    discard call(w, 863, vmObject(chestId), vmObject(wp))
    check call(w, 198, vmObject(chestId)).objVal == wp
    discard call(w, 863, vmObject(chestId), vmObject(ObjInvalidRaw2))
    check call(w, 198, vmObject(chestId)).objVal == ObjInvalidRaw2
    # Area queries: no tileset -> size 0 and non-interior.
    check call(w, 829, vmInt(1), vmObject(areaId)).intVal == 0
    check call(w, 716, vmObject(areaId)).intVal == 0

  test "ActionMoveToLocation walks through a trigger and transitions":
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["areaA", "areaB"]))
    files["areaA.are"] = gffBytes(areRoot("AreaA", "Area A",
      onExit = "areaa_exit"))
    files["areaB.are"] = gffBytes(areRoot("AreaB", "Area B",
      onEnter = "areab_enter"))
    var gitA = gitRoot()
    gitA["TriggerList", GffList] = @[gitTrigger("TRIG_A", 5.0'f32, 5.0'f32,
      @[[0.0'f32, 0.0'f32], [4.0'f32, 0.0'f32], [4.0'f32, 4.0'f32],
        [0.0'f32, 4.0'f32]], "WP_B", 2,
      onEnter = "trig_enter", onExit = "trig_exit")]
    files["areaA.git"] = gffBytes(gitA)
    var gitB = gitRoot()
    gitB["WaypointList", GffList] = @[gitWaypoint("WP_B", 20.0'f32, 30.0'f32,
      0.0'f32)]
    files["areaB.git"] = gffBytes(gitB)
    files["trig_enter.ncs"] = tagOfNativeBody(25)   # GetEnteringObject
    files["trig_exit.ncs"] = tagOfNativeBody(26)    # GetExitingObject
    files["areaa_exit.ncs"] = tagOfNativeBody(26)
    files["areab_enter.ncs"] = tagOfNativeBody(25)

    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    var areaA = 0'u32
    var areaB = 0'u32
    for id in ctx.areas:
      if ctx.objects[id].tag == "AreaA": areaA = id
      elif ctx.objects[id].tag == "AreaB": areaB = id
    check areaA != 0'u32 and areaB != 0'u32
    let hero = ctx.addObject(okCreature, "Hero", "Hero", "hero",
                             areaId = areaA, isPC = true)
    var o = ctx.objects[hero]
    o.posX = 1.0'f32
    o.posY = 1.0'f32
    ctx.objects[hero] = o
    ctx.events.selfId = hero
    let dest = newLocationHandle(ctx, Location(areaId: areaA, x: 6.0'f32,
                                              y: 6.0'f32, z: 0.0'f32))
    discard call(w, 21, vmLocation(dest), vmInt(1))   # ActionMoveToLocation
    w.advance(5000)
    check w.host.errors.len == 0
    check ctx.objects[hero].areaId == areaB
    check abs(ctx.objects[hero].posX - 20.0'f32) < 0.01'f32
    check abs(ctx.objects[hero].posY - 30.0'f32) < 0.01'f32
    check not w.moves.hasKey(hero)
    # Trigger OnEnter fired with the entering object; trigger exit, area exit
    # and area enter followed in order.
    check ctx.logs == @["Hero", "Hero", "Hero", "Hero"]
    check w.triggersInside.getOrDefault(hero).len == 0

  test "locked door with key, OnFailToOpen, OnOpen and transition":
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["areaA", "areaB"]))
    files["areaA.are"] = gffBytes(areRoot("AreaA", "Area A"))
    files["areaB.are"] = gffBytes(areRoot("AreaB", "Area B"))
    var gitA = gitRoot()
    gitA["Door List", GffList] = @[gitDoor("DOOR_A", 2.0'f32, 2.0'f32,
      "WP_B", 2, locked = true, keyRequired = true, keyName = "key1",
      onOpen = "door_open", onFailToOpen = "door_fail")]
    files["areaA.git"] = gffBytes(gitA)
    var gitB = gitRoot()
    gitB["WaypointList", GffList] = @[gitWaypoint("WP_B", 25.0'f32, 35.0'f32,
      0.0'f32)]
    files["areaB.git"] = gffBytes(gitB)
    files["door_open.ncs"] = tagOfSelfNativeBody(376)   # GetLastOpenedBy
    files["door_fail.ncs"] = markerBody("fail")
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    var areaA = 0'u32
    var areaB = 0'u32
    for id in ctx.areas:
      if ctx.objects[id].tag == "AreaA": areaA = id
      elif ctx.objects[id].tag == "AreaB": areaB = id
    var doorId = 0'u32
    for id, o in ctx.objects:
      if o.tag == "DOOR_A": doorId = id
    let hero = ctx.addObject(okCreature, "Hero", "Hero", "hero",
                             areaId = areaA, isPC = true)
    ctx.events.selfId = hero
    # Locked, no key: cannot open; OnFailToOpen fires.
    check call(w, 325, vmObject(doorId)).intVal == 1
    check call(w, 337, vmObject(doorId), vmInt(0)).intVal == 0
    discard call(w, 43, vmObject(doorId), vmInt(0))
    w.advance(0)
    check ctx.logs == @["fail"]
    check ctx.objects[doorId].locked and not ctx.objects[doorId].doorOpen
    check ctx.objects[hero].areaId == areaA
    # Give the hero the key: action possible, opens, runs OnOpen, transitions.
    let keyId = ctx.addObject(okItem, "key1", "Key", "key1", areaId = areaA)
    ctx.inventory[hero] = @[keyId]
    check call(w, 337, vmObject(doorId), vmInt(0)).intVal == 1
    discard call(w, 43, vmObject(doorId), vmInt(0))
    w.advance(0)
    check ctx.logs == @["fail", "Hero"]
    check not ctx.objects[doorId].locked and ctx.objects[doorId].doorOpen
    check ctx.objects[hero].areaId == areaB
    check abs(ctx.objects[hero].posX - 25.0'f32) < 0.01'f32
    check abs(ctx.objects[hero].posY - 35.0'f32) < 0.01'f32

  test "door actions and lock natives without a transition":
    let w = newWorld(noneScript())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "A", "Area A", "a")
    let hero = ctx.addObject(okCreature, "Hero", "Hero", "hero",
                             areaId = area, isPC = true)
    let door = ctx.addObject(okDoor, "D", "Door", "d", areaId = area)
    var d = ctx.objects[door]
    d.locked = true
    d.keyRequired = false
    ctx.objects[door] = d
    ctx.events.selfId = hero
    check call(w, 325, vmObject(door)).intVal == 1
    check call(w, 337, vmObject(door), vmInt(0)).intVal == 0
    check call(w, 337, vmObject(door), vmInt(1)).intVal == 1
    discard call(w, 338, vmObject(door), vmInt(1))   # unlock
    check call(w, 325, vmObject(door)).intVal == 0
    check call(w, 337, vmObject(door), vmInt(0)).intVal == 1
    discard call(w, 43, vmObject(door), vmInt(0))
    w.advance(0)
    check ctx.objects[door].doorOpen
    discard call(w, 44, vmObject(door), vmInt(0))
    w.advance(0)
    check not ctx.objects[door].doorOpen
    discard call(w, 324, vmObject(door), vmInt(1))
    check call(w, 325, vmObject(door)).intVal == 1
    discard call(w, 338, vmObject(door), vmInt(0))   # still locked: no open
    check not ctx.objects[door].doorOpen
    check call(w, 336).objVal == ObjInvalidRaw2

  test "placeable use, useable flag, lock and OnUsed":
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["areaA"]))
    files["areaA.are"] = gffBytes(areRoot("AreaA", "Area A"))
    var git = gitRoot()
    git["Placeable List", GffList] = @[gitPlaceable("CHEST", 4.0'f32,
      4.0'f32, useable = true, locked = false, onUsed = "chest_used")]
    files["areaA.git"] = gffBytes(git)
    files["chest_used.ncs"] = tagOfNativeBody(330)   # GetLastUsedBy
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    let areaId = ctx.areas[0]
    var chest = 0'u32
    for id, o in ctx.objects:
      if o.tag == "CHEST": chest = id
    let hero = ctx.addObject(okCreature, "Hero", "Hero", "hero",
                             areaId = areaId, isPC = true)
    ctx.events.selfId = hero
    check call(w, 587, vmObject(chest)).intVal == 1
    check call(w, 546, vmObject(chest), vmInt(0)).intVal == 1
    discard call(w, 547, vmObject(chest), vmInt(0))
    check ctx.logs == @["Hero"]
    # locked placeables are not useable
    discard call(w, 324, vmObject(chest), vmInt(1))
    check call(w, 546, vmObject(chest), vmInt(0)).intVal == 0
    discard call(w, 547, vmObject(chest), vmInt(0))
    check ctx.logs == @["Hero"]
    discard call(w, 324, vmObject(chest), vmInt(0))
    discard call(w, 835, vmObject(chest), vmInt(0))
    check call(w, 587, vmObject(chest)).intVal == 0
    check call(w, 546, vmObject(chest), vmInt(0)).intVal == 0
    discard call(w, 835, vmObject(chest), vmInt(1))
    discard call(w, 329, vmObject(chest))   # ActionInteractObject
    w.advance(0)
    check ctx.logs == @["Hero", "Hero"]

  test "facing, nearest object queries and area size with a tileset":
    var files = initTable[string, string]()
    files["testts.set"] = setText(true, @[(1'i32, "tile01")])
    files["tile01.wok"] = squareMesh(5.0'f32, WalkMat)
    files["module.ifo"] = gffBytes(moduleIfo(@["areaA"]))
    files["areaA.are"] = gffBytes(areRoot("AreaA", "Area A", "testts", 2, 2,
      @[(1'i32, 0'i32, 0'i32), (1'i32, 0'i32, 0'i32),
        (1'i32, 0'i32, 0'i32), (1'i32, 0'i32, 0'i32)]))
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    check call(w, 829, vmInt(0), vmObject(area)).intVal == 2  # AREA_HEIGHT
    check call(w, 829, vmInt(1), vmObject(area)).intVal == 2  # AREA_WIDTH
    check call(w, 716, vmObject(area)).intVal == 1
    check call(w, 725, vmObject(area)).intVal == 0
    check call(w, 726, vmObject(area)).intVal == 0
    let a = ctx.addObject(okCreature, "A", "A", "a", areaId = area)
    let b = ctx.addObject(okCreature, "B", "B", "b", areaId = area)
    var oa = ctx.objects[a]
    oa.posX = 2.0'f32
    oa.posY = 2.0'f32
    ctx.objects[a] = oa
    var ob = ctx.objects[b]
    ob.posX = 15.0'f32
    ob.posY = 15.0'f32
    ctx.objects[b] = ob
    ctx.events.selfId = a
    check call(w, 227, vmInt(1), vmObject(a), vmInt(1)).objVal == b
    check call(w, 229, vmString("B"), vmObject(a), vmInt(1)).objVal == b
    check call(w, 228, vmInt(1), vmLocation(newLocationHandle(ctx,
      Location(areaId: area, x: 14.0'f32, y: 14.0'f32))), vmInt(1)).objVal ==
      b
    discard call(w, 10, vmFloat(1.25'f32), vmObject(a))
    check abs(ctx.objects[a].facing - 1.25'f32) < 1e-5'f32
    discard call(w, 143, vmVector(15.0'f32, 2.0'f32, 0.0'f32), vmObject(a))
    check abs(ctx.objects[a].facing) < 1e-5'f32    # facing +x

  test "jump across areas cancels movement and fires area hooks":
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["areaA", "areaB"]))
    files["areaA.are"] = gffBytes(areRoot("AreaA", "Area A",
      onExit = "a_exit"))
    files["areaB.are"] = gffBytes(areRoot("AreaB", "Area B",
      onEnter = "b_enter"))
    var gitB = gitRoot()
    gitB["WaypointList", GffList] = @[gitWaypoint("WP_B", 8.0'f32, 9.0'f32,
      0.0'f32)]
    files["areaB.git"] = gffBytes(gitB)
    files["a_exit.ncs"] = markerBody("out")
    files["b_enter.ncs"] = markerBody("in")
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    var areaA = 0'u32
    var areaB = 0'u32
    for id in ctx.areas:
      if ctx.objects[id].tag == "AreaA": areaA = id
      elif ctx.objects[id].tag == "AreaB": areaB = id
    let hero = ctx.addObject(okCreature, "Hero", "Hero", "hero",
                             areaId = areaA, isPC = true)
    ctx.events.selfId = hero
    let far = newLocationHandle(ctx, Location(areaId: areaA, x: 30.0'f32,
                                             y: 30.0'f32, z: 0.0'f32))
    discard call(w, 21, vmLocation(far), vmInt(0))
    w.advance(500)                              # moving
    check w.moves.hasKey(hero)
    ctx.events.selfId = hero
    discard call(w, 385, vmObject(ctx.tags["WP_B"][0]), vmInt(1))
    check ctx.objects[hero].areaId == areaB
    check not w.moves.hasKey(hero)
    check abs(ctx.objects[hero].posX - 8.0'f32) < 0.01'f32
    check ctx.logs == @["out", "in"]

suite "space save/load":
  test "door/trigger/placeable state and start location round-trip":
    let w = newWorld(noneScript())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "A", "Area A", "a")
    let door = ctx.addObject(okDoor, "D", "Door", "d", areaId = area)
    let trig = ctx.addObject(okTrigger, "T", "Trig", "t", areaId = area)
    let plc = ctx.addObject(okPlaceable, "P", "Chest", "p", areaId = area)
    var od = ctx.objects[door]
    od.doorOpen = true
    od.locked = false
    od.transitionTo = "WP"
    od.transitionTarget = trig
    od.onOpen = "d_open"
    od.keyTag = "k"
    ctx.objects[door] = od
    var ot = ctx.objects[trig]
    ot.triggerType = 2
    ot.onEnter = "t_enter"
    ot.onExit = "t_exit"
    ot.triggerPoly = @[[0.0'f32, 0.0'f32], [2.0'f32, 0.0'f32],
                       [2.0'f32, 2.0'f32], [0.0'f32, 2.0'f32]]
    ctx.objects[trig] = ot
    var op = ctx.objects[plc]
    op.useable = true
    op.placeableType = 3
    op.onUsed = "p_used"
    op.appearance = 12
    ctx.objects[plc] = op
    ctx.startLocation = Location(areaId: area, x: 3.0'f32, y: 4.0'f32,
                                 z: 0.5'f32, facing: 1.5'f32)
    let doc = saveWorld(w)
    let w2 = loadWorld(noneScript(), doc)
    let c2 = w2.host.ctx
    check c2.objects[door].doorOpen and not c2.objects[door].locked
    check c2.objects[door].transitionTarget == trig
    check c2.objects[door].keyTag == "k"
    check c2.objects[door].onOpen == "d_open"
    check c2.objects[trig].triggerType == 2
    check c2.objects[trig].triggerPoly.len == 4
    check c2.objects[trig].triggerPoly[2] == [2.0'f32, 2.0'f32]
    check c2.objects[trig].onEnter == "t_enter" and
          c2.objects[trig].onExit == "t_exit"
    check c2.objects[plc].useable and c2.objects[plc].placeableType == 3
    check c2.objects[plc].onUsed == "p_used"
    check c2.objects[plc].appearance == 12
    check c2.startLocation.areaId == area
    check c2.startLocation.x == 3.0'f32 and c2.startLocation.facing == 1.5'f32
