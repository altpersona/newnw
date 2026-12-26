import std/[unittest, os]

import db_connector/db_sqlite
import newnw/contentdb

const
  Rt2da = 2017
  RtIfo = 2014
  RtUtc = 2027

proc cleanupDb(path: string) =
  for suffix in ["", "-wal", "-shm"]:
    if fileExists(path & suffix): removeFile(path & suffix)

proc tempDbPath(tag: string): string =
  result = getTempDir() / ("newnw_contentdb_" & tag & "_" &
                           $getCurrentProcessId() & ".sqlite")
  cleanupDb(result)

proc insertLayer(db: DbConn, key, kind: string, priority: int): int64 =
  db.insertID(sql"""
    INSERT INTO content_layers
      (layer_key, kind, path, priority, signature, source_date)
    VALUES (?, ?, ?, ?, ?, ?)""",
    key, kind, "/tmp/" & key, priority, "sig-" & key, 0)

proc insertTwoda(db: DbConn, layer: int64, resref, name: string,
                 columnsJson: string): tuple[resId, sheetId: int64] =
  let resId = db.insertID(sql"""
    INSERT INTO resources
      (layer_id, resref, res_type, ext, size, content_hash)
    VALUES (?, ?, ?, ?, ?, ?)""",
    layer, resref, Rt2da, "2da", 100, "hash-" & resref)
  let sheetId = db.insertID(sql"""
    INSERT INTO twoda_sheets
      (layer_id, resource_id, name, columns_json) VALUES (?, ?, ?, ?)""",
    layer, resId, name, columnsJson)
  result = (resId, sheetId)

proc addCell(db: DbConn, sheet: int64, row: int, col, value: string) =
  db.exec(sql"""
    INSERT INTO twoda_cells (sheet_id, row_idx, col, value)
    VALUES (?, ?, ?, ?)""", sheet, row, col, value)

suite "content DB":
  test "init creates schema v0, version meta, integrity ok":
    let p = tempDbPath("init")
    let db = openContentDb(p)
    try:
      check db.getValue(sql"SELECT value FROM meta WHERE key = 'schema_version'") == "1"
      check checkIntegrity(db) == "ok"
      check db.contentSchemaVersion == "1"
      var names: seq[string] = @[]
      for row in db.getAllRows(sql"SELECT name FROM sqlite_master WHERE type = 'table'"):
        names.add row[0]
      for t in ["meta", "content_layers", "resources", "gff_objects",
                "module_ifo", "area_are", "area_git", "utc", "uti", "utp",
                "utd", "utm", "ute", "uts", "utw", "dlg", "jrl", "fac",
                "twoda_sheets", "twoda_cells", "tlk_strings", "session_layers"]:
        check t in names
    finally:
      closeContentDb(db)
      cleanupDb(p)

  test "2DA views: classes -> attack bonus progression":
    let p = tempDbPath("2da")
    let db = openContentDb(p)
    try:
      let lid = insertLayer(db, "base:test", "base", 0)
      let cls = insertTwoda(db, lid, "classes", "classes",
        """["Label","HitDie","AttackBonusTable"]""")
      addCell(db, cls.sheetId, 0, "Label", "Barbarian")
      addCell(db, cls.sheetId, 0, "HitDie", "12")
      addCell(db, cls.sheetId, 0, "AttackBonusTable", "CLS_ATK_1")
      addCell(db, cls.sheetId, 1, "Label", "Bard")
      addCell(db, cls.sheetId, 1, "HitDie", "6")
      addCell(db, cls.sheetId, 1, "AttackBonusTable", "CLS_ATK_2")

      let atk = insertTwoda(db, lid, "cls_atk_1", "cls_atk_1", """["BAB"]""")
      for item in [(0, "1"), (1, "2"), (2, "3")]:
        addCell(db, atk.sheetId, item[0], "BAB", item[1])

      db.exec(sql"""
        INSERT INTO session_layers (session_id, layer_id, enabled)
        VALUES ('default', ?, 1)""", lid)

      let rows = db.getAllRows(sql"""
        SELECT class_id, label, hit_die, level, bab
        FROM v_classes_bab
        WHERE label = 'Barbarian'
        ORDER BY level""")
      check rows.len == 3
      check rows[0][1] == "Barbarian"
      check rows[0][2] == "12"
      check rows[0][3] == "1"
      check rows[0][4] == "1"
      check rows[2][3] == "3"
      check rows[2][4] == "3"

      let classes = db.getAllRows(sql"""
        SELECT label, hit_die, attack_bonus_table
        FROM v_classes ORDER BY class_id""")
      check classes.len == 2
      check classes[1][0] == "Bard"
    finally:
      closeContentDb(db)
      cleanupDb(p)

  test "layer priority and session toggles drive effective view":
    let p = tempDbPath("priority")
    let db = openContentDb(p)
    try:
      let base = insertLayer(db, "base:test", "base", 0)
      let cls = insertTwoda(db, base, "classes", "classes",
        """["Label","HitDie","AttackBonusTable"]""")
      addCell(db, cls.sheetId, 0, "Label", "BaseClass")
      addCell(db, cls.sheetId, 0, "HitDie", "8")
      addCell(db, cls.sheetId, 0, "AttackBonusTable", "CLS_ATK_1")
      let atk = insertTwoda(db, base, "cls_atk_1", "cls_atk_1", """["BAB"]""")
      addCell(db, atk.sheetId, 0, "BAB", "1")

      let ovr = insertLayer(db, "override:user", "override", 800)
      let cls2 = insertTwoda(db, ovr, "classes", "classes",
        """["Label","HitDie","AttackBonusTable"]""")
      addCell(db, cls2.sheetId, 0, "Label", "OverrideClass")
      addCell(db, cls2.sheetId, 0, "HitDie", "10")
      addCell(db, cls2.sheetId, 0, "AttackBonusTable", "CLS_ATK_1")

      db.exec(sql"INSERT INTO session_layers VALUES ('default', ?, 1)", base)
      db.exec(sql"INSERT INTO session_layers VALUES ('default', ?, 1)", ovr)

      var label = db.getValue(sql"SELECT label FROM v_classes WHERE class_id = 0")
      check label == "OverrideClass"

      db.exec(sql"""
        UPDATE session_layers SET enabled = 0
        WHERE session_id = 'default' AND layer_id = ?""", ovr)
      label = db.getValue(sql"SELECT label FROM v_classes WHERE class_id = 0")
      check label == "BaseClass"
    finally:
      closeContentDb(db)
      cleanupDb(p)

  test "schema version mismatch fails loudly":
    let p = tempDbPath("version")
    let db = openContentDb(p)
    db.exec(sql"UPDATE meta SET value = '999' WHERE key = 'schema_version'")
    closeContentDb(db)
    defer: cleanupDb(p)
    expect ValueError:
      discard openContentDb(p)

  test "GFF typed tables, TLK strings, and cascade deletes":
    let p = tempDbPath("gff")
    let db = openContentDb(p)
    try:
      let lid = insertLayer(db, "base:test", "base", 0)
      let utcRes = db.insertID(sql"""
        INSERT INTO resources (layer_id, resref, res_type, ext, size, content_hash)
        VALUES (?, ?, ?, ?, ?, ?)""", lid, "guard01", RtUtc, "utc", 10, "h1")
      let obj = db.insertID(sql"""
        INSERT INTO gff_objects (resource_id, layer_id, resref, obj_kind, json)
        VALUES (?, ?, ?, ?, ?)""", utcRes, lid, "guard01", "utc", "{}")
      db.exec(sql"""
        INSERT INTO utc
          (object_id, tag, template_resref, conversation, challenge_rating,
           current_hit_points, hit_points, faction_id, appearance_type, plot)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
        obj, "GUARD_01", "guard01", "guardconv", "2.5", 20, 20, 1, 5, 0)
      let ifoRes = db.insertID(sql"""
        INSERT INTO resources (layer_id, resref, res_type, ext, size, content_hash)
        VALUES (?, ?, ?, ?, ?, ?)""", lid, "module", RtIfo, "ifo", 10, "h2")
      let ifoObj = db.insertID(sql"""
        INSERT INTO gff_objects (resource_id, layer_id, resref, obj_kind, json)
        VALUES (?, ?, ?, ?, ?)""", ifoRes, lid, "module", "ifo", "{}")
      db.exec(sql"""
        INSERT INTO module_ifo
          (object_id, mod_name, mod_custom_tlk, expansion_pack, mod_version)
        VALUES (?, ?, ?, ?, ?)""", ifoObj, "PRC8 Tester", "prc8_consortium", 3, 3)

      let row = db.getAllRows(sql"""
        SELECT u.tag, u.challenge_rating, g.resref
        FROM utc u JOIN gff_objects g ON g.id = u.object_id""")
      check row.len == 1
      check row[0][0] == "GUARD_01"
      check row[0][1] == "2.5"
      check row[0][2] == "guard01"
      check db.getValue(sql"SELECT mod_name FROM module_ifo") == "PRC8 Tester"

      db.exec(sql"""
        INSERT INTO tlk_strings (layer_id, language, strref, text)
        VALUES (?, 'en', ?, ?)""", lid, 5213, "Barbarian")
      check db.getValue(sql"SELECT text FROM tlk_strings WHERE strref = 5213") == "Barbarian"

      db.exec(sql"DELETE FROM content_layers WHERE id = ?", lid)
      check db.getValue(sql"SELECT count(*) FROM resources") == "0"
      check db.getValue(sql"SELECT count(*) FROM gff_objects") == "0"
      check db.getValue(sql"SELECT count(*) FROM utc") == "0"
      check db.getValue(sql"SELECT count(*) FROM tlk_strings") == "0"
      check checkIntegrity(db) == "ok"
    finally:
      closeContentDb(db)
      cleanupDb(p)
