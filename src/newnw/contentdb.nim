## SQLite content database: schema v0, open/init/version check.
## Derived artifact: schema changes rebuild by re-import (no migrations).

import std/options

import db_connector/db_sqlite

const ContentSchemaVersion* = 1

const SchemaStatements* = [
  """CREATE TABLE IF NOT EXISTS meta (
       key TEXT PRIMARY KEY,
       value TEXT NOT NULL
     )""",
  """CREATE TABLE IF NOT EXISTS content_layers (
       id INTEGER PRIMARY KEY AUTOINCREMENT,
       layer_key TEXT NOT NULL UNIQUE,
       kind TEXT NOT NULL CHECK (kind IN
         ('base','hak','module','sysovr','override','development')),
       path TEXT NOT NULL,
       priority INTEGER NOT NULL,
       signature TEXT NOT NULL,
       source_date INTEGER NOT NULL DEFAULT 0,
       enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
       imported_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
     )""",
  """CREATE TABLE IF NOT EXISTS resources (
       id INTEGER PRIMARY KEY AUTOINCREMENT,
       layer_id INTEGER NOT NULL REFERENCES content_layers(id) ON DELETE CASCADE,
       resref TEXT NOT NULL,
       res_type INTEGER NOT NULL,
       ext TEXT NOT NULL,
       size INTEGER NOT NULL,
       content_hash TEXT NOT NULL,
       UNIQUE (layer_id, resref, res_type)
     )""",
  """CREATE INDEX IF NOT EXISTS idx_resources_lookup
       ON resources (resref, res_type, layer_id)""",
  """CREATE TABLE IF NOT EXISTS gff_objects (
       id INTEGER PRIMARY KEY AUTOINCREMENT,
       resource_id INTEGER NOT NULL UNIQUE
         REFERENCES resources(id) ON DELETE CASCADE,
       layer_id INTEGER NOT NULL
         REFERENCES content_layers(id) ON DELETE CASCADE,
       resref TEXT NOT NULL,
       obj_kind TEXT NOT NULL,
       json TEXT NOT NULL
     )""",
  """CREATE INDEX IF NOT EXISTS idx_gff_objects_kind
       ON gff_objects (obj_kind, resref)""",
  # Typed core object tables (columns grow in M0.4 as importers validate
  # fields; json in gff_objects is the lossless source).
  """CREATE TABLE IF NOT EXISTS module_ifo (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE,
       mod_name TEXT,
       mod_custom_tlk TEXT,
       expansion_pack INTEGER,
       mod_version INTEGER
     )""",
  """CREATE TABLE IF NOT EXISTS area_are (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE,
       resref TEXT,
       tag TEXT,
       tileset TEXT,
       width INTEGER,
       height INTEGER,
       no_rest INTEGER
     )""",
  """CREATE TABLE IF NOT EXISTS area_git (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE,
       creature_count INTEGER NOT NULL DEFAULT 0,
       door_count INTEGER NOT NULL DEFAULT 0,
       encounter_count INTEGER NOT NULL DEFAULT 0,
       placeable_count INTEGER NOT NULL DEFAULT 0,
       sound_count INTEGER NOT NULL DEFAULT 0,
       store_count INTEGER NOT NULL DEFAULT 0,
       trigger_count INTEGER NOT NULL DEFAULT 0,
       waypoint_count INTEGER NOT NULL DEFAULT 0
     )""",
  """CREATE TABLE IF NOT EXISTS utc (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE,
       tag TEXT,
       template_resref TEXT,
       conversation TEXT,
       challenge_rating REAL,
       current_hit_points INTEGER,
       hit_points INTEGER,
       faction_id INTEGER,
       appearance_type INTEGER,
       plot INTEGER
     )""",
  """CREATE TABLE IF NOT EXISTS uti (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE,
       tag TEXT,
       template_resref TEXT,
       base_item INTEGER,
       plot INTEGER,
       stack_size INTEGER
     )""",
  """CREATE TABLE IF NOT EXISTS utp (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE,
       tag TEXT,
       template_resref TEXT,
       conversation TEXT,
       hp INTEGER,
       has_inventory INTEGER,
       plot INTEGER
     )""",
  """CREATE TABLE IF NOT EXISTS utd (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS utm (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS ute (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS uts (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS utw (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS dlg (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS jrl (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS fac (
       object_id INTEGER PRIMARY KEY
         REFERENCES gff_objects(id) ON DELETE CASCADE
     )""",
  """CREATE TABLE IF NOT EXISTS twoda_sheets (
       id INTEGER PRIMARY KEY AUTOINCREMENT,
       layer_id INTEGER NOT NULL
         REFERENCES content_layers(id) ON DELETE CASCADE,
       resource_id INTEGER NOT NULL UNIQUE
         REFERENCES resources(id) ON DELETE CASCADE,
       name TEXT NOT NULL,
       columns_json TEXT NOT NULL,
       default_value TEXT,
       UNIQUE (layer_id, name)
     )""",
  """CREATE TABLE IF NOT EXISTS twoda_cells (
       sheet_id INTEGER NOT NULL
         REFERENCES twoda_sheets(id) ON DELETE CASCADE,
       row_idx INTEGER NOT NULL,
       col TEXT NOT NULL,
       value TEXT,
       PRIMARY KEY (sheet_id, row_idx, col)
     )""",
  """CREATE INDEX IF NOT EXISTS idx_twoda_cells_lookup
       ON twoda_cells (sheet_id, col, row_idx)""",
  """CREATE TABLE IF NOT EXISTS tlk_strings (
       id INTEGER PRIMARY KEY AUTOINCREMENT,
       layer_id INTEGER NOT NULL
         REFERENCES content_layers(id) ON DELETE CASCADE,
       language TEXT NOT NULL DEFAULT 'en',
       strref INTEGER NOT NULL,
       text TEXT NOT NULL,
       UNIQUE (layer_id, language, strref)
     )""",
  """CREATE INDEX IF NOT EXISTS idx_tlk_strings_strref
       ON tlk_strings (strref, layer_id)""",
  """CREATE TABLE IF NOT EXISTS session_layers (
       session_id TEXT NOT NULL DEFAULT 'default',
       layer_id INTEGER NOT NULL
         REFERENCES content_layers(id) ON DELETE CASCADE,
       enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
       PRIMARY KEY (session_id, layer_id)
     )""",
  # Session views: effective resource per (session, resref, res_type) is the
  # enabled layer with the highest priority.
  """CREATE VIEW IF NOT EXISTS effective_resources AS
     SELECT session_id, resref, res_type, layer_id, resource_id, ext,
            content_hash, source_priority
     FROM (
       SELECT sl.session_id AS session_id,
              r.resref AS resref, r.res_type AS res_type,
              r.layer_id AS layer_id, r.id AS resource_id,
              r.ext AS ext, r.content_hash AS content_hash,
              cl.priority AS source_priority,
              ROW_NUMBER() OVER (
                PARTITION BY sl.session_id, r.resref, r.res_type
                ORDER BY cl.priority DESC, r.id DESC
              ) AS rn
       FROM session_layers sl
       JOIN content_layers cl ON cl.id = sl.layer_id AND cl.enabled = 1
       JOIN resources r ON r.layer_id = cl.id
       WHERE sl.enabled = 1
     ) WHERE rn = 1""",
  """CREATE VIEW IF NOT EXISTS effective_twoda_sheets AS
     SELECT er.session_id AS session_id,
            s.id AS sheet_id, s.name AS name,
            s.layer_id AS layer_id, s.columns_json AS columns_json
     FROM effective_resources er
     JOIN twoda_sheets s ON s.resource_id = er.resource_id""",
  """CREATE VIEW IF NOT EXISTS v_classes AS
     SELECT ets.session_id AS session_id,
            c.row_idx AS class_id,
            MAX(CASE WHEN c.col = 'Label' THEN c.value END) AS label,
            MAX(CASE WHEN c.col = 'Name' THEN c.value END) AS name,
            MAX(CASE WHEN c.col = 'HitDie'
                     THEN CAST(c.value AS INTEGER) END) AS hit_die,
            MAX(CASE WHEN c.col = 'AttackBonusTable'
                     THEN c.value END) AS attack_bonus_table,
            ets.layer_id AS source_layer
     FROM effective_twoda_sheets ets
     JOIN twoda_cells c ON c.sheet_id = ets.sheet_id
     WHERE ets.name = 'classes'
     GROUP BY ets.session_id, ets.layer_id, c.row_idx""",
  """CREATE VIEW IF NOT EXISTS v_classes_bab AS
     SELECT vc.session_id AS session_id,
            vc.class_id AS class_id,
            vc.label AS label,
            vc.hit_die AS hit_die,
            ab.row_idx + 1 AS level,
            CAST(ab.value AS INTEGER) AS bab
     FROM v_classes vc
     JOIN effective_twoda_sheets ats
       ON ats.session_id = vc.session_id
      AND ats.name = lower(vc.attack_bonus_table)
     JOIN twoda_cells ab
       ON ab.sheet_id = ats.sheet_id
      AND ab.col = 'BAB'
     WHERE ab.value IS NOT NULL AND ab.value <> '****'""",
]

proc configureDb*(db: DbConn) =
  discard db.getValue(sql"PRAGMA journal_mode = WAL")
  db.exec(sql"PRAGMA foreign_keys = ON")

proc tableExists(db: DbConn, name: string): bool =
  db.getValue(sql"""
    SELECT count(*) FROM sqlite_master
    WHERE type = 'table' AND name = ?""", name) == "1"

proc metaGet(db: DbConn, key: string): Option[string] =
  let val = db.getValue(sql"SELECT value FROM meta WHERE key = ?", key)
  if val.len == 0: none(string) else: some(val)

proc initContentDb*(db: DbConn) =
  ## Create schema v0 tables/views and stamp schema_version.
  configureDb(db)
  for stmt in SchemaStatements:
    db.exec(sql(stmt))
  db.exec(sql"""
    INSERT OR REPLACE INTO meta (key, value)
    VALUES ('schema_version', ?)""", $ContentSchemaVersion)
  db.exec(sql"""
    INSERT OR REPLACE INTO meta (key, value)
    VALUES ('generator', 'newnw')""")

proc openContentDb*(path: string): DbConn =
  ## Open (or initialize) a content DB. A schema version mismatch fails
  ## loudly: the content DB is derived, so rebuild by re-import.
  result = open(path, "", "", "")
  configureDb(result)
  if not tableExists(result, "meta"):
    initContentDb(result)
    return
  let v = metaGet(result, "schema_version")
  if v.isNone:
    initContentDb(result)
    return
  if v.get != $ContentSchemaVersion:
    close(result)
    raise newException(ValueError,
      "content DB schema version " & v.get & " != expected " &
      $ContentSchemaVersion & " (derived DB: rebuild by re-import)")

proc closeContentDb*(db: DbConn) =
  close(db)

proc checkIntegrity*(db: DbConn): string =
  db.getValue(sql"PRAGMA integrity_check")

proc contentSchemaVersion*(db: DbConn): string =
  let v = metaGet(db, "schema_version")
  if v.isNone: "" else: v.get
