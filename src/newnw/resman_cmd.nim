## resman command plumbing: build a resman stack and tally its contents.

import std/[tables, algorithm]

import neverwinter/[resman, resref, restype]
import newnw/layers

type ResmanStats* = object
  total*: int
  byExt*: Table[string, int]

proc buildResman*(root: string, language = "en",
                  extraDirs: seq[string] = @[],
                  extraErfs: seq[string] = @[],
                  loadOvr = true): ResMan =
  ## Convenience wrapper used by tests: builds the default layer stack.
  buildDefaultStack(root, language, "", haks = extraErfs,
    extraOverrideDirs = extraDirs, loadSysOvr = loadOvr).rm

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
