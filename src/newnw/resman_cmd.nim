## resman command plumbing: build a resman stack from a root directory and
## tally its contents.

import std/[tables, algorithm]

import neverwinter/[game, resman, resref, restype]

type ResmanStats* = object
  total*: int
  byExt*: Table[string, int]

proc buildResman*(root: string, language = "en",
                  extraDirs: seq[string] = @[],
                  extraErfs: seq[string] = @[],
                  loadOvr = true): ResMan =
  ## Builds the default resman stack for a root directory (key+bif, language
  ## ovr, root ovr, plus optional extra layers).
  newDefaultResMan(root, "", language, cacheSize = 0,
    loadKeys = true, loadOvr = loadOvr,
    additionalErfs = extraErfs, additionalDirs = extraDirs)

proc collectStats*(rm: ResMan): ResmanStats =
  ## Tally every resolved resource by file extension.
  for rr in rm.contents:
    inc result.total
    let res = rr.resolve()
    let ext = if res.isSome: res.get().resExt else: "?" & $rr.resType
    result.byExt[ext] = result.byExt.getOrDefault(ext) + 1

proc formatStats*(stats: ResmanStats): string =
  ## Human-readable, deterministic report (sorted by count desc, then ext).
  result = "total: " & $stats.total & "\n"
  var rows = newSeqOfCap[(string, int)](stats.byExt.len)
  for ext, n in stats.byExt:
    rows.add((ext, n))
  rows.sort(proc (a, b: (string, int)): int =
    result = cmp(b[1], a[1])
    if result == 0: result = cmp(a[0], b[0]))
  result.add "by extension:\n"
  for (ext, n) in rows:
    result.add "  " & ext & " " & $n & "\n"

proc formatContainers*(rm: ResMan): string =
  result = "containers:\n"
  for c in rm.containers:
    result.add "  " & $c & "\n"
