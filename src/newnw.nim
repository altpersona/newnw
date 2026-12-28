## newnw CLI entry point.

import std/[os, strutils]

import newnw/layers
import newnw/resman_cmd
import newnw/[contentdb, importer, dbcli]
import newnw/[oracle, runner]

const AppName = "newnw"
const AppVersion = "0.10.0"

const Usage = """
newnw - Neverwinter Nights engine replacement (content pipeline)

Usage:
  newnw --version
  newnw --help
  newnw resman stats --root <dir> [--language <lang>] [--userdir <dir>]
                     [--hak <file>[,<file>...]] [--module <file>]
                     [--dirs <dir>[,<dir>...]] [--erfs <file>[,<file>...]]
                     [--no-sysovr]
  newnw import --root <dir> [--db <path>] [--force|--rebuild] [--language <lang>]
               [--userdir <dir>] [--hak <file>[,<file>...]] [--module <file>]
               [--dirs <dir>[,<dir>...]] [--erfs <file>[,<file>...]]
               [--no-sysovr]
  newnw query [--db <path>] "<sql>"
  newnw db info [--db <path>]
  newnw layers list [--db <path>]
  newnw layers show <id|key> [--db <path>]
  newnw layers enable|disable <id|key> [--session <id>] [--db <path>]
  newnw dump twoda <sheet> [--session <id>] [--db <path>]
  newnw dump tlk <strref> [--language <lang>] [--db <path>]
  newnw dump gff <resref> [--kind <kind>] [--session <id>] [--db <path>]
  newnw script run <file.ncs> [--jsonl] [--module-name N] [--module-tag T]
                  [--area-name N] [--area-tag T]
  newnw verify --ncs <file.ncs> --oracle-log <path> [--annotations <path>]
               [--module-name N] [--module-tag T] [--area-name N] [--area-tag T]
"""

proc usage() =
  echo Usage.strip()

proc takeOption(args: seq[string], i: var int): string =
  if i + 1 < args.len:
    inc i
    return args[i]
  return ""

proc addCsv(dest: var seq[string], value: string) =
  if value.len > 0:
    for item in value.split(","):
      if item.len > 0:
        dest.add item

proc runResmanStats(args: seq[string]): int =
  var root = ""
  var language = "en"
  var userDir = ""
  var moduleFile = ""
  var haks: seq[string] = @[]
  var extraDirs: seq[string] = @[]
  var loadSysOvr = true

  var i = 0
  while i < args.len:
    case args[i]
    of "--root": root = takeOption(args, i)
    of "--language": language = takeOption(args, i)
    of "--userdir": userDir = takeOption(args, i)
    of "--module": moduleFile = takeOption(args, i)
    of "--hak": addCsv(haks, takeOption(args, i))
    of "--erfs": addCsv(haks, takeOption(args, i))
    of "--dirs": addCsv(extraDirs, takeOption(args, i))
    of "--no-sysovr": loadSysOvr = false
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i

  if root.len == 0:
    if getEnv("NWN_ROOT").len > 0:
      root = getEnv("NWN_ROOT")
    else:
      stderr.writeLine("--root is required (or set NWN_ROOT)")
      return 2

  try:
    let stack = buildDefaultStack(root, language, userDir, haks,
      moduleFile, extraDirs, loadSysOvr)
    echo "root: ", root
    stdout.write(formatLayers(stack))
    stdout.write(formatStats(collectStats(stack.rm)))
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1

proc runImport(args: seq[string]): int =
  var root = ""
  var language = "en"
  var userDir = ""
  var moduleFile = ""
  var dbPath = "data/db/content.sqlite"
  var haks: seq[string] = @[]
  var extraDirs: seq[string] = @[]
  var loadSysOvr = true
  var force = false

  var i = 0
  while i < args.len:
    case args[i]
    of "--root": root = takeOption(args, i)
    of "--db": dbPath = takeOption(args, i)
    of "--language": language = takeOption(args, i)
    of "--userdir": userDir = takeOption(args, i)
    of "--module": moduleFile = takeOption(args, i)
    of "--hak": addCsv(haks, takeOption(args, i))
    of "--erfs": addCsv(haks, takeOption(args, i))
    of "--dirs": addCsv(extraDirs, takeOption(args, i))
    of "--no-sysovr": loadSysOvr = false
    of "--force", "--rebuild": force = true
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i

  if root.len == 0:
    if getEnv("NWN_ROOT").len > 0:
      root = getEnv("NWN_ROOT")
    else:
      stderr.writeLine("--root is required (or set NWN_ROOT)")
      return 2
  let dbDir = dbPath.parentDir
  if dbDir.len > 0: createDir(dbDir)

  try:
    let stack = buildDefaultStack(root, language, userDir, haks,
      moduleFile, extraDirs, loadSysOvr)
    let db = openContentDb(dbPath)
    try:
      let rep = importStack(db, stack, language, force)
      echo "import: layers total=", rep.layersTotal,
           " imported=", rep.layersImported,
           " skipped=", rep.layersSkipped
      echo "resources=", rep.resources,
           " gff_objects=", rep.gffObjects,
           " twoda_sheets=", rep.twodaSheets,
           " twoda_cells=", rep.twodaCells,
           " tlk_strings=", rep.tlkStrings,
           " errors=", rep.errors.len
      for e in rep.errors:
        stderr.writeLine("  error: ", e)
      result = if rep.errors.len == 0: 0 else: 1
    finally:
      closeContentDb(db)
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1

proc parseRunOpts(args: seq[string], positional: var seq[string],
                  moduleName, moduleTag, areaName, areaTag: var string,
                  jsonl: var bool): bool =
  var i = 0
  while i < args.len:
    case args[i]
    of "--jsonl": jsonl = true
    of "--module-name":
      inc i
      if i < args.len: moduleName = args[i]
      else: return false
    of "--module-tag":
      inc i
      if i < args.len: moduleTag = args[i]
      else: return false
    of "--area-name":
      inc i
      if i < args.len: areaName = args[i]
      else: return false
    of "--area-tag":
      inc i
      if i < args.len: areaTag = args[i]
      else: return false
    else:
      if args[i].startsWith("--"): return false
      positional.add args[i]
    inc i
  true

proc runScript(args: seq[string]): int =
  if args.len == 0 or args[0] != "run":
    stderr.writeLine("usage: newnw script run <file.ncs> [--jsonl] ...")
    return 2
  var pos: seq[string] = @[]
  var moduleName = "Module"
  var moduleTag = "module"
  var areaName = "Area"
  var areaTag = "area"
  var jsonl = false
  if not parseRunOpts(args[1 .. ^1], pos, moduleName, moduleTag, areaName,
                      areaTag, jsonl) or pos.len != 1:
    stderr.writeLine("usage: newnw script run <file.ncs> [--jsonl] ...")
    return 2
  try:
    let r = runNcsFile(pos[0], moduleTag, moduleName, "module",
                       areaTag, areaName, "area")
    if jsonl:
      stdout.write(eventsJsonl(r.events))
    else:
      for e in r.events: echo e
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1

proc runVerify(args: seq[string]): int =
  var pos: seq[string] = @[]
  var moduleName = "Module"
  var moduleTag = "module"
  var areaName = "Area"
  var areaTag = "area"
  var jsonl = false
  var ncsPath = ""
  var oracleLog = ""
  var annotationsPath = ""
  var i = 0
  while i < args.len:
    case args[i]
    of "--ncs":
      inc i
      if i < args.len: ncsPath = args[i]
      else: return 2
    of "--oracle-log":
      inc i
      if i < args.len: oracleLog = args[i]
      else: return 2
    of "--annotations":
      inc i
      if i < args.len: annotationsPath = args[i]
      else: return 2
    of "--module-name":
      inc i
      if i < args.len: moduleName = args[i]
      else: return 2
    of "--module-tag":
      inc i
      if i < args.len: moduleTag = args[i]
      else: return 2
    of "--area-name":
      inc i
      if i < args.len: areaName = args[i]
      else: return 2
    of "--area-tag":
      inc i
      if i < args.len: areaTag = args[i]
      else: return 2
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i
  if ncsPath.len == 0 or oracleLog.len == 0:
    stderr.writeLine("usage: newnw verify --ncs <file.ncs> --oracle-log <path> [--annotations <path>]")
    return 2
  if not fileExists(ncsPath):
    stderr.writeLine("ncs not found: " & ncsPath); return 1
  if not fileExists(oracleLog):
    stderr.writeLine("oracle log not found: " & oracleLog); return 1
  try:
    let anns = loadAnnotations(annotationsPath)
    var oEv = filterAnnotated(normalizeOracleLog(readFile(oracleLog)), "oracle", anns)
    let r = runNcsFile(ncsPath, moduleTag, moduleName, "module",
                       areaTag, areaName, "area")
    var nEv = filterAnnotated(normalizeEvents(r.events), "newnw", anns)
    echo "oracle_events=", oEv.len, " newnw_events=", nEv.len
    let d = diffEvents(oEv, nEv)
    if d.clean:
      echo "status: clean"
      return 0
    else:
      echo "status: DIFF"
      stdout.write(d.report)
      return 1
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    return 1

proc main(): int =
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["-h", "--help"]:
    usage()
    return 0
  if args[0] in ["-v", "--version"]:
    echo AppName & " " & AppVersion
    return 0
  if args[0] == "resman" and args.len >= 2 and args[1] == "stats":
    return runResmanStats(args[2 .. ^1])
  if args[0] == "import":
    return runImport(args[1 .. ^1])
  if args[0] == "query":
    return runQuery(args[1 .. ^1])
  if args[0] == "db" and args.len >= 2 and args[1] == "info":
    return runDbInfo(args[2 .. ^1])
  if args[0] == "layers":
    return runLayers(args[1 .. ^1])
  if args[0] == "dump":
    return runDump(args[1 .. ^1])
  if args[0] == "script":
    return runScript(args[1 .. ^1])
  if args[0] == "verify":
    return runVerify(args[1 .. ^1])
  stderr.writeLine("unknown command; try --help")
  return 2

when isMainModule:
  quit(main())
