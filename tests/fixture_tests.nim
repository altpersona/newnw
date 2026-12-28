import std/[unittest, os, strutils]

import newnw/[fixture, oracle]

const AssertionsPath = "tests/corpus/PRC8_Tester/assertions.json"

suite "PRC8 fixture chain (local assets; skipped if absent)":
  test "OnModuleLoad chain runs real PRC8 script and emits covered event":
    if not fileExists(AssertionsPath) or not dirExists("data/base"):
      skip()
    else:
      let assertions = loadAssertions(AssertionsPath)
      if not fileExists(assertions.moduleFile):
        skip()
      else:
        let haks = prc8HakPaths()
        var missing = false
        for h in haks:
          if not fileExists(h): missing = true
        if missing:
          skip()
        else:
          let twoDb = if fileExists("data/db/prc8.sqlite"): "data/db/prc8.sqlite"
                      else: ""
          let run = runModuleFixture("data/base", haks, assertions.moduleFile,
            assertions.entryScript, "PRC8 Tester", twoDb)
          check assertions.coveredEvents.len > 0
          for ev in assertions.coveredEvents:
            check ev in run.events
          # Optional: oracle smoke log captured earlier on this host.
          if fileExists("/tmp/oracle_smoke.log"):
            let oEv = filterCovered(normalizeOracleLog(
              readFile("/tmp/oracle_smoke.log")), assertions.coveredEvents)
            let nEv = filterCovered(normalizeEvents(run.events),
              assertions.coveredEvents)
            check diffEvents(oEv, nEv).clean
