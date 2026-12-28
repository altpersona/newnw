## Fixture runner (M1.5): loads assertion metadata, builds the fixture module
## layer stack (base + PRC8 haks + module), runs its entry script chain through
## the script host, and exposes captured events for oracle diffing.

import std/[os, options, strutils, json]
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
    host.lookup2da = proc (sheet, col: string, row: int): string =
      db.getValue(sql"""
        SELECT c.value FROM effective_twoda_sheets ets
        JOIN twoda_cells c ON c.sheet_id = ets.sheet_id
        WHERE ets.session_id = 'default' AND ets.name = ?
          AND lower(c.col) = lower(?) AND c.row_idx = ?""",
        sheet.toLowerAscii, col, row)
  try:
    discard loadModule(world, resourceResolver(stack.rm))
    discard host.runEntry(entryScript, host.ctx.moduleId)
    for i in 0 ..< rounds: world.advance(RoundMs)
  finally:
    if haveDb: closeContentDb(db)
  FixtureRun(host: host, world: world, events: host.ctx.logs,
             errors: host.errors, stoppedAt: host.stoppedAt)
