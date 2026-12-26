## Layered resman stack: base key/bif, haks, module, system ovr,
## user override, development dir — with per-layer signatures and dates.

import std/[os, streams, strutils, algorithm, times]

import neverwinter/[resman, resdir, resref, key, erf, checksums]

export resman, resref

const
  DefaultKeys* = @["nwn_base", "nwn_base_loc", "nwn_retail", "nwn_retail_loc"]

type
  LayerKind* = enum
    lkBase, lkHak, lkModule, lkSysOvr, lkOverride, lkDev

  Layer* = object
    id*: string
    kind*: LayerKind
    path*: string
    priority*: int
    signature*: string   # hex sha1 (content hash)
    sourceDate*: int64   # unix seconds of newest source file
    containers*: seq[ResContainer]  # stored low->high within the layer

  ResStack* = object
    rm*: ResMan
    layers*: seq[Layer]  # sorted high->low (query order)

proc layerKindLabel*(kind: LayerKind): string =
  case kind
  of lkBase: "base"
  of lkHak: "hak"
  of lkModule: "module"
  of lkSysOvr: "sysovr"
  of lkOverride: "override"
  of lkDev: "development"

proc priorityFor(kind: LayerKind, idx: int): int =
  ## High wins. Later haks beat earlier haks; system ovr dirs beat haks;
  ## user override beats system ovr; development beats everything.
  case kind
  of lkBase: 0
  of lkHak: 100 + idx
  of lkModule: 500
  of lkSysOvr: 600 + idx
  of lkOverride: 800 + idx
  of lkDev: 900 + idx

proc manifestSignature(parts: seq[string]): string =
  var sorted = parts
  sorted.sort()
  $secureHash(sorted.join("\n") & "\n")

proc baseDigest(root, language: string, keyFiles: seq[string]): tuple[sig: string, date: int64] =
  var parts: seq[string] = @[]
  var maxDate: int64 = 0
  for kf in keyFiles:
    let t = getLastModificationTime(kf).toUnix
    if t > maxDate: maxDate = t
    parts.add("key " & extractFilename(kf) & " " & $secureHashFile(kf))
  var bifDirs = @[root / "data"]
  let langData = root / "lang" / language / "data"
  if dirExists(langData): bifDirs.add(langData)
  for d in bifDirs:
    for pc in walkDir(d, relative = true):
      if pc.kind in {pcFile, pcLinkToFile} and
         pc.path.toLowerAscii.endsWith(".bif"):
        let full = d / pc.path
        let t = getLastModificationTime(full).toUnix
        if t > maxDate: maxDate = t
        parts.add("bif " & pc.path.toLowerAscii & " " &
                  $getFileSize(full) & " " & $t)
  result = (manifestSignature(parts), maxDate)

proc dirDigest(dir: string): tuple[sig: string, date: int64] =
  var parts: seq[string] = @[]
  var maxDate: int64 = 0
  for pc in walkDir(dir, relative = true):
    if pc.kind in {pcFile, pcLinkToFile}:
      let rr = tryNewResolvedResRef(pc.path)
      if rr.isNone: continue    # resman only indexes known resource types
      let full = dir / pc.path
      let t = getLastModificationTime(full).toUnix
      if t > maxDate: maxDate = t
      parts.add(pc.path.toLowerAscii & " " & $secureHashFile(full))
  result = (manifestSignature(parts), maxDate)

proc loadBaseLayer*(root: string, language = "en"): Layer =
  ## Key/bif base layer. Missing optional keys are skipped; at least one key
  ## file must load.
  let langRoot = root / "lang" / language
  var containers: seq[ResContainer] = @[]
  var keyFiles: seq[string] = @[]
  for k in DefaultKeys:
    var fn = ""
    for cand in [langRoot / "data" / (k & ".key"),
                 root / "data" / (k & ".key")]:
      if fileExists(cand):
        fn = cand
        break
    if fn.len == 0: continue
    let io = openFileStream(fn)
    let kt = readKeyTable(io, fn) do (bifName: string) -> Stream:
      let other = langRoot / "data" / extractFilename(bifName)
      let bifFn = if fileExists(other): other else: root / bifName
      result = openFileStream(bifFn)
    containers.add(kt)
    keyFiles.add(fn)
  if containers.len == 0:
    raise newException(IOError, "no key files found under " & root)
  let (sig, date) = baseDigest(root, language, keyFiles)
  Layer(id: "base:" & root, kind: lkBase, path: root, priority: 0,
        signature: sig, sourceDate: date, containers: containers)

proc erfLayer*(path: string, kind: LayerKind, idx = 0): Layer =
  ## Hak/erf/mod archive layer.
  if not fileExists(path):
    raise newException(IOError, "erf not found: " & path)
  let fs = openFileStream(path)
  let erf = fs.readErf(path)
  let prefix = if kind == lkModule: "module" elif kind == lkHak: "hak" else: "erf"
  Layer(id: prefix & ":" & extractFilename(path), kind: kind, path: path,
        priority: priorityFor(kind, idx),
        signature: $secureHashFile(path),
        sourceDate: getLastModificationTime(path).toUnix,
        containers: @[ResContainer(erf)])

proc dirLayer*(dir: string, kind: LayerKind, idx = 0): Layer =
  ## Directory layer (override/development/system ovr).
  if not dirExists(dir):
    raise newException(IOError, "directory not found: " & dir)
  let (sig, date) = dirDigest(dir)
  let prefix = case kind
    of lkSysOvr: "sysovr"
    of lkOverride: "override"
    of lkDev: "development"
    of lkHak: "dir"
    else: "dir"
  Layer(id: prefix & ":" & dir, kind: kind, path: dir,
        priority: priorityFor(kind, idx), signature: sig, sourceDate: date,
        containers: @[ResContainer(newResDir(dir))])

proc newResStack*(): ResStack =
  ResStack(rm: nil, layers: @[])

proc addLayer*(stack: var ResStack, layer: Layer) =
  stack.layers.add(layer)

proc finish*(stack: var ResStack) =
  ## Sort layers by priority (high->low) and build the resman so the highest
  ## priority layer is queried first.
  stack.layers.sort(proc (a, b: Layer): int =
    result = cmp(b.priority, a.priority)
    if result == 0: result = cmp(a.id, b.id))
  stack.rm = newResMan()
  if stack.layers.len == 0: return
  for i in countdown(stack.layers.high, 0):
    for c in stack.layers[i].containers:
      stack.rm.add(c)

proc buildDefaultStack*(
    root: string,
    language = "en",
    userDir = "",
    haks: seq[string] = @[],
    moduleFile = "",
    extraOverrideDirs: seq[string] = @[],
    loadSysOvr = true): ResStack =
  ## Default stack order: base < haks (listed order, later wins) < module <
  ## root/ovr < lang ovr < user override < extra override dirs < development.
  result.addLayer(loadBaseLayer(root, language))
  for i, h in haks:
    result.addLayer(erfLayer(h, lkHak, i))
  if moduleFile.len > 0:
    result.addLayer(erfLayer(moduleFile, lkModule, 0))
  if loadSysOvr:
    var idx = 0
    for d in [root / "ovr", root / "lang" / language / "data" / "ovr"]:
      if dirExists(d):
        result.addLayer(dirLayer(d, lkSysOvr, idx))
        inc idx
  if userDir.len > 0:
    if dirExists(userDir / "override"):
      result.addLayer(dirLayer(userDir / "override", lkOverride, 0))
  for i, d in extraOverrideDirs:
    if dirExists(d):
      result.addLayer(dirLayer(d, lkOverride, 1 + i))
  if userDir.len > 0 and dirExists(userDir / "development"):
    result.addLayer(dirLayer(userDir / "development", lkDev, 0))
  result.finish()

proc formatLayers*(stack: ResStack): string =
  ## Layers in query order (highest priority first).
  result = "layers:\n"
  for l in stack.layers:
    let sig = if l.signature.len >= 12: l.signature[0 ..< 12] else: l.signature
    result.add("  " & align($l.priority, 3) & " " & align(layerKindLabel(l.kind), 11) &
               " " & sig & " " & $l.sourceDate & " " & l.id & "\n")
