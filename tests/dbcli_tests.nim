import std/[unittest, os]

import db_connector/db_sqlite
import newnw/[contentdb, dbcli]

proc cleanupDb(path: string) =
  for suffix in ["", "-wal", "-shm"]:
    if fileExists(path & suffix): removeFile(path & suffix)

proc tempDb(tag: string): string =
  result = getTempDir() / ("newnw_dbcli_" & tag & "_" &
                           $getCurrentProcessId() & ".sqlite")
  cleanupDb(result)

suite "dbcli":
  test "resolveLayerId by id, exact key, unique substring; missing raises":
    let p = tempDb("resolve")
    let db = openContentDb(p)
    try:
      let lid = db.insertID(sql"""
        INSERT INTO content_layers
          (layer_key, kind, path, priority, signature, source_date)
        VALUES ('base:data/base', 'base', '/tmp/base', 0, 'sig', 0)""")
      check resolveLayerId(db, "base:data/base") == lid
      check resolveLayerId(db, $lid) == lid
      check resolveLayerId(db, "base") == lid
      expect ValueError:
        discard resolveLayerId(db, "nope")
    finally:
      closeContentDb(db)
      cleanupDb(p)

  test "layerCounts and twodaText reconstruct cells with NULL as ****":
    let p = tempDb("twoda")
    let db = openContentDb(p)
    try:
      let lid = db.insertID(sql"""
        INSERT INTO content_layers
          (layer_key, kind, path, priority, signature, source_date)
        VALUES ('override:test', 'override', '/tmp/ovr', 800, 'sig', 0)""")
      let resId = db.insertID(sql"""
        INSERT INTO resources
          (layer_id, resref, res_type, ext, size, content_hash)
        VALUES (?, 'mini', 2017, '2da', 1, 'h')""", lid)
      let sid = db.insertID(sql"""
        INSERT INTO twoda_sheets
          (layer_id, resource_id, name, columns_json)
        VALUES (?, ?, 'mini', '["Label","Value"]')""", lid, resId)
      db.exec(sql"""
        INSERT INTO twoda_cells (sheet_id, row_idx, col, value)
        VALUES (?, 0, 'Label', 'foo')""", sid)
      db.exec(sql"""
        INSERT INTO twoda_cells (sheet_id, row_idx, col, value)
        VALUES (?, 0, 'Value', '1')""", sid)
      db.exec(sql"""
        INSERT INTO twoda_cells (sheet_id, row_idx, col, value)
        VALUES (?, 1, 'Label', 'bar')""", sid)
      db.exec(sql"""
        INSERT INTO session_layers (session_id, layer_id, enabled)
        VALUES ('default', ?, 1)""", lid)

      let c = layerCounts(db, lid)
      check c.resources == "1"
      check c.twodaSheets == "1"
      check c.twodaCells == "3"
      check c.gffObjects == "0"
      check c.tlkStrings == "0"

      let txt = twodaText(db, "default", "mini")
      check txt == "Label\tValue\n0\tfoo\t1\n1\tbar\t****\n"

      # disabling the layer removes it from the effective view
      db.exec(sql"""
        UPDATE session_layers SET enabled = 0
        WHERE session_id = 'default' AND layer_id = ?""", lid)
      expect ValueError:
        discard twodaText(db, "default", "mini")
    finally:
      closeContentDb(db)
      cleanupDb(p)
