## Space (M2.7): WOK/PWK/DWK walkmesh parsers, tileset walkmesh composition,
## walkmesh pathfinding, and area GIT object loading (triggers, doors,
## placeables, waypoints, creatures). Engine-side conventions (grid placement,
## orientation, walkable material ids, pathfinding and transitions) are
## documented in `formats/space.md`.

import std/[algorithm, math, options, streams, strutils, tables]

import neverwinter/gff
import newnw/[natives, rules, items]

type
  Vec3* = array[3, float32]

  WalkFace* = object
    v0*, v1*, v2*: int32
    material*: int32

  WalkMesh* = object
    name*: string
    verts*: seq[Vec3]
    faces*: seq[WalkFace]

  Tileset* = object
    name*: string
    interior*: bool
    haveInterior*: bool
    tileModels*: Table[int32, string]   # TILE_ID -> Model resref

  SpaceLink* = object
    face*: int32
    a*, b*: Vec3                       # shared edge segment (world coords)

  SpaceFace* = object
    ## World-space walkmesh triangle. Edge i is opposite vertex i:
    ## 0 = (v1,v2), 1 = (v2,v0), 2 = (v0,v1). `links` connects faces across
    ## shared edges (including partially collinear edges across tiles).
    v0*, v1*, v2*: Vec3
    material*: int32
    links*: seq[SpaceLink]

  AreaSpace* = ref object
    areaId*: uint32
    tileset*: string
    width*, height*: int32
    interior*, natural*, aboveGround*: bool
    faces*: seq[SpaceFace]
    errors*: seq[string]

const
  TileSize* = 10.0'f32          # NWN tile grid step (meters)
  HalfTile* = 5.0'f32
  NonWalkMaterial* = 6'i32      # tileset material "Nonwalk"
  BottomlessPitMaterial* = 15'i32
  DeepWaterMaterial* = 16'i32
  EdgeEpsilon* = 0.002'f32
  PointEpsilon = 1e-4

proc isWalkableMaterial*(material: int32): bool =
  ## NWN walkmesh material ids block movement for Nonwalk, BottomlessPit and
  ## DeepWater; all other surfaces (including water/lava) are walkable.
  material notin [NonWalkMaterial, BottomlessPitMaterial, DeepWaterMaterial]

# ---- ASCII walkmesh parser (WOK / PWK / DWK) ----

proc parseWalkMesh*(data: string): WalkMesh =
  ## Parses the NWmax/CleanModels ASCII walkmesh text (`beginwalkmeshgeom`,
  ## `verts`/`faces` blocks). Used for WOK, PWK and DWK; dummy-only files
  ## yield an empty mesh. Binary `BMC V1.0` walkmeshes are rejected with a
  ## clear error (none exist in the shipped data set).
  if data.len >= 4 and data[0 ..< 4] == "BMC ":
    raise newException(ValueError,
      "binary BMC walkmesh format is not supported (ASCII only)")
  let lines = data.splitLines()
  var i = 0
  var inNode = false
  while i < lines.len:
    let raw = lines[i].strip()
    inc i
    if raw.len == 0 or raw[0] == '#': continue
    let parts = raw.splitWhitespace()
    if parts.len == 0: continue
    case parts[0]
    of "beginwalkmeshgeom":
      inNode = false
      if parts.len >= 2: result.name = parts[1]
    of "node":
      inNode = true
    of "endnode", "endwalkmeshgeom":
      inNode = false
    of "verts":
      if parts.len < 2: raise newException(ValueError, "bad verts line")
      let n = parseInt(parts[1])
      if n < 0: raise newException(ValueError, "negative vert count")
      let base = result.verts.len
      if i + n > lines.len:
        raise newException(ValueError, "truncated verts block")
      for k in 0 ..< n:
        let vp = lines[i + k].strip().splitWhitespace()
        if vp.len < 3:
          raise newException(ValueError, "bad vertex line")
        result.verts.add [parseFloat(vp[0]).float32,
                          parseFloat(vp[1]).float32,
                          parseFloat(vp[2]).float32]
      i += n
      discard base
    of "faces":
      if parts.len < 2: raise newException(ValueError, "bad faces line")
      let n = parseInt(parts[1])
      if n < 0: raise newException(ValueError, "negative face count")
      if i + n > lines.len:
        raise newException(ValueError, "truncated faces block")
      for k in 0 ..< n:
        let fp = lines[i + k].strip().splitWhitespace()
        if fp.len < 4: continue
        let a = parseInt(fp[0])
        let b = parseInt(fp[1])
        let c = parseInt(fp[2])
        let mat = parseInt(fp[^1])
        if a < 0 or b < 0 or c < 0 or a >= result.verts.len or
           b >= result.verts.len or c >= result.verts.len:
          raise newException(ValueError, "face vertex index out of range")
        result.faces.add WalkFace(v0: int32(a), v1: int32(b), v2: int32(c),
                                  material: int32(mat))
      i += n
    else:
      discard
  discard inNode

proc isEmpty*(m: WalkMesh): bool = m.faces.len == 0

# ---- tileset (.set text) parser ----

proc parseTileset*(text: string): Tileset =
  ## Parses the INI-style `*.set` tileset definition: `[GENERAL]` flags and
  ## each `[TILE<id>]` Model resref.
  var section = ""
  for raw in text.splitLines():
    let line = raw.strip()
    if line.len == 0 or line[0] == ';': continue
    if line[0] == '[' and line[^1] == ']':
      section = line[1 ..< line.len - 1].strip()
      continue
    let eq = line.find('=')
    if eq < 0: continue
    let key = line[0 ..< eq].strip()
    let val = line[eq + 1 .. ^1].strip()
    if section == "GENERAL":
      case key.toLowerAscii
      of "name": result.name = val
      of "interior":
        result.haveInterior = true
        result.interior = val == "1"
      else: discard
    elif section.startsWith("TILE") and
         section.len > 4 and section[4 .. ^1].allCharsInSet({'0'..'9'}):
      let id = try: parseInt(section[4 .. ^1]) except ValueError: -1
      if id >= 0 and key.toLowerAscii == "model":
        result.tileModels[int32(id)] = val

# ---- geometry helpers ----

proc rotateTile(x, y: float32, orient: int): tuple[x, y: float32] =
  ## Tile orientations 0..3 rotate the tile counter-clockwise by 90 degrees
  ## per step around its local origin (matching the toolset tile layout).
  var px = x
  var py = y
  for _ in 0 ..< ((orient mod 4) + 4) mod 4:
    let nx = -py
    let ny = px
    px = nx
    py = ny
  (px, py)

proc buildAdjacency(space: AreaSpace) =
  ## Links faces across shared or partially overlapping collinear edges
  ## (tile seams often split a border edge differently on each side).
  type EdgeRef = tuple[face: int32, a, b: Vec3]
  var edges: seq[EdgeRef] = @[]
  var grid = initTable[(int32, int32), seq[int32]]()
  const Cell = 10.0'f32
  for fi in 0 ..< space.faces.len:
    let f = space.faces[fi]
    let vs = [f.v0, f.v1, f.v2]
    for e in 0 ..< 3:
      let a = vs[(e + 1) mod 3]
      let b = vs[(e + 2) mod 3]
      let dx = b[0] - a[0]
      let dy = b[1] - a[1]
      let dz = b[2] - a[2]
      if dx * dx + dy * dy + dz * dz < 1e-6'f32: continue
      let idx = int32(edges.len)
      edges.add (face: int32(fi), a: a, b: b)
      let gx0 = int32(floor(min(a[0], b[0]) / Cell))
      let gx1 = int32(floor(max(a[0], b[0]) / Cell))
      let gy0 = int32(floor(min(a[1], b[1]) / Cell))
      let gy1 = int32(floor(max(a[1], b[1]) / Cell))
      for gx in gx0 .. gx1:
        for gy in gy0 .. gy1:
          grid.mgetOrPut((gx, gy), @[]).add idx
  proc dot(a, b: Vec3): float32 =
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
  proc overlap(e1, e2: EdgeRef): tuple[ok: bool, p0, p1: Vec3] =
    let r: Vec3 = [e1.b[0] - e1.a[0], e1.b[1] - e1.a[1], e1.b[2] - e1.a[2]]
    let s: Vec3 = [e2.b[0] - e2.a[0], e2.b[1] - e2.a[1], e2.b[2] - e2.a[2]]
    let rl2 = dot(r, r)
    let sl2 = dot(s, s)
    if rl2 < 1e-8'f32 or sl2 < 1e-8'f32: return (false, e1.a, e1.b)
    let crossRS: Vec3 = [r[1] * s[2] - r[2] * s[1],
                         r[2] * s[0] - r[0] * s[2],
                         r[0] * s[1] - r[1] * s[0]]
    let crs = sqrt(dot(crossRS, crossRS))
    if crs > 0.02'f32 * sqrt(rl2 * sl2):
      return (false, e1.a, e1.b)
    let ac: Vec3 = [e2.a[0] - e1.a[0], e2.a[1] - e1.a[1], e2.a[2] - e1.a[2]]
    let ad: Vec3 = [e2.b[0] - e1.a[0], e2.b[1] - e1.a[1], e2.b[2] - e1.a[2]]
    let crossAC: Vec3 = [ac[1] * r[2] - ac[2] * r[1],
                         ac[2] * r[0] - ac[0] * r[2],
                         ac[0] * r[1] - ac[1] * r[0]]
    let crossAD: Vec3 = [ad[1] * r[2] - ad[2] * r[1],
                         ad[2] * r[0] - ad[0] * r[2],
                         ad[0] * r[1] - ad[1] * r[0]]
    let eps = 0.05'f32 * sqrt(rl2)
    if sqrt(dot(crossAC, crossAC)) > eps or sqrt(dot(crossAD, crossAD)) > eps:
      return (false, e1.a, e1.b)
    let tc = dot(ac, r) / rl2
    let td = dot(ad, r) / rl2
    let lo = max(0.0'f32, min(tc, td))
    let hi = min(1.0'f32, max(tc, td))
    if hi - lo <= 1e-4'f32: return (false, e1.a, e1.b)
    let p0: Vec3 = [e1.a[0] + r[0] * lo, e1.a[1] + r[1] * lo,
                    e1.a[2] + r[2] * lo]
    let p1: Vec3 = [e1.a[0] + r[0] * hi, e1.a[1] + r[1] * hi,
                    e1.a[2] + r[2] * hi]
    (true, p0, p1)
  var seen = initTable[(int32, int32), bool]()
  for _, list in grid:
    for i in 0 ..< list.len:
      for j in i + 1 ..< list.len:
        let ei = list[i]
        let ej = list[j]
        if edges[ei].face == edges[ej].face: continue
        let key = if ei < ej: (ei, ej) else: (ej, ei)
        if seen.hasKey(key): continue
        seen[key] = true
        let ov = overlap(edges[ei], edges[ej])
        if ov.ok:
          space.faces[edges[ei].face].links.add SpaceLink(
            face: edges[ej].face, a: ov.p0, b: ov.p1)
          space.faces[edges[ej].face].links.add SpaceLink(
            face: edges[ei].face, a: ov.p0, b: ov.p1)

proc faceWalkable(space: AreaSpace, fi: int): bool =
  fi >= 0 and fi < space.faces.len and
    isWalkableMaterial(space.faces[fi].material)

proc triContains2D(a, b, c: Vec3, x, y: float32): bool =
  let d1 = (x - b[0]) * (a[1] - b[1]) - (a[0] - b[0]) * (y - b[1])
  let d2 = (x - c[0]) * (b[1] - c[1]) - (b[0] - c[0]) * (y - c[1])
  let d3 = (x - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (y - a[1])
  let hasNeg = d1 < -PointEpsilon or d2 < -PointEpsilon or d3 < -PointEpsilon
  let hasPos = d1 > PointEpsilon or d2 > PointEpsilon or d3 > PointEpsilon
  not (hasNeg and hasPos)

proc triZ(a, b, c: Vec3, x, y: float32): float32 =
  let d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
  if abs(d) < 1e-6: return (a[2] + b[2] + c[2]) / 3.0'f32
  let w0 = ((b[1] - c[1]) * (x - c[0]) + (c[0] - b[0]) * (y - c[1])) / d
  let w1 = ((c[1] - a[1]) * (x - c[0]) + (a[0] - c[0]) * (y - c[1])) / d
  let w2 = 1.0'f32 - w0 - w1
  a[2] * w0 + b[2] * w1 + c[2] * w2

proc locateFace*(space: AreaSpace, x, y: float32,
                 walkableOnly = true): int =
  ## Index of a face containing (x, y), or -1 when outside.
  result = -1
  for fi in 0 ..< space.faces.len:
    if walkableOnly and not faceWalkable(space, fi): continue
    let f = space.faces[fi]
    if triContains2D(f.v0, f.v1, f.v2, x, y): return fi

proc nearestWalkablePoint*(space: AreaSpace, x, y: float32): Vec3 =
  ## Closest point on the walkable walkmesh to (x, y); (x, y, 0) when the
  ## space has no walkable faces.
  result = [x, y, 0.0'f32]
  var best = high(float32)
  for fi in 0 ..< space.faces.len:
    if not faceWalkable(space, fi): continue
    let f = space.faces[fi]
    let pts = [f.v0, f.v1, f.v2]
    for e in 0 ..< 3:
      let a = pts[(e + 1) mod 3]
      let b = pts[(e + 2) mod 3]
      let dx = b[0] - a[0]
      let dy = b[1] - a[1]
      let len2 = dx * dx + dy * dy
      var t = 0.0'f32
      if len2 > 1e-9:
        t = clamp(((x - a[0]) * dx + (y - a[1]) * dy) / len2, 0.0'f32,
                  1.0'f32)
      let px = a[0] + t * dx
      let py = a[1] + t * dy
      let d = (px - x) * (px - x) + (py - y) * (py - y)
      if d < best:
        best = d
        let pz = if triContains2D(f.v0, f.v1, f.v2, px, py):
                   triZ(f.v0, f.v1, f.v2, px, py)
                 else: a[2] + t * (b[2] - a[2])
        result = [px, py, pz]

proc sectorContains*(space: AreaSpace, x, y: float32): bool =
  locateFace(space, x, y) >= 0

proc pointZ*(space: AreaSpace, x, y: float32): float32 =
  let fi = locateFace(space, x, y)
  if fi < 0: return 0.0'f32
  let f = space.faces[fi]
  triZ(f.v0, f.v1, f.v2, x, y)

proc segmentWalkable(space: AreaSpace, a, b: Vec3): bool =
  let dx = b[0] - a[0]
  let dy = b[1] - a[1]
  let dist = sqrt(dx * dx + dy * dy)
  if dist < 0.05: return true
  let steps = max(1, int(ceil(dist / 0.25'f32)))
  for s in 1 ..< steps:
    let t = float32(s) / float32(steps)
    if locateFace(space, a[0] + dx * t, a[1] + dy * t) < 0: return false
  true

# ---- pathfinding (A* over walkmesh faces) ----

type
  PathNode = tuple[f: float32, g: float32, face: int32, entry, pt: Vec3]

proc findPath*(space: AreaSpace, start, goal: Vec3): seq[Vec3] =
  ## A* over walkable walkmesh faces. Returns world-space waypoints from the
  ## start to the goal (both snapped onto the walkable mesh), or an empty
  ## sequence when no walkable path exists. Deterministic: face index breaks
  ## ties. Paths are simplified by line-of-sight where the straight segment
  ## stays on walkable faces.
  if space.faces.len == 0: return @[]
  var s = start
  var g = goal
  var sf = locateFace(space, s[0], s[1])
  if sf < 0:
    s = nearestWalkablePoint(space, s[0], s[1])
    sf = locateFace(space, s[0], s[1])
  var gf = locateFace(space, g[0], g[1])
  if gf < 0:
    g = nearestWalkablePoint(space, g[0], g[1])
    gf = locateFace(space, g[0], g[1])
  if sf < 0 or gf < 0: return @[]
  s[2] = triZ(space.faces[sf].v0, space.faces[sf].v1, space.faces[sf].v2,
              s[0], s[1])
  g[2] = triZ(space.faces[gf].v0, space.faces[gf].v1, space.faces[gf].v2,
              g[0], g[1])
  if sf == gf:
    if segmentWalkable(space, s, g): return @[s, g]
  let n = space.faces.len
  var gScore = newSeq[float32](n)
  for i in 0 ..< n: gScore[i] = Inf
  var parent = newSeq[int32](n)
  for i in 0 ..< n: parent[i] = -1
  var closed = newSeq[bool](n)
  var heap: seq[PathNode] = @[]
  proc less(a, b: PathNode): bool =
    if a.f != b.f: a.f < b.f
    else: a.face < b.face
  proc heapPush(h: var seq[PathNode], v: PathNode) =
    h.add v
    var i = h.high
    while i > 0:
      let p = (i - 1) div 2
      if less(h[i], h[p]):
        swap(h[i], h[p])
        i = p
      else: break
  proc heapPop(h: var seq[PathNode]): PathNode =
    result = h[0]
    h[0] = h[^1]
    discard h.pop()
    var i = 0
    while true:
      let l = 2 * i + 1
      let r = l + 1
      var m = i
      if l < h.len and less(h[l], h[m]): m = l
      if r < h.len and less(h[r], h[m]): m = r
      if m == i: break
      swap(h[i], h[m])
      i = m
  proc heur(face: int32): float32 =
    let f = space.faces[face]
    let cx = (f.v0[0] + f.v1[0] + f.v2[0]) / 3.0'f32
    let cy = (f.v0[1] + f.v1[1] + f.v2[1]) / 3.0'f32
    sqrt((cx - g[0]) * (cx - g[0]) + (cy - g[1]) * (cy - g[1]))
  gScore[sf] = 0.0'f32
  heapPush(heap, (heur(int32(sf)), 0.0'f32, int32(sf), s, s))
  var found = false
  var portals: seq[Vec3] = @[]
  var entryOf = newSeq[Vec3](n)
  while heap.len > 0:
    let cur = heapPop(heap)
    let cf = int(cur.face)
    if closed[cf]: continue
    closed[cf] = true
    entryOf[cf] = cur.pt
    if cf == gf:
      found = true
      # Reconstruct portal points from goal face back to start face.
      var fi = int32(gf)
      while fi >= 0 and fi != int32(sf):
        portals.add entryOf[fi]
        fi = parent[fi]
      portals.reverse()
      break
    let f = space.faces[cf]
    let fromPt = cur.pt
    for link in f.links:
      let nf = int(link.face)
      if nf < 0 or closed[nf] or not faceWalkable(space, nf): continue
      let mid: Vec3 = [(link.a[0] + link.b[0]) / 2.0'f32,
                       (link.a[1] + link.b[1]) / 2.0'f32,
                       (link.a[2] + link.b[2]) / 2.0'f32]
      let step = sqrt((mid[0] - fromPt[0]) * (mid[0] - fromPt[0]) +
                      (mid[1] - fromPt[1]) * (mid[1] - fromPt[1]))
      let ng = cur.g + step
      if ng + 1e-4 < gScore[nf]:
        gScore[nf] = ng
        parent[nf] = int32(cf)
        heapPush(heap, (ng + heur(int32(nf)), ng, int32(nf), fromPt, mid))
  if not found: return @[]
  var pts: seq[Vec3] = @[s]
  for p in portals:
    if p != pts[^1]: pts.add p
  if g != pts[^1]: pts.add g
  # Line-of-sight simplification.
  var keep: seq[Vec3] = @[pts[0]]
  var idx = 0
  while idx < pts.high:
    var best = idx + 1
    var j = pts.high
    while j > idx + 1:
      if segmentWalkable(space, pts[idx], pts[j]):
        best = j
        break
      dec j
    keep.add pts[best]
    idx = best
  keep

# ---- area space composition ----

proc buildAreaSpace*(areaId: uint32, areData: string,
                     getResource: proc (resref, ext: string): Option[string]):
                     AreaSpace =
  ## Builds the area walkmesh by tiling the ARE Tile_List: each tile cell is
  ## placed at (col*10 + 5, row*10 + 5), rotated counter-clockwise by 90
  ## degrees per Tile_Orientation, and lifted by Tile_Height. Tile grids are
  ## row-major with index = row * Width + col and row 0 at y = 0.
  result = AreaSpace(areaId: areaId)
  var root: GffRoot
  try:
    root = readGffRoot(newStringStream(areData), lazyLoad = false)
  except CatchableError as e:
    result.errors.add "are parse failed: " & e.msg
    return
  if root.isNil: return
  result.tileset = $root.getOrDefault("Tileset", GffResRef(""))
  result.width = int32(root.getOrDefault("Width", GffInt(0)))
  result.height = int32(root.getOrDefault("Height", GffInt(0)))
  if result.tileset.len == 0 or result.width <= 0 or result.height <= 0:
    return
  var ts: Tileset
  let setData = getResource(result.tileset.toLowerAscii, "set")
  if setData.isSome:
    ts = parseTileset(setData.get())
    result.interior = ts.haveInterior and ts.interior
  else:
    result.errors.add "tileset not found: " & result.tileset
  result.natural = not result.interior
  result.aboveGround = not result.interior
  let tiles = root.getOrDefault("Tile_List", newGffList())
  var cache = initTable[string, WalkMesh]()
  for ti, tile in tiles:
    let col = int32(ti mod int(result.width))
    let row = int32(ti div int(result.width))
    let tileId = int32(tile.getOrDefault("Tile_ID", GffInt(0)))
    let orient = int(tile.getOrDefault("Tile_Orientation", GffInt(0)))
    let tileHeight = float32(tile.getOrDefault("Tile_Height", GffInt(0)))
    let model = ts.tileModels.getOrDefault(tileId)
    if model.len == 0: continue
    let key = model.toLowerAscii
    if not cache.hasKey(key):
      let wokData = getResource(key, "wok")
      if wokData.isNone:
        result.errors.add "walkmesh not found: " & key
        cache[key] = WalkMesh()
      else:
        try:
          cache[key] = parseWalkMesh(wokData.get())
        except CatchableError as e:
          result.errors.add "walkmesh " & key & ": " & e.msg
          cache[key] = WalkMesh()
    let mesh = cache[key]
    var worldVerts = newSeq[Vec3](mesh.verts.len)
    for vi, v in mesh.verts:
      let r = rotateTile(v[0], v[1], orient)
      worldVerts[vi] = [float32(col) * TileSize + HalfTile + r.x,
                        float32(row) * TileSize + HalfTile + r.y,
                        v[2] + tileHeight]
    for f in mesh.faces:
      result.faces.add SpaceFace(v0: worldVerts[f.v0], v1: worldVerts[f.v1],
                                 v2: worldVerts[f.v2], material: f.material,
                                 links: @[])
  buildAdjacency(result)

# ---- trigger polygons ----

proc pointInPolygon*(poly: openArray[array[2, float32]], x,
                     y: float32): bool =
  ## Even-odd point-in-polygon with boundary treated as inside.
  let n = poly.len
  if n < 3: return false
  for i in 0 ..< n:
    let a = poly[i]
    let b = poly[(i + 1) mod n]
    let cross = (x - a[0]) * (b[1] - a[1]) - (y - a[1]) * (b[0] - a[0])
    if abs(cross) <= 1e-4'f32:
      let minx = min(a[0], b[0]) - 1e-4'f32
      let maxx = max(a[0], b[0]) + 1e-4'f32
      let miny = min(a[1], b[1]) - 1e-4'f32
      let maxy = max(a[1], b[1]) + 1e-4'f32
      if x >= minx and x <= maxx and y >= miny and y <= maxy: return true
  var inside = false
  var j = n - 1
  for i in 0 ..< n:
    let xi = poly[i][0]
    let yi = poly[i][1]
    let xj = poly[j][0]
    let yj = poly[j][1]
    if ((yi > y) != (yj > y)) and
       (x < (xj - xi) * (y - yi) / (yj - yi) + xi):
      inside = not inside
    j = i
  inside

# ---- GIT (area dynamic objects) loader ----

proc locText(s: GffCExoLocString): string =
  if s.isNil or s.entries.isNil: "" else: s.entries.getOrDefault(0, "")

proc intOf(s: GffStruct, label: string): tuple[ok: bool, v: int32] =
  if s.isNil: return (false, 0'i32)
  if s.hasField(label, GffDword):
    return (true, int32(s[label, GffDword]))
  if s.hasField(label, GffInt):
    return (true, s[label, GffInt])
  if s.hasField(label, GffWord):
    return (true, int32(s[label, GffWord]))
  if s.hasField(label, GffShort):
    return (true, int32(s[label, GffShort]))
  if s.hasField(label, GffByte):
    return (true, int32(s[label, GffByte]))
  if s.hasField(label, GffChar):
    return (true, int32(s[label, GffChar]))
  (false, 0'i32)

proc floatOf(s: GffStruct, label: string): tuple[ok: bool, v: float32] =
  if s.isNil: return (false, 0.0'f32)
  if s.hasField(label, GffFloat):
    return (true, s[label, GffFloat])
  if s.hasField(label, GffDouble):
    return (true, float32(s[label, GffDouble]))
  if s.hasField(label, GffInt):
    return (true, float32(s[label, GffInt]))
  (false, 0.0'f32)

proc strOf(s: GffStruct, label: string): tuple[ok: bool, v: string] =
  if s.isNil: return (false, "")
  if s.hasField(label, GffCExoString):
    return (true, s[label, GffCExoString])
  if s.hasField(label, GffResRef):
    return (true, $s[label, GffResRef])
  (false, "")

proc locOf(s: GffStruct, label: string): string =
  if s.isNil: return ""
  if s.hasField(label, GffCExoLocString):
    return locText(s[label, GffCExoLocString])
  ""

proc boolOf(s: GffStruct, label: string): tuple[ok: bool, v: bool] =
  let r = intOf(s, label)
  if r.ok: (true, r.v != 0) else: (false, false)

type
  Lookup = object
    inst, tmpl: GffStruct

proc lkInt(l: Lookup, label: string, def: int32 = 0): int32 =
  let a = intOf(l.inst, label)
  if a.ok: return a.v
  let b = intOf(l.tmpl, label)
  if b.ok: return b.v
  def

proc lkFloat(l: Lookup, label: string, def: float32 = 0.0'f32): float32 =
  let a = floatOf(l.inst, label)
  if a.ok: return a.v
  let b = floatOf(l.tmpl, label)
  if b.ok: return b.v
  def

proc lkStr(l: Lookup, label: string, def = ""): string =
  let a = strOf(l.inst, label)
  if a.ok: return a.v
  let b = strOf(l.tmpl, label)
  if b.ok: return b.v
  def

proc lkBool(l: Lookup, label: string, def = false): bool =
  let a = boolOf(l.inst, label)
  if a.ok: return a.v
  let b = boolOf(l.tmpl, label)
  if b.ok: return b.v
  def

proc lkLoc(l: Lookup, label: string): string =
  let a = locOf(l.inst, label)
  if a.len > 0: return a
  locOf(l.tmpl, label)

proc lkList(l: Lookup, label: string): GffList =
  if not l.inst.isNil and l.inst.hasField(label, GffList):
    return l.inst[label, GffList]
  if not l.tmpl.isNil and l.tmpl.hasField(label, GffList):
    return l.tmpl[label, GffList]
  @[]

proc equipSlotFromStructId(id: int32): int =
  ## `Equip_ItemList` entries carry an inventory slot bitmask as struct id.
  if id <= 0: return -1
  var n = id
  var slot = 0
  while n > 1:
    if (n and 1) != 0: return -1
    n = n shr 1
    inc slot
  slot

proc applyCreatureSheet*(ctx: EngineCtx, rules: Rules, id: uint32,
                         inst, tmpl: GffStruct,
                         getResource: proc (resref, ext: string): Option[
                           string]) =
  ## Populates a creature's `Character` sheet and equipped items from its
  ## `.utc` template and/or GIT instance (instance fields win): abilities,
  ## size from the race's appearance row, feats, class levels, HP and
  ## `Equip_ItemList` items (`.uti` templates equipped into their slots).
  let lk = Lookup(inst: inst, tmpl: tmpl)
  var hp = lkInt(lk, "HitPoints", 0)
  if hp <= 0: hp = lkInt(lk, "HP", 1)
  hp = max(1'i32, hp)
  var curHp = lkInt(lk, "CurrentHitPoints", -1)
  if curHp < 0: curHp = lkInt(lk, "CurrentHP", hp)
  var ch = Character(race: lkInt(lk, "Race", 0),
                     gender: lkInt(lk, "Gender", 0),
                     alignment: [lkInt(lk, "GoodEvil", 50),
                                 lkInt(lk, "LawfulChaotic", 50)],
                     baseSkills: initTable[int32, int32](),
                     effectSkills: initTable[int32, int32](),
                     itemSkills: initTable[int32, int32](),
                     maxHp: hp, currentHp: clamp(curHp, 0, hp))
  const abilityFields = ["Str", "Dex", "Con", "Int", "Wis", "Cha"]
  for i, field in abilityFields:
    ch.baseAbilities[i] = lkInt(lk, field, 10)
  let sz = rules.sizeCategoryForRace(ch.race)
  ch.sizeCategory = if sz > 0: sz else: SizeMedium
  for fs in lkList(lk, "FeatList"):
    ch.feats.add intOf(fs, "Feat").v
  for cs in lkList(lk, "ClassList"):
    ch.classes.add ClassLevel(classId: intOf(cs, "Class").v,
                              level: max(1'i32, intOf(cs, "ClassLevel").v))
  ctx.chars[id] = ch
  for es in lkList(lk, "Equip_ItemList"):
    let slot = equipSlotFromStructId(es.id)
    if slot < 0 or slot >= NumInventorySlots: continue
    let res = strOf(es, "EquippedRes")
    if not res.ok or res.v.len == 0: continue
    let data = getResource(res.v.toLowerAscii, "uti")
    if data.isNone: continue
    let itemId = createItemFromUti(ctx, data.get())
    if itemId == 0: continue
    if addItemToInventory(ctx, itemId, id):
      discard equipItem(ctx, itemId, slot, rules)

proc loadTemplate(getResource: proc (resref, ext: string): Option[string],
                  resref, ext: string): GffStruct =
  if resref.len == 0: return nil
  let data = getResource(resref.toLowerAscii, ext)
  if data.isNone: return nil
  try:
    let root = readGffRoot(newStringStream(data.get()), lazyLoad = false)
    if root.isNil: return nil
    root
  except CatchableError:
    nil

proc headingFrom(xo, yo: float32): float32 =
  if abs(xo) < 1e-6'f32 and abs(yo) < 1e-6'f32: 0.0'f32
  else: arctan2(yo, xo)

proc loadAreaObjects*(ctx: EngineCtx, areaId: uint32, gitData: string,
                      getResource: proc (resref, ext: string): Option[string],
                      rules: Rules = nil) =
  ## Loads an area's `.git` dynamic objects into the world: triggers, doors,
  ## placeables, waypoints and creatures. GIT instance fields override the
  ## corresponding `.utt`/`.utd`/`.utp`/`.utc` template fields. Static `.gic`
  ## placeables are not script-visible and are not loaded.
  var root: GffRoot
  try:
    root = readGffRoot(newStringStream(gitData), lazyLoad = false)
  except CatchableError:
    return
  if root.isNil: return

  # Waypoints first so transitions can resolve waypoint targets by tag.
  if root.hasField("WaypointList", GffList):
    for s in root["WaypointList", GffList]:
      let resref = lkStr(Lookup(inst: s), "TemplateResRef")
      let tmpl = loadTemplate(getResource, resref, "utw")
      let lk = Lookup(inst: s, tmpl: tmpl)
      let tag = lk.lkStr("Tag")
      let name = lk.lkLoc("LocalizedName")
      let id = ctx.addObject(okWaypoint, tag, name, resref, areaId = areaId)
      var o = ctx.objects[id]
      o.posX = lkFloat(lk, "XPosition")
      o.posY = lkFloat(lk, "YPosition")
      o.posZ = lkFloat(lk, "ZPosition")
      o.facing = headingFrom(lkFloat(lk, "XOrientation"),
                             lkFloat(lk, "YOrientation"))
      ctx.objects[id] = o

  # Triggers.
  if root.hasField("TriggerList", GffList):
    for s in root["TriggerList", GffList]:
      let resref = lkStr(Lookup(inst: s), "TemplateResRef")
      let tmpl = loadTemplate(getResource, resref, "utt")
      let lk = Lookup(inst: s, tmpl: tmpl)
      let tag = lk.lkStr("Tag")
      let name = lk.lkLoc("LocalizedName")
      let id = ctx.addObject(okTrigger, tag, name, resref, areaId = areaId)
      var o = ctx.objects[id]
      o.posX = lkFloat(lk, "XPosition")
      o.posY = lkFloat(lk, "YPosition")
      o.posZ = lkFloat(lk, "ZPosition")
      o.facing = headingFrom(lkFloat(lk, "XOrientation"),
                             lkFloat(lk, "YOrientation"))
      o.triggerType = lkInt(lk, "Type")
      o.transitionTo = lkStr(lk, "LinkedTo")
      o.transitionFlags = lkInt(lk, "LinkedToFlags")
      o.onEnter = lkStr(lk, "ScriptOnEnter")
      o.onExit = lkStr(lk, "ScriptOnExit")
      o.onHeartbeat = lkStr(lk, "ScriptHeartbeat")
      o.onClick = lkStr(lk, "OnClick")
      o.onUserDefined = lkStr(lk, "ScriptUserDefine")
      var poly: seq[array[2, float32]] = @[]
      if s.hasField("Geometry", GffList):
        for ps in s["Geometry", GffList]:
          poly.add [floatOf(ps, "PointX").v, floatOf(ps, "PointY").v]
      elif tmpl != nil and tmpl.hasField("Geometry", GffList):
        for ps in tmpl["Geometry", GffList]:
          poly.add [floatOf(ps, "PointX").v, floatOf(ps, "PointY").v]
      o.triggerPoly = poly
      ctx.objects[id] = o

  # Doors.
  if root.hasField("Door List", GffList):
    for s in root["Door List", GffList]:
      let resref = lkStr(Lookup(inst: s), "TemplateResRef")
      let tmpl = loadTemplate(getResource, resref, "utd")
      let lk = Lookup(inst: s, tmpl: tmpl)
      let tag = lk.lkStr("Tag")
      let name = lk.lkLoc("LocName")
      let id = ctx.addObject(okDoor, tag, name, resref, areaId = areaId)
      var o = ctx.objects[id]
      o.posX = lkFloat(lk, "X")
      o.posY = lkFloat(lk, "Y")
      o.posZ = lkFloat(lk, "Z")
      o.facing = lkFloat(lk, "Bearing")
      o.doorOpen = lkInt(lk, "OpenState", 0) != 0
      o.locked = lkBool(lk, "Locked")
      o.keyRequired = lkBool(lk, "KeyRequired")
      o.keyTag = lkStr(lk, "KeyName")
      o.transitionTo = lkStr(lk, "LinkedTo")
      o.transitionFlags = lkInt(lk, "LinkedToFlags")
      o.onOpen = lkStr(lk, "OnOpen")
      o.onClosed = lkStr(lk, "OnClosed")
      o.onFailToOpen = lkStr(lk, "OnFailToOpen")
      o.onClick = lkStr(lk, "OnClick")
      o.onDamaged = lkStr(lk, "OnDamaged")
      o.onDeath = lkStr(lk, "OnDeath")
      o.onHeartbeat = lkStr(lk, "OnHeartbeat")
      o.onUserDefined = lkStr(lk, "OnUserDefined")
      ctx.objects[id] = o

  # Placeables.
  if root.hasField("Placeable List", GffList):
    for s in root["Placeable List", GffList]:
      let resref = lkStr(Lookup(inst: s), "TemplateResRef")
      let tmpl = loadTemplate(getResource, resref, "utp")
      let lk = Lookup(inst: s, tmpl: tmpl)
      let tag = lk.lkStr("Tag")
      let name = lk.lkLoc("LocName")
      let id = ctx.addObject(okPlaceable, tag, name, resref, areaId = areaId)
      var o = ctx.objects[id]
      o.posX = lkFloat(lk, "X")
      o.posY = lkFloat(lk, "Y")
      o.posZ = lkFloat(lk, "Z")
      o.facing = lkFloat(lk, "Bearing")
      o.locked = lkBool(lk, "Locked")
      o.keyRequired = lkBool(lk, "KeyRequired")
      o.keyTag = lkStr(lk, "KeyName")
      o.useable = lkBool(lk, "Useable", true)
      o.placeableType = lkInt(lk, "Type")
      o.appearance = lkInt(lk, "Appearance")
      o.onUsed = lkStr(lk, "OnUsed")
      o.onClick = lkStr(lk, "OnClick")
      o.onOpen = lkStr(lk, "OnOpen")
      o.onClosed = lkStr(lk, "OnClosed")
      o.onDamaged = lkStr(lk, "OnDamaged")
      o.onDeath = lkStr(lk, "OnDeath")
      o.onHeartbeat = lkStr(lk, "OnHeartbeat")
      o.onUserDefined = lkStr(lk, "OnUserDefined")
      ctx.objects[id] = o

  # Creatures.
  if root.hasField("Creature List", GffList):
    for s in root["Creature List", GffList]:
      let resref = lkStr(Lookup(inst: s), "TemplateResRef")
      let tmpl = loadTemplate(getResource, resref, "utc")
      let lk = Lookup(inst: s, tmpl: tmpl)
      let tag = lk.lkStr("Tag")
      var name = lkLoc(lk, "LocName")
      if name.len == 0: name = lk.lkLoc("FirstName")
      let id = ctx.addObject(okCreature, tag, name, resref, areaId = areaId)
      var o = ctx.objects[id]
      o.posX = lkFloat(lk, "XPosition", lkFloat(lk, "X"))
      o.posY = lkFloat(lk, "YPosition", lkFloat(lk, "Y"))
      o.posZ = lkFloat(lk, "ZPosition", lkFloat(lk, "Z"))
      let bearing = floatOf(lk.inst, "Bearing")
      if bearing.ok:
        o.facing = bearing.v
      else:
        o.facing = headingFrom(lkFloat(lk, "XOrientation"),
                               lkFloat(lk, "YOrientation"))
      o.onHeartbeat = lkStr(lk, "ScriptHeartbeat")
      o.onAttacked = lkStr(lk, "ScriptAttacked")
      o.onDamaged = lkStr(lk, "ScriptDamaged")
      o.onDeath = lkStr(lk, "ScriptDeath")
      o.onConversation = lkStr(lk, "Conversation")
      o.onSpawn = lkStr(lk, "ScriptSpawn")
      o.onUserDefined = lkStr(lk, "ScriptUserDefine")
      ctx.objects[id] = o
      applyCreatureSheet(ctx, rules, id, s, tmpl, getResource)

proc resolveTransitions*(ctx: EngineCtx) =
  ## Resolves each object's LinkedTo tag against the loaded world: flag 1
  ## links to a door, flag 2 to a waypoint (other flags search any object).
  for id, o in ctx.objects.mpairs:
    if o.transitionTo.len == 0: continue
    var target = 0'u32
    if ctx.tags.hasKey(o.transitionTo):
      let wantKind = case o.transitionFlags
        of 1: okDoor
        of 2: okWaypoint
        else: okInvalid
      for tid in ctx.tags[o.transitionTo]:
        if not ctx.objects.hasKey(tid): continue
        if wantKind == okInvalid or ctx.objects[tid].kind == wantKind:
          target = tid
          break
    o.transitionTarget = target

proc createObjectFromTemplate*(ctx: EngineCtx, rules: Rules, kind: ObjKind,
    resref: string, areaId: uint32, x, y, z, facing: float32,
    getResource: proc (resref, ext: string): Option[string],
    newTag = ""): uint32 =
  ## CreateObject support: builds one object from its template (no GIT
  ## instance) at an explicit area position. Supported kinds: creature,
  ## item, placeable, door, trigger, waypoint. Returns 0 when the kind is
  ## unsupported, the template is missing, or the area is invalid.
  if resref.len == 0 or getResource.isNil: return 0
  if areaId == 0 or not ctx.objects.hasKey(areaId) or
     ctx.objects[areaId].kind != okArea: return 0
  let rr = resref.toLowerAscii
  if kind == okItem:
    let data = getResource(rr, "uti")
    if data.isNone: return 0
    let id = createItemFromUti(ctx, data.get(), newTag)
    if id == 0: return 0
    if not moveToArea(ctx, id, areaId):
      discard destroyObject(ctx, id)
      return 0
    var o = ctx.objects[id]
    o.posX = x
    o.posY = y
    o.posZ = z
    o.facing = facing
    ctx.objects[id] = o
    return id
  let ext = case kind
    of okCreature: "utc"
    of okPlaceable: "utp"
    of okDoor: "utd"
    of okTrigger: "utt"
    of okWaypoint: "utw"
    else: return 0
  let data = getResource(rr, ext)
  if data.isNone: return 0
  var tmpl: GffStruct
  try:
    let root = readGffRoot(newStringStream(data.get()), lazyLoad = false)
    if root.isNil: return 0
    tmpl = root
  except CatchableError:
    return 0
  let lk = Lookup(inst: nil, tmpl: tmpl)
  var tag = lkStr(lk, "Tag")
  if newTag.len > 0: tag = newTag
  if tag.len == 0: tag = rr
  var name = case kind
    of okCreature:
      var n = lkLoc(lk, "LocName")
      if n.len == 0: n = lkLoc(lk, "FirstName")
      n
    of okWaypoint, okTrigger: lkLoc(lk, "LocalizedName")
    else: lkLoc(lk, "LocName")
  if name.len == 0: name = tag
  let id = ctx.addObject(kind, tag, name, rr, areaId = areaId)
  var o = ctx.objects[id]
  o.posX = x
  o.posY = y
  o.posZ = z
  o.facing = facing
  case kind
  of okCreature:
    o.onHeartbeat = lkStr(lk, "ScriptHeartbeat")
    o.onAttacked = lkStr(lk, "ScriptAttacked")
    o.onDamaged = lkStr(lk, "ScriptDamaged")
    o.onDeath = lkStr(lk, "ScriptDeath")
    o.onConversation = lkStr(lk, "Conversation")
    o.onSpawn = lkStr(lk, "ScriptSpawn")
    o.onUserDefined = lkStr(lk, "ScriptUserDefine")
    ctx.objects[id] = o
    applyCreatureSheet(ctx, rules, id, nil, tmpl, getResource)
    return id
  of okPlaceable:
    o.locked = lkBool(lk, "Locked")
    o.keyRequired = lkBool(lk, "KeyRequired")
    o.keyTag = lkStr(lk, "KeyName")
    o.useable = lkBool(lk, "Useable", true)
    o.placeableType = lkInt(lk, "Type")
    o.appearance = lkInt(lk, "Appearance")
    o.onUsed = lkStr(lk, "OnUsed")
    o.onClick = lkStr(lk, "OnClick")
    o.onOpen = lkStr(lk, "OnOpen")
    o.onClosed = lkStr(lk, "OnClosed")
    o.onDamaged = lkStr(lk, "OnDamaged")
    o.onDeath = lkStr(lk, "OnDeath")
    o.onHeartbeat = lkStr(lk, "OnHeartbeat")
    o.onUserDefined = lkStr(lk, "OnUserDefined")
  of okDoor:
    o.doorOpen = lkInt(lk, "OpenState") != 0
    o.locked = lkBool(lk, "Locked")
    o.keyRequired = lkBool(lk, "KeyRequired")
    o.keyTag = lkStr(lk, "KeyName")
    o.transitionTo = lkStr(lk, "LinkedTo")
    o.transitionFlags = lkInt(lk, "LinkedToFlags")
    o.onOpen = lkStr(lk, "OnOpen")
    o.onClosed = lkStr(lk, "OnClosed")
    o.onFailToOpen = lkStr(lk, "OnFailToOpen")
    o.onClick = lkStr(lk, "OnClick")
    o.onDamaged = lkStr(lk, "OnDamaged")
    o.onDeath = lkStr(lk, "OnDeath")
    o.onHeartbeat = lkStr(lk, "OnHeartbeat")
    o.onUserDefined = lkStr(lk, "OnUserDefined")
  of okTrigger:
    o.triggerType = lkInt(lk, "Type")
    o.transitionTo = lkStr(lk, "LinkedTo")
    o.transitionFlags = lkInt(lk, "LinkedToFlags")
    o.onEnter = lkStr(lk, "ScriptOnEnter")
    o.onExit = lkStr(lk, "ScriptOnExit")
    o.onHeartbeat = lkStr(lk, "ScriptHeartbeat")
    o.onClick = lkStr(lk, "OnClick")
    o.onUserDefined = lkStr(lk, "ScriptUserDefine")
    var poly: seq[array[2, float32]] = @[]
    if tmpl.hasField("Geometry", GffList):
      for ps in tmpl["Geometry", GffList]:
        poly.add [floatOf(ps, "PointX").v, floatOf(ps, "PointY").v]
    o.triggerPoly = poly
  of okWaypoint: discard
  else: discard
  ctx.objects[id] = o
  id
