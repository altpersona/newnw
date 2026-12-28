## Oracle log normalization, annotations, and event diff (M1.4).

import std/[os, strutils, json, options, sequtils]

const NoiseSubstrs* = [
  "Module 2da cache fingerprint",
  "Starting to load 2da cache object",
  "Unable to load 2da cache object",
  "RunLookupLoop", "RunNextLoop", "MakeLookupLoop", "FileEnd for",
  "Loading module ", "Loading Module",
  "Loading NWN resources", "Loading Plugin", "Loading NWScript",
  "Deleting composite bonus list",
]

type
  Annotation* = object
    contains*: string
    side*: string   # "oracle", "newnw", "both"
    reason*: string

proc isHeaderLine(msg: string): bool =
  if msg.startsWith("Messages for:"): return true
  if msg.len > 0 and msg.allIt(it == '-'): return true
  let parts = msg.splitWhitespace()
  # e.g. "Sat Dec 26 19:06:04 2026"
  if parts.len == 5 and parts[0].len == 3 and parts[1].len == 3 and
     parts[3].contains(":"):
    return true

proc parseNwnxLine(line: string): Option[string] =
  ## Extracts the message from an NWNX_ServerLogRedirector line only.
  if not line.contains("[NWNX_ServerLogRedirector]"): return none(string)
  let marker = " (Server) "
  let idx = line.find(marker)
  if idx < 0: return none(string)
  result = some(line[idx + marker.len .. ^1].strip())

proc normalizeOracleLog*(text: string): seq[string] =
  ## Canonical event stream from an nwnxee container log (mirrors
  ## tools/oracle/normalize.py): NWNX redirector channel only, noise stripped,
  ## consecutive duplicates collapsed.
  for raw in text.splitLines():
    let m = parseNwnxLine(raw)
    if m.isNone: continue
    let msg = m.get()
    if msg.len == 0 or isHeaderLine(msg): continue
    var noise = false
    for n in NoiseSubstrs:
      if msg.contains(n): noise = true; break
    if noise: continue
    if result.len == 0 or result[^1] != msg:
      result.add msg

proc normalizeEvents*(events: seq[string]): seq[string] =
  ## Canonical event lines for the newnw side (same trim/skip rules as the
  ## oracle side): strip surrounding whitespace, drop empty lines.
  for e in events:
    let s = e.strip()
    if s.len > 0: result.add s

proc loadAnnotations*(path: string): seq[Annotation] =
  if path.len == 0 or not fileExists(path): return @[]
  for line in readFile(path).splitLines():
    let s = line.strip
    if s.len == 0 or s.startsWith("#"): continue
    let j = parseJson(s)
    var a = Annotation(side: "both")
    if j.hasKey("contains"): a.contains = j["contains"].getStr
    if j.hasKey("side"): a.side = j["side"].getStr
    if j.hasKey("reason"): a.reason = j["reason"].getStr
    if a.contains.len > 0: result.add a

proc filterAnnotated*(events: seq[string], side: string,
                      annotations: seq[Annotation]): seq[string] =
  ## Drops events matching annotations for this side ("both" matches all).
  result = @[]
  for e in events:
    var drop = false
    for a in annotations:
      if a.side != side and a.side != "both": continue
      if e.contains(a.contains): drop = true; break
    if not drop: result.add e

proc filterCovered*(events: seq[string], covered: seq[string]): seq[string] =
  ## Keeps events that match an entry in `covered` (exact match).
  for e in events:
    if e in covered: result.add e

proc diffEvents*(oracle, newnw: seq[string]): tuple[clean: bool, report: string] =
  ## Line diff (LCS) between normalized event streams.
  let n = oracle.len
  let m = newnw.len
  if n == 0 and m == 0: return (true, "")
  if n == m:
    var eq = true
    for i in 0 ..< n:
      if oracle[i] != newnw[i]: eq = false; break
    if eq: return (true, "")

  # LCS lengths
  var dp = newSeq[seq[int]](n + 1)
  for i in 0 .. n: dp[i] = newSeq[int](m + 1)
  for i in countdown(n - 1, 0):
    for j in countdown(m - 1, 0):
      if oracle[i] == newnw[j]: dp[i][j] = dp[i + 1][j + 1] + 1
      else: dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
  var rep = ""
  var i = 0
  var j = 0
  while i < n and j < m:
    if oracle[i] == newnw[j]:
      inc i; inc j
    elif dp[i + 1][j] >= dp[i][j + 1]:
      rep.add "- oracle: " & oracle[i] & "\n"
      inc i
    else:
      rep.add "+ newnw:  " & newnw[j] & "\n"
      inc j
  while i < n:
    rep.add "- oracle: " & oracle[i] & "\n"; inc i
  while j < m:
    rep.add "+ newnw:  " & newnw[j] & "\n"; inc j
  result = (false, rep)
