import std/[unittest, os, streams, strutils]

import db_connector/db_sqlite
import neverwinter/tlk
import newnw/[layers, contentdb, importer]

const TesterMod = "../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod"

proc cleanupDb(path: string) =
  for suffix in ["", "-wal", "-shm"]:
    if fileExists(path & suffix): removeFile(path & suffix)

proc tempDir(tag: string): string =
  result = getTempDir() / ("newnw_import_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result): removeDir(result)
  createDir(result)

proc tempDb(tag: string): string =
  result = getTempDir() / ("newnw_import_" & tag & "_" &
                           $getCurrentProcessId() & ".sqlite")
  cleanupDb(result)

proc writeMiniTlk(path: string) =
  let t = newSingleTlk()
  t[StrRef(0)] = "Hello"
  t[StrRef(1)] = "World"
  let fs = openFileStream(path, fmWrite)
  writeTlk(fs, t)
  fs.close()

suite "importer":
  test "2DA + TLK import, re-import skip, change detection":
    let dir = tempDir("mini")
    let dbPath = tempDb("mini")
    createDir(dir)
    writeFile(dir / "mini.2da",
      "2DA V2.0\n\n   Label   Value\n\n0  foo     1\n1  bar     ****\n")
    writeMiniTlk(dir / "tiny.tlk")
    let db = openContentDb(dbPath)
    try:
      var s = newResStack()
      s.addLayer(dirLayer(dir, lkOverride, 0))
      s.finish()
      let rep = importStack(db, s)
      check rep.layersTotal == 1
      check rep.layersImported == 1
      check rep.layersSkipped == 0
      check rep.errors.len == 0
      check rep.resources == 2
      check rep.twodaSheets == 1
      check rep.twodaCells == 3
      check rep.tlkStrings == 2
      check db.getValue(sql"SELECT value FROM twoda_cells WHERE row_idx=0 AND col='Value'") == "1"
      check db.getValue(sql"SELECT count(*) FROM twoda_cells WHERE row_idx=1 AND col='Value'") == "0"
      check db.getValue(sql"SELECT count(*) FROM twoda_sheets WHERE default_value IS NULL") == "1"
      check db.getValue(sql"SELECT text FROM tlk_strings WHERE strref=1") == "World"
      check db.getValue(sql"SELECT count(*) FROM effective_resources WHERE session_id='default'") == "2"

      # unchanged layer → skipped, nothing re-imported
      let rep2 = importStack(db, s)
      check rep2.layersSkipped == 1
      check rep2.layersImported == 0
      check db.getValue(sql"SELECT count(*) FROM resources") == "2"

      # content change → layer signature changes → replaced
      writeFile(dir / "mini.2da",
        "2DA V2.0\n\n   Label   Value\n\n0  foo     7\n1  bar     ****\n")
      var s2 = newResStack()
      s2.addLayer(dirLayer(dir, lkOverride, 0))
      s2.finish()
      check s2.layers[0].signature != s.layers[0].signature
      let rep3 = importStack(db, s2)
      check rep3.layersImported == 1
      check rep3.resources == 2
      check db.getValue(sql"SELECT value FROM twoda_cells WHERE row_idx=0 AND col='Value'") == "7"
      check db.getValue(sql"SELECT count(*) FROM content_layers") == "1"
      check checkIntegrity(db) == "ok"
    finally:
      closeContentDb(db)
      cleanupDb(dbPath)
      removeDir(dir)

  test "PRC8_Tester module import (corpus fixture; skipped if absent)":
    if not fileExists(TesterMod):
      skip()
    else:
      let dbPath = tempDb("tester")
      let db = openContentDb(dbPath)
      try:
        var s = newResStack()
        s.addLayer(erfLayer(TesterMod, lkModule, 0))
        s.finish()
        let rep = importStack(db, s)
        check rep.layersImported == 1
        check rep.errors.len == 0
        check rep.resources == 292
        check rep.gffObjects == 188
        check db.getValue(sql"SELECT count(*) FROM utc") == "63"
        check db.getValue(sql"SELECT count(*) FROM uti") == "64"
        check db.getValue(sql"SELECT count(*) FROM area_are") == "16"
        check db.getValue(sql"SELECT count(*) FROM area_git") == "16"
        check db.getValue(sql"SELECT mod_name FROM module_ifo") == "PRC8 Tester"
        check db.getValue(sql"SELECT mod_custom_tlk FROM module_ifo") == "prc8_consortium"
        check db.getValue(sql"SELECT count(*) FROM utc WHERE tag <> ''") == "63"
        check db.getValue(sql"SELECT count(*) FROM area_are WHERE width > 0") == "16"
        check db.getValue(sql"SELECT json FROM gff_objects WHERE obj_kind='utc' LIMIT 1").startsWith("{")
        check checkIntegrity(db) == "ok"
      finally:
        closeContentDb(db)
        cleanupDb(dbPath)
