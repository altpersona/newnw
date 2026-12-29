## Fixture runner (M1.5): loads assertion metadata, builds the fixture module
## layer stack (base + PRC8 haks + module), runs its entry script chain through
## the script host, and exposes captured events for oracle diffing.

import std/[os, options, strutils, json, tables]
import db_connector/db_sqlite

import neverwinter/[resman, resref]
import newnw/[layers, contentdb, host, natives, rules, world]

const Prc8HakNames* = [
  "prc8_2das", "prc8_scripts", "prc8_nsb", "prc8_spells",
  "prc8_epicspells", "prc8_psionics", "prc8_race", "prc8_textures",
  "prc8_misc", "prc8_craft2das",
]

type
  FixtureAssertions* = object
    fixture*: string
    moduleFile*: string
    entryScript*: string
    coveredEvents*: seq[string]
    notes*: string

  FixtureRun* = object
    host*: ScriptHost
    world*: World
    events*: seq[string]
    errors*: seq[string]
    stoppedAt*: string

proc defaultHakDir*(): string =
  let env = getEnv("NWN_HOME")
  if env.len > 0: return env / "hak"
  expandTilde("~/.local/share/Neverwinter Nights/hak")

proc prc8HakPaths*(hakDir = defaultHakDir()): seq[string] =
  for n in Prc8HakNames:
    result.add hakDir / (n & ".hak")

proc loadAssertions*(path: string): FixtureAssertions =
  let j = parseJson(readFile(path))
  result.fixture = j["fixture"].getStr
  result.moduleFile = j["module_file"].getStr
  result.entryScript = j["entry_script"].getStr
  for e in j["covered_events"]:
    result.coveredEvents.add e.getStr
  if j.hasKey("notes"): result.notes = j["notes"].getStr

proc scriptResolver*(rm: ResMan): proc (name: string): Option[string] =
  result = proc (name: string): Option[string] =
    let rrOpt = tryNewResolvedResRef(name & ".ncs")
    if rrOpt.isNone: return none(string)
    let res = rm[rrOpt.get()]
    if res.isNone: return none(string)
    result = some(res.get().readAll())

proc runModuleFixture*(root: string, haks: seq[string], moduleFile,
                       entryScript: string, moduleName = "PRC8 Tester",
                       twoDaDb = "", rounds = 0): FixtureRun =
  ## Loads the module (module.ifo + areas) into a world, runs the entry
  ## script chain on the module, then advances `rounds` whole rounds.
  let stack = buildDefaultStack(root, language = "en", userDir = "",
                                haks = haks, moduleFile = moduleFile)
  let resolver = scriptResolver(stack.rm)
  let world = newWorld(resolver, moduleName = moduleName,
                       rules = newRulesFromResman(stack.rm))
  let host = world.host
  var db: DbConn
  var haveDb = false
  if twoDaDb.len > 0 and fileExists(twoDaDb):
    db = openContentDb(twoDaDb)
    haveDb = true
    # The effective_twoda_sheets view recomputes the full effective-resource
    # window per query (~0.1 s), too slow for script 2DA lookups. Resolve
    # each sheet's effective sheet_id once and cache cells.
    var sheetIds = initTable[string, int64]()
    var cellCache = initTable[string, string]()
    host.lookup2da = proc (sheet, col: string, row: int): string =
      let sn = sheet.toLowerAscii
      var sid: int64
      if sheetIds.hasKey(sn):
        sid = sheetIds[sn]
      else:
        sid = -1
        for r in db.getAllRows(sql"""
            SELECT s.id FROM session_layers sl
            JOIN content_layers cl ON cl.id = sl.layer_id AND cl.enabled = 1
            JOIN twoda_sheets s ON s.layer_id = sl.layer_id
            WHERE sl.session_id = 'default' AND sl.enabled = 1
              AND s.name = ?
            ORDER BY cl.priority DESC, s.layer_id DESC LIMIT 1""", sn):
          sid = parseBiggestInt(r[0])
        sheetIds[sn] = sid
      if sid < 0: return ""
      let ck = sn & "\x1f" & col.toLowerAscii & "\x1f" & $row
      if cellCache.hasKey(ck): return cellCache[ck]
      let val = db.getValue(sql"""
        SELECT value FROM twoda_cells
        WHERE sheet_id = ? AND row_idx = ? AND lower(col) = lower(?)""",
        sid, row, col)
      cellCache[ck] = val
      val
  try:
    discard loadModule(world, resourceResolver(stack.rm))
    discard host.runEntry(entryScript, host.ctx.moduleId)
    for i in 0 ..< rounds: world.advance(RoundMs)
  finally:
    if haveDb: closeContentDb(db)
  FixtureRun(host: host, world: world, events: host.ctx.logs,
             errors: host.errors, stoppedAt: host.stoppedAt)
