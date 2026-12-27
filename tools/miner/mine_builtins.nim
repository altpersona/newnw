## Builtin miner (M1.3): scan corpus .ncs files (dirs + erf/hak/mod
## archives) and rank engine ACTION calls by frequency, using nwscript.nss
## for command names.
##
## Build: nim c --hints:off -o:bin/mine_builtins tools/miner/mine_builtins.nim
## Run:   bin/mine_builtins --root data/base --scan ../prc \
##          --erf <prc8 haks...> --out reports/builtin-frequency.csv

import std/[os, streams, strutils, tables, sets, algorithm]

import newnw/[layers, ncs]
import neverwinter/[resman, resref, erf]
import neverwinter/nwscript/langspec

type
  CmdInfo = object
    calls: int
    scripts: int
    argcCounts: Table[int, int]
  ScanStats = object
    files: int
    failures: int
    calls: int

proc eachNcs(dir: string, cb: proc (path, project: string)) =
  proc walk(d, project: string) =
    for kind, path in walkDir(d):
      if kind == pcDir:
        let name = extractFilename(path)
        if name in [".git", ".nasher", "_original", "_removed"]: continue
        let proj = if project.len == 0: name else: project
        walk(path, proj)
      elif kind == pcFile and path.toLowerAscii.endsWith(".ncs"):
        cb(path, project)
  walk(dir, "")

proc accountProgram(prog: NcsProgram, project: string,
                    infos: var Table[int, CmdInfo],
                    cmdProjects: var Table[int, HashSet[string]],
                    stats: var ScanStats) =
  inc stats.files
  var seen = initHashSet[int]()
  for op in prog.ops:
    if op.op == EXECUTE_COMMAND:
      let id = int(op.command)
      inc stats.calls
      if not infos.hasKey(id):
        infos[id] = CmdInfo(argcCounts: initTable[int, int]())
      inc infos[id].calls
      let argc = int(op.commandParam)
      infos[id].argcCounts[argc] = infos[id].argcCounts.getOrDefault(argc) + 1
      if id notin seen:
        seen.incl id
        inc infos[id].scripts
      if project.len > 0:
        cmdProjects.mgetOrPut(id, initHashSet[string]()).incl project

proc scanNcsFile(path, project: string,
                 infos: var Table[int, CmdInfo],
                 cmdProjects: var Table[int, HashSet[string]],
                 stats: var ScanStats) =
  var prog: NcsProgram
  try:
    prog = loadNcsFile(path)
  except CatchableError:
    inc stats.failures
    return
  accountProgram(prog, project, infos, cmdProjects, stats)

proc scanErf(path: string, infos: var Table[int, CmdInfo],
             cmdProjects: var Table[int, HashSet[string]],
             stats: var ScanStats) =
  var erfObj: Erf
  try:
    let fs = openFileStream(path)
    erfObj = fs.readErf(path)
  except CatchableError as e:
    stderr.writeLine("erf open failed: " & path & ": " & e.msg)
    inc stats.failures
    return
  let project = "erf:" & extractFilename(path)
  var count = 0
  for rr in erfObj.contents:
    let resolved = rr.resolve()
    if resolved.isNone or resolved.get().resExt.toLowerAscii != "ncs": continue
    let r = erfObj[rr]
    if r.isNone: continue
    try:
      let prog = loadNcs(r.get().readAll())
      accountProgram(prog, project, infos, cmdProjects, stats)
      inc count
    except CatchableError:
      inc stats.failures
  echo "erf ", extractFilename(path), ": ", count, " ncs"

proc main() =
  var root = "data/base"
  var scans: seq[string] = @[]
  var erfs: seq[string] = @[]
  var outPath = "reports/builtin-frequency.csv"
  var i = 1
  while i <= paramCount():
    case paramStr(i)
    of "--root": inc i; root = paramStr(i)
    of "--scan": inc i; scans.add paramStr(i)
    of "--erf": inc i; erfs.add paramStr(i)
    of "--out": inc i; outPath = paramStr(i)
    else:
      stderr.writeLine("unknown arg: " & paramStr(i)); quit 2
    inc i
  if scans.len == 0 and erfs.len == 0: scans.add "../prc"

  let stack = buildDefaultStack(root)
  let rr = newResolvedResRef("nwscript.nss")
  if stack.rm[rr].isNone:
    stderr.writeLine("nwscript.nss not found under " & root); quit 1
  let spec = parseLanguageSpec(stack.rm[rr].get().readAll())
  echo "nwscript funcs: ", spec.funcs.len

  var infos = initTable[int, CmdInfo]()
  var cmdProjects = initTable[int, HashSet[string]]()
  var stats: ScanStats

  for scan in scans:
    if not dirExists(scan):
      stderr.writeLine("scan dir missing: " & scan); continue
    eachNcs(scan) do (path, project: string):
      scanNcsFile(path, project, infos, cmdProjects, stats)
  for e in erfs:
    if not fileExists(e):
      stderr.writeLine("erf missing: " & e); inc stats.failures; continue
    scanErf(e, infos, cmdProjects, stats)

  var rows: seq[(int, int)] = @[]
  for id, info in infos: rows.add((id, info.calls))
  rows.sort(proc (a, b: (int, int)): int =
    result = cmp(b[1], a[1])
    if result == 0: result = cmp(a[0], b[0]))

  var csv = "rank,command_id,name,arg_count,calls,scripts,projects\n"
  var rank = 0
  for (id, _) in rows:
    inc rank
    let info = infos[id]
    var bestArgc = -1
    var bestN = 0
    for argc, n in info.argcCounts:
      if n > bestN or (n == bestN and argc > bestArgc):
        bestArgc = argc; bestN = n
    let name = if id >= 0 and id <= spec.funcs.high: spec.funcs[id].name
               else: "(unknown)"
    let nproj = cmdProjects.getOrDefault(id).len
    csv.add $rank & "," & $id & "," & name & "," & $bestArgc & "," &
            $info.calls & "," & $info.scripts & "," & $nproj & "\n"

  createDir(outPath.parentDir)
  writeFile(outPath, csv)
  echo "files=", stats.files, " failures=", stats.failures,
       " calls=", stats.calls, " distinct=", infos.len
  echo "top:"
  let show = min(25, rows.len)
  for j in 0 ..< show:
    let id = rows[j][0]
    let name = if id <= spec.funcs.high: spec.funcs[id].name else: "(unknown)"
    echo "  ", j + 1, ". ", id, " ", name, " calls=", infos[id].calls,
         " scripts=", infos[id].scripts,
         " projects=", cmdProjects.getOrDefault(id).len
  echo "wrote ", outPath

main()
