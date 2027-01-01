## newnw CLI entry point.

import std/[json, net, options, os, posix, strutils]

import newnw/layers
import newnw/resman_cmd
import newnw/[contentdb, importer, dbcli]
import newnw/[oracle, runner]
import newnw/[fixture, world, save, stats, rules]
import newnw/[accounts, cdkey, metrics, server, soak, worldserver]

const AppName = "newnw"
const AppVersion = "0.32.16"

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
  newnw fixture run --assertions <json> [--root data/base] [--hak-dir <dir>]
                    [--module <path>] [--entry <script>] [--two-da-db <path>]
                    [--oracle-log <path>] [--rounds N] [--jsonl]
  newnw bic import <file.bic> [--out <save.json>]
  newnw stats compare <observed.json> <reference.json>
                      [--annotations <jsonl>] [--side <name>]
                      [--damage-bucket N] [--round-bucket N]
  newnw account create <name> [--role player|dm|admin] [--db <path>]
  newnw account list [--db <path>]
  newnw account passwd <name> [--db <path>]
  newnw account set-role <name> <role> [--db <path>]
  newnw account ban <name> [--reason <text>] [--db <path>]
  newnw account unban <name> [--db <path>]
  newnw account delete <name> [--db <path>]
  newnw cdkey import <cdkey.ini> [--account <name>] [--db <path>]
  newnw cdkey list [--db <path>]
  newnw cdkey ban <public-key> [--reason <text>] [--db <path>]
  newnw cdkey unban <public-key> [--db <path>]
  newnw server [--db <path>] [--bind <addr>] [--port <port>] [--module <name>]
               [--root data/base] [--hak <path>]... [--module-file <path>]
               [--user-dir <dir>] [--speed <float>] [--metrics-file <path>]
               [--metrics-interval <sec>] [--log-file <path>] [--log-json]
  newnw soak --url <host:port> --client <account>:<password>[:slot]
             [--client ...] [--slot <name>] [--cycles N] [--duration-s <sec>]
             [--moves N] [--chats N] [--reconnect-every N] [--gap-ms N]
             [--timeout-ms N] [--no-create] [--progress]

  account create/passwd read the password from one stdin line.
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

proc runFixtureCmd(args: seq[string]): int =
  if args.len == 0 or args[0] != "run":
    stderr.writeLine("usage: newnw fixture run --assertions <json> ...")
    return 2
  var assertionsPath = ""
  var root = "data/base"
  var hakDir = defaultHakDir()
  var moduleOverride = ""
  var entryOverride = ""
  var twoDaDb = "data/db/prc8.sqlite"
  var oracleLog = ""
  var jsonl = false
  var rounds = 0
  var i = 1
  while i < args.len:
    case args[i]
    of "--rounds":
      inc i
      if i < args.len: rounds = parseInt(args[i])
      else: return 2
    of "--assertions":
      inc i
      if i < args.len: assertionsPath = args[i]
      else: return 2
    of "--root":
      inc i
      if i < args.len: root = args[i]
      else: return 2
    of "--hak-dir":
      inc i
      if i < args.len: hakDir = args[i]
      else: return 2
    of "--module":
      inc i
      if i < args.len: moduleOverride = args[i]
      else: return 2
    of "--entry":
      inc i
      if i < args.len: entryOverride = args[i]
      else: return 2
    of "--two-da-db":
      inc i
      if i < args.len: twoDaDb = args[i]
      else: return 2
    of "--oracle-log":
      inc i
      if i < args.len: oracleLog = args[i]
      else: return 2
    of "--jsonl": jsonl = true
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i
  if assertionsPath.len == 0:
    stderr.writeLine("--assertions is required")
    return 2
  if not fileExists(assertionsPath):
    stderr.writeLine("assertions not found: " & assertionsPath)
    return 1
  if not dirExists(root):
    stderr.writeLine("root not found: " & root)
    return 1
  var assertions: FixtureAssertions
  try:
    assertions = loadAssertions(assertionsPath)
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    return 1
  let moduleFile = if moduleOverride.len > 0: moduleOverride
                   else: assertions.moduleFile
  let entry = if entryOverride.len > 0: entryOverride
              else: assertions.entryScript
  if not fileExists(moduleFile):
    stderr.writeLine("module not found: " & moduleFile)
    return 1
  let haks = prc8HakPaths(hakDir)
  var missing: seq[string] = @[]
  for h in haks:
    if not fileExists(h): missing.add h
  if missing.len > 0:
    stderr.writeLine("missing PRC8 haks: " & missing.join(", "))
    return 1
  try:
    let run = runModuleFixture(root, haks, moduleFile, entry,
                               "PRC8 Tester", twoDaDb, rounds)
    if jsonl:
      stdout.write(eventsJsonl(run.events))
    else:
      for e in run.events: echo e
    if run.errors.len > 0:
      stderr.writeLine("fixture: stopped_at=", run.stoppedAt,
                       " errors=", run.errors.len)
      for e in run.errors:
        if e.len > 0: stderr.writeLine("  ", e)
    if oracleLog.len > 0:
      if not fileExists(oracleLog):
        stderr.writeLine("oracle log not found: " & oracleLog)
        return 1
      let oEv = filterCovered(normalizeOracleLog(readFile(oracleLog)),
                              assertions.coveredEvents)
      let nEv = filterCovered(normalizeEvents(run.events),
                              assertions.coveredEvents)
      echo "covered_events: oracle=", oEv.len, " newnw=", nEv.len
      let d = diffEvents(oEv, nEv)
      if d.clean:
        echo "status: clean"
        return 0
      else:
        echo "status: DIFF"
        stdout.write(d.report)
        return 1
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1

proc runBic(args: seq[string]): int =
  if args.len == 0 or args[0] != "import":
    stderr.writeLine("usage: newnw bic import <file.bic> [--out <save.json>]")
    return 2
  var path = ""
  var outPath = ""
  var i = 1
  while i < args.len:
    case args[i]
    of "--out":
      inc i
      if i < args.len: outPath = args[i]
      else: return 2
    else:
      if path.len == 0: path = args[i]
      else:
        stderr.writeLine("unknown argument: " & args[i])
        return 2
    inc i
  if path.len == 0 or not fileExists(path):
    stderr.writeLine("bic not found: " & path)
    return 1
  let w = newWorld(proc (name: string): Option[string] = none(string))
  let id = importBic(w, readFile(path))
  if id == 0:
    stderr.writeLine("newnw: not a readable BIC GFF: " & path)
    return 1
  let doc = saveWorld(w)
  if outPath.len > 0:
    writeFile(outPath, doc)
    echo "imported BIC as object 0x", toHex(id), " -> ", outPath
  else:
    echo doc
  result = 0

proc runStats(args: seq[string]): int =
  if args.len == 0 or args[0] != "compare":
    stderr.writeLine("usage: newnw stats compare <observed.json> " &
      "<reference.json> [--annotations <jsonl>] [--side <name>] " &
      "[--damage-bucket N] [--round-bucket N]")
    return 2
  var paths: seq[string] = @[]
  var annPath = ""
  var side = "newnw"
  var damageBucket = 1'i32
  var roundBucket = 1'i32
  var i = 1
  while i < args.len:
    case args[i]
    of "--annotations":
      if i + 1 >= args.len: return 2
      inc i
      annPath = args[i]
    of "--side":
      if i + 1 >= args.len: return 2
      inc i
      side = args[i]
    of "--damage-bucket":
      if i + 1 >= args.len: return 2
      inc i
      damageBucket = int32(parseInt(args[i]))
    of "--round-bucket":
      if i + 1 >= args.len: return 2
      inc i
      roundBucket = int32(parseInt(args[i]))
    else:
      if args[i].startsWith("--"):
        stderr.writeLine("unknown option: " & args[i])
        return 2
      paths.add args[i]
    inc i
  if paths.len != 2:
    stderr.writeLine("stats compare needs observed and reference JSON files")
    return 2
  try:
    let obs = summarize(parseStats(readFile(paths[0])),
                        damageBucket, roundBucket)
    let refS = summarize(parseStats(readFile(paths[1])),
                         damageBucket, roundBucket)
    let report = compareSummaries(obs, refS, loadTolerances(annPath), side)
    if report.report.len > 0: stdout.write(report.report)
    if report.clean:
      echo "status: clean"
      return 0
    else:
      echo "status: DIFF"
      return 1
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    return 1

# ---- M3.1 accounts, CD keys and server ----

const DefaultStateDb = "data/db/server-state.sqlite"

proc openStateDb(path: string; create: bool): Option[AccountStore] =
  if fileExists(path):
    return some(openAccountStore(path))
  if not create:
    stderr.writeLine("server-state DB not found: " & path)
    return none(AccountStore)
  let parent = path.parentDir
  if parent.len > 0 and not dirExists(parent): createDir(parent)
  some(openAccountStore(path))

proc readPasswordLine(): string =
  if not stdin.readLine(result): return ""
  while result.len > 0 and result[^1] in {'\r', '\n'}:
    result.setLen(result.len - 1)

proc runAccount(args: seq[string]): int =
  if args.len == 0:
    stderr.writeLine("usage: newnw account create|list|passwd|set-role|ban|" &
      "unban|delete ...")
    return 2
  let sub = args[0]
  var pos: seq[string] = @[]
  var dbPath = DefaultStateDb
  var role = "player"
  var reason = ""
  var i = 1
  while i < args.len:
    case args[i]
    of "--db":
      if i + 1 >= args.len: return 2
      inc i
      dbPath = args[i]
    of "--role":
      if i + 1 >= args.len: return 2
      inc i
      role = args[i]
    of "--reason":
      if i + 1 >= args.len: return 2
      inc i
      reason = args[i]
    else:
      if args[i].startsWith("--"):
        stderr.writeLine("unknown option: " & args[i])
        return 2
      pos.add args[i]
    inc i
  let create = sub == "create"
  let storeOpt = openStateDb(dbPath, create)
  if storeOpt.isNone: return 1
  let s = storeOpt.get
  defer: closeAccountStore(s)
  try:
    case sub
    of "create":
      if pos.len != 1: return 2
      let id = createAccount(s, pos[0], readPasswordLine(), role = role)
      echo "created ", pos[0].strip.toLowerAscii, " (id ", id, ", role ", role, ")"
    of "list":
      for a in listAccounts(s):
        echo a.id, "\t", a.name, "\t", a.displayName, "\t", a.role, "\t",
          (if a.banned: "banned" else: "active"), "\t", a.lastLoginAt
    of "passwd":
      if pos.len != 1: return 2
      if not setPassword(s, pos[0], readPasswordLine()):
        stderr.writeLine("account not found: " & pos[0])
        return 1
      echo "password updated: ", pos[0].strip.toLowerAscii
    of "set-role":
      if pos.len != 2: return 2
      if not setRole(s, pos[0], pos[1]):
        stderr.writeLine("account not found: " & pos[0])
        return 1
      echo "role set: ", pos[0].strip.toLowerAscii, " -> ", pos[1]
    of "ban":
      if pos.len != 1: return 2
      if not setBan(s, pos[0], true, reason):
        stderr.writeLine("account not found: " & pos[0])
        return 1
      echo "banned: ", pos[0].strip.toLowerAscii
    of "unban":
      if pos.len != 1: return 2
      if not setBan(s, pos[0], false):
        stderr.writeLine("account not found: " & pos[0])
        return 1
      echo "unbanned: ", pos[0].strip.toLowerAscii
    of "delete":
      if pos.len != 1: return 2
      if not deleteAccount(s, pos[0]):
        stderr.writeLine("account not found: " & pos[0])
        return 1
      echo "deleted: ", pos[0].strip.toLowerAscii
    else:
      stderr.writeLine("unknown account command: " & sub)
      return 2
  except ValueError as e:
    stderr.writeLine("newnw: ", e.msg)
    return 1
  0

proc runCdkey(args: seq[string]): int =
  if args.len == 0:
    stderr.writeLine("usage: newnw cdkey import|list|ban|unban ...")
    return 2
  let sub = args[0]
  var pos: seq[string] = @[]
  var dbPath = DefaultStateDb
  var account = ""
  var reason = ""
  var i = 1
  while i < args.len:
    case args[i]
    of "--db":
      if i + 1 >= args.len: return 2
      inc i
      dbPath = args[i]
    of "--account":
      if i + 1 >= args.len: return 2
      inc i
      account = args[i]
    of "--reason":
      if i + 1 >= args.len: return 2
      inc i
      reason = args[i]
    else:
      if args[i].startsWith("--"):
        stderr.writeLine("unknown option: " & args[i])
        return 2
      pos.add args[i]
    inc i
  let storeOpt = openStateDb(dbPath, false)
  if storeOpt.isNone: return 1
  let s = storeOpt.get
  defer: closeAccountStore(s)
  case sub
  of "import":
    if pos.len != 1: return 2
    var accountId = 0'i64
    if account.len > 0:
      let acc = s.findAccount(account)
      if acc.isNone:
        stderr.writeLine("account not found: " & account)
        return 1
      accountId = acc.get.id
    let cf = parseCdKeyIni(readFile(pos[0]))
    let sum = importCdKeyFile(s, cf, accountId)
    echo "imported=", sum.imported, " skipped=", sum.skipped,
      " relinked=", sum.relinked
    for w in cf.warnings: stderr.writeLine("warning: ", w)
  of "list":
    for id in listIdentities(s):
      echo id.publicKey, "\t", id.product, "\t", id.slot, "\t", id.accountId,
        "\t", (if id.enabled: "enabled" else: "disabled"), "\t", id.fingerprint
    for b in listKeyBans(s):
      echo "ban\t", b.publicKey, "\t", b.reason, "\t", b.bannedAt
  of "ban":
    if pos.len != 1: return 2
    banKey(s, pos[0], reason)
    echo "key banned: ", pos[0].toUpperAscii
  of "unban":
    if pos.len != 1: return 2
    if not unbanKey(s, pos[0]):
      stderr.writeLine("no key ban for: " & pos[0].toUpperAscii)
      return 1
    echo "key unbanned: ", pos[0].toUpperAscii
  else:
    stderr.writeLine("unknown cdkey command: " & sub)
    return 2
  0

var serverStop {.volatile.} = false

proc handleStopSignal(sig: cint) {.noconv.} =
  serverStop = true

proc runServer(args: seq[string]): int =
  var dbPath = DefaultStateDb
  var bindAddr = "127.0.0.1"
  var port = 27000'u16
  var moduleName = ""
  var root = "data/base"
  var userDir = ""
  var moduleFile = ""
  var haks: seq[string] = @[]
  var speed = 1.0'f32
  var metricsFile = ""
  var metricsInterval = 60.0
  var logFile = ""
  var logJson = false
  var i = 0
  while i < args.len:
    case args[i]
    of "--db":
      if i + 1 >= args.len: return 2
      inc i
      dbPath = args[i]
    of "--bind":
      if i + 1 >= args.len: return 2
      inc i
      bindAddr = args[i]
    of "--port":
      if i + 1 >= args.len: return 2
      inc i
      try: port = uint16(parseInt(args[i]))
      except ValueError:
        stderr.writeLine("bad port: " & args[i])
        return 2
    of "--module":
      if i + 1 >= args.len: return 2
      inc i
      moduleName = args[i]
    of "--root":
      if i + 1 >= args.len: return 2
      inc i
      root = args[i]
    of "--hak":
      if i + 1 >= args.len: return 2
      inc i
      haks.add args[i]
    of "--module-file":
      if i + 1 >= args.len: return 2
      inc i
      moduleFile = args[i]
    of "--user-dir":
      if i + 1 >= args.len: return 2
      inc i
      userDir = args[i]
    of "--speed":
      if i + 1 >= args.len: return 2
      inc i
      try: speed = float32(parseFloat(args[i]))
      except ValueError:
        stderr.writeLine("bad speed: " & args[i])
        return 2
    of "--metrics-file":
      if i + 1 >= args.len: return 2
      inc i
      metricsFile = args[i]
    of "--metrics-interval":
      if i + 1 >= args.len: return 2
      inc i
      try: metricsInterval = parseFloat(args[i])
      except ValueError:
        stderr.writeLine("bad metrics interval: " & args[i])
        return 2
      if metricsInterval < 0: metricsInterval = 0
    of "--log-file":
      if i + 1 >= args.len: return 2
      inc i
      logFile = args[i]
    of "--log-json":
      logJson = true
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i
  if speed <= 0: speed = 1.0'f32
  if not fileExists(dbPath):
    stderr.writeLine("server-state DB not found: " & dbPath)
    return 1
  if moduleFile.len > 0 and not fileExists(moduleFile):
    stderr.writeLine("module file not found: " & moduleFile)
    return 1
  var world: World
  let worldName = if moduleName.len > 0: moduleName else: "newnw"
  if dirExists(root):
    try:
      let stack = buildDefaultStack(root, userDir = userDir, haks = haks,
                                    moduleFile = moduleFile)
      let rules = newRulesFromResman(stack.rm)
      world = newWorld(scriptResolver(stack.rm), moduleName = worldName,
                       rules = rules)
      if moduleFile.len > 0 or moduleName.len > 0:
        discard loadModule(world, resourceResolver(stack.rm))
    except CatchableError as e:
      stderr.writeLine("world load failed: ", e.msg)
      return 1
  else:
    if moduleFile.len > 0 or moduleName.len > 0:
      stderr.writeLine("content root not found: " & root)
      return 1
    world = newWorld(proc (name: string): Option[string] = none(string),
                     moduleName = worldName)
  let store = openAccountStore(dbPath)
  var cfg = defaultServerConfig()
  cfg.moduleName = moduleName
  var gs = newGameServer(store, world, config = cfg)
  gs.simSpeed = speed
  let sock = openUdpServer(bindAddr, Port(port))
  let (host, boundPort) = sock.getLocalAddr()
  echo "newnw server listening on udp://", host, ":", boundPort, " module=",
    (if moduleName.len > 0: moduleName else: "(none)"), " areas=", world.host.ctx.areas.len
  var logF: File
  var haveLogFile = false
  if logFile.len > 0:
    let parent = logFile.parentDir
    if parent.len > 0 and not dirExists(parent): createDir(parent)
    try:
      logF = open(logFile, fmAppend)
      haveLogFile = true
    except CatchableError as e:
      stderr.writeLine("cannot open log file: ", e.msg)
      return 1
  var metricsFileReady = false
  if metricsFile.len > 0:
    let parent = metricsFile.parentDir
    if parent.len > 0 and not dirExists(parent): createDir(parent)
    try:
      var probe = open(metricsFile, fmAppend)
      probe.close()
      metricsFileReady = true
    except CatchableError as e:
      stderr.writeLine("cannot open metrics file: ", e.msg)
      return 1
  let writeLogLine = proc (line: string) =
    if haveLogFile:
      try:
        logF.writeLine(line)
        logF.flushFile()
      except CatchableError: discard
  gs.onEvent = proc (event: string; fields: JsonNode) =
    let line = eventLine(event, fields)
    writeLogLine(line)
    if logJson:
      stderr.writeLine(line)
    else:
      var detail = ""
      if fields != nil and fields.kind == JObject:
        detail = " " & $fields
      stderr.writeLine("newnw server: " & event & detail)
  let log = proc (msg: string) =
    if logJson:
      let line = eventLine("log", %*{"message": msg})
      writeLogLine(line)
      stderr.writeLine(line)
    else:
      stderr.writeLine("newnw server: ", msg)
  template emitMetrics() =
    let snap = gs.metricsSnapshot()
    let line = $snap
    if metricsFileReady:
      try:
        var f = open(metricsFile, fmAppend)
        f.writeLine(line)
        f.flushFile()
        f.close()
      except CatchableError as e:
        stderr.writeLine("metrics write error: ", e.msg)
    writeLogLine(line)
    if logJson: stderr.writeLine(line)
  serverStop = false
  discard posix.signal(SIGINT, handleStopSignal)
  discard posix.signal(SIGTERM, handleStopSignal)
  var lastMetricsMs = wallNowMs()
  emitMetrics()
  while not serverStop:
    discard pollWorldOnce(sock, gs, 20, log)
    if metricsInterval > 0 and
       wallNowMs() - lastMetricsMs >= int64(metricsInterval * 1000.0):
      lastMetricsMs = wallNowMs()
      emitMetrics()
  emitMetrics()
  if haveLogFile:
    try: logF.close()
    except CatchableError: discard
  sock.close()
  0

proc runSoakCmd(args: seq[string]): int =
  var url = ""
  var rawClients: seq[tuple[account, password, slot: string]] = @[]
  var slot = "hero"
  var cycles = 0
  var durationS = 0.0
  var moves = 2
  var chats = 2
  var reconnectEvery = 0
  var gapMs = 50
  var timeoutMs = 3000
  var createSlot = true
  var progressFlag = false
  var i = 0
  while i < args.len:
    case args[i]
    of "--url":
      if i + 1 >= args.len: return 2
      inc i
      url = args[i]
    of "--client":
      if i + 1 >= args.len: return 2
      inc i
      let spec = args[i]
      let c1 = spec.find(':')
      if c1 <= 0:
        stderr.writeLine("--client expects account:password[:slot]")
        return 2
      let account = spec[0 ..< c1]
      let rest = spec[c1 + 1 .. ^1]
      let c2 = rest.rfind(':')
      if c2 >= 0:
        rawClients.add (account, rest[0 ..< c2], rest[c2 + 1 .. ^1])
      else:
        rawClients.add (account, rest, "")
    of "--slot":
      if i + 1 >= args.len: return 2
      inc i
      slot = args[i]
    of "--cycles":
      if i + 1 >= args.len: return 2
      inc i
      try: cycles = parseInt(args[i])
      except ValueError:
        stderr.writeLine("bad cycles: " & args[i])
        return 2
    of "--duration-s":
      if i + 1 >= args.len: return 2
      inc i
      try: durationS = parseFloat(args[i])
      except ValueError:
        stderr.writeLine("bad duration: " & args[i])
        return 2
    of "--moves":
      if i + 1 >= args.len: return 2
      inc i
      try: moves = parseInt(args[i])
      except ValueError:
        stderr.writeLine("bad moves: " & args[i])
        return 2
    of "--chats":
      if i + 1 >= args.len: return 2
      inc i
      try: chats = parseInt(args[i])
      except ValueError:
        stderr.writeLine("bad chats: " & args[i])
        return 2
    of "--reconnect-every":
      if i + 1 >= args.len: return 2
      inc i
      try: reconnectEvery = parseInt(args[i])
      except ValueError:
        stderr.writeLine("bad reconnect-every: " & args[i])
        return 2
    of "--gap-ms":
      if i + 1 >= args.len: return 2
      inc i
      try: gapMs = parseInt(args[i])
      except ValueError:
        stderr.writeLine("bad gap-ms: " & args[i])
        return 2
    of "--timeout-ms":
      if i + 1 >= args.len: return 2
      inc i
      try: timeoutMs = parseInt(args[i])
      except ValueError:
        stderr.writeLine("bad timeout-ms: " & args[i])
        return 2
    of "--no-create":
      createSlot = false
    of "--progress":
      progressFlag = true
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i
  if url.len == 0 or rawClients.len == 0:
    stderr.writeLine("soak needs --url and at least one --client")
    return 2
  let cut = url.rfind(':')
  if cut <= 0:
    stderr.writeLine("bad --url (expect host:port): " & url)
    return 2
  let host = url[0 ..< cut]
  var portNum = 0
  try: portNum = parseInt(url[cut + 1 .. ^1])
  except ValueError:
    stderr.writeLine("bad port in --url: " & url)
    return 2
  var clients: seq[ClientSpec] = @[]
  for rc in rawClients:
    clients.add ClientSpec(account: rc.account, password: rc.password,
      slot: if rc.slot.len > 0: rc.slot else: slot)
  if cycles == 0 and durationS <= 0: cycles = 1
  let opts = SoakOptions(clients: clients, cycles: cycles,
    durationMs: int64(durationS * 1000.0), movesPerCycle: max(0, moves),
    chatsPerCycle: max(0, chats), reconnectEvery: max(0, reconnectEvery),
    gapMs: max(0, gapMs), timeoutMs: max(100, timeoutMs), createSlot: createSlot)
  var wires: seq[Wire] = @[]
  try:
    for k in 0 ..< clients.len:
      wires.add newUdpWire(host, Port(portNum))
  except CatchableError as e:
    stderr.writeLine("soak connect setup failed: ", e.msg)
    for w in wires:
      if w.close != nil: w.close()
    return 1
  var progress: proc (line: string) = nil
  if progressFlag:
    progress = proc (line: string) = stderr.writeLine(line)
  let report = runSoak(opts, wires, progress)
  echo $reportJson(report)
  if report.ok: 0 else: 1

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
  if args[0] == "fixture":
    return runFixtureCmd(args[1 .. ^1])
  if args[0] == "bic":
    return runBic(args[1 .. ^1])
  if args[0] == "stats":
    return runStats(args[1 .. ^1])
  if args[0] == "account":
    return runAccount(args[1 .. ^1])
  if args[0] == "cdkey":
    return runCdkey(args[1 .. ^1])
  if args[0] == "server":
    return runServer(args[1 .. ^1])
  if args[0] == "soak":
    return runSoakCmd(args[1 .. ^1])
  stderr.writeLine("unknown command; try --help")
  return 2

when isMainModule:
  quit(main())
