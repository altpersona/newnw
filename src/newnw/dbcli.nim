## CLI surface for content DB inspection: query, db info, layers, dump.

import std/[os, strutils, tables, json]

import db_connector/db_sqlite
import newnw/contentdb

const DefaultDb* = "data/db/content.sqlite"

proc optDb(args: seq[string], dbPath: var string): seq[string] =
  var i = 0
  while i < args.len:
    if args[i] == "--db" and i + 1 < args.len:
      dbPath = args[i + 1]
      inc i
    elif args[i] == "--session" and i + 1 < args.len:
      result.add("--session=" & args[i + 1])
      inc i
    else:
      result.add args[i]
    inc i

proc requireDb(path: string): bool =
  if not fileExists(path):
    stderr.writeLine("newnw: db not found: " & path)
    return false
  true

proc resolveLayerId*(db: DbConn, refStr: string): int64 =
  ## Resolves a numeric id, exact layer_key, or unique layer_key substring.
  if refStr.len == 0:
    raise newException(ValueError, "layer id/key required")
  try:
    let id = parseBiggestInt(refStr)
    let v = db.getValue(sql"SELECT id FROM content_layers WHERE id = ?", id)
    if v.len > 0: return id.int64
  except ValueError:
    discard
  let exact = db.getValue(sql"""
    SELECT id FROM content_layers WHERE layer_key = ?""", refStr)
  if exact.len > 0: return exact.parseBiggestInt
  let rows = db.getAllRows(sql"""
    SELECT id, layer_key FROM content_layers
    WHERE layer_key LIKE ?""", "%" & refStr & "%")
  if rows.len == 1: return rows[0][0].parseBiggestInt
  raise newException(ValueError,
    (if rows.len == 0: "layer not found: " else: "ambiguous layer ref: ") & refStr)

proc layerCounts*(db: DbConn, lid: int64): tuple[resources, gffObjects,
    twodaSheets, twodaCells, tlkStrings: string] =
  result.resources = db.getValue(
    sql"SELECT count(*) FROM resources WHERE layer_id = ?", lid)
  result.gffObjects = db.getValue(
    sql"SELECT count(*) FROM gff_objects WHERE layer_id = ?", lid)
  result.twodaSheets = db.getValue(
    sql"SELECT count(*) FROM twoda_sheets WHERE layer_id = ?", lid)
  result.twodaCells = db.getValue(sql"""
    SELECT count(*) FROM twoda_cells c
    JOIN twoda_sheets s ON s.id = c.sheet_id WHERE s.layer_id = ?""", lid)
  result.tlkStrings = db.getValue(
    sql"SELECT count(*) FROM tlk_strings WHERE layer_id = ?", lid)

proc runQuery*(args: seq[string]): int =
  var dbPath = DefaultDb
  var sqlText = ""
  let pos = optDb(args, dbPath)
  for p in pos:
    if p.startsWith("--session="): continue
    if sqlText.len == 0: sqlText = p
    else:
      stderr.writeLine("usage: newnw query [--db path] \"<sql>\"")
      return 2
  if sqlText.len == 0:
    stderr.writeLine("usage: newnw query [--db path] \"<sql>\"")
    return 2
  if not requireDb(dbPath): return 1
  let db = openContentDb(dbPath)
  try:
    let low = sqlText.strip().toLowerAscii
    if low.startsWith("select") or low.startsWith("with") or
       low.startsWith("pragma") or low.startsWith("explain"):
      let rows = db.getAllRows(sql(sqlText))
      for row in rows:
        var line = ""
        for i, v in row:
          if i > 0: line.add("\t")
          line.add(v)
        echo line
    else:
      let n = db.execAffectedRows(sql(sqlText))
      echo n, " rows affected"
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1
  finally:
    closeContentDb(db)

proc runDbInfo*(args: seq[string]): int =
  var dbPath = DefaultDb
  discard optDb(args, dbPath)
  if not requireDb(dbPath): return 1
  let db = openContentDb(dbPath)
  try:
    echo "db: ", dbPath
    echo "schema_version: ", db.contentSchemaVersion
    echo "integrity: ", checkIntegrity(db)
    for t in ["content_layers", "resources", "gff_objects", "twoda_sheets",
              "twoda_cells", "tlk_strings", "session_layers"]:
      echo t, ": ", db.getValue(sql("SELECT count(*) FROM " & t))
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1
  finally:
    closeContentDb(db)

proc runLayers*(args: seq[string]): int =
  if args.len == 0:
    stderr.writeLine("usage: newnw layers list|show|enable|disable ... [--db path] [--session id]")
    return 2
  let action = args[0]
  var dbPath = DefaultDb
  var session = "default"
  var pos: seq[string] = @[]
  let rest = optDb(args[1 .. ^1], dbPath)
  for p in rest:
    if p.startsWith("--session="): session = p["--session=".len .. ^1]
    else: pos.add p
  if not requireDb(dbPath): return 2
  let db = openContentDb(dbPath)
  try:
    case action
    of "list":
      let rows = db.getAllRows(sql"""
        SELECT id, layer_key, kind, priority, substr(signature, 1, 12),
               source_date, enabled
        FROM content_layers ORDER BY priority DESC, id""")
      for r in rows:
        echo r.join("\t")
    of "show":
      if pos.len == 0:
        stderr.writeLine("usage: newnw layers show <id|key> [--db path]")
        return 2
      let lid = resolveLayerId(db, pos[0])
      let r = db.getAllRows(sql"""
        SELECT layer_key, kind, priority, signature, source_date, enabled
        FROM content_layers WHERE id = ?""", lid)
      echo "layer: ", r[0][0]
      echo "id: ", lid
      echo "kind: ", r[0][1]
      echo "priority: ", r[0][2]
      echo "signature: ", r[0][3]
      echo "source_date: ", r[0][4]
      echo "enabled: ", r[0][5]
      let c = layerCounts(db, lid)
      echo "resources: ", c.resources
      echo "gff_objects: ", c.gffObjects
      echo "twoda_sheets: ", c.twodaSheets
      echo "twoda_cells: ", c.twodaCells
      echo "tlk_strings: ", c.tlkStrings
    of "enable", "disable":
      if pos.len == 0:
        stderr.writeLine("usage: newnw layers enable|disable <id|key> [--session id] [--db path]")
        return 2
      let lid = resolveLayerId(db, pos[0])
      let en = if action == "enable": 1 else: 0
      db.exec(sql"""
        INSERT INTO session_layers (session_id, layer_id, enabled)
        VALUES (?, ?, ?)
        ON CONFLICT(session_id, layer_id)
        DO UPDATE SET enabled = excluded.enabled""", session, lid, en)
      echo "session ", session, " layer ", lid, " enabled=", en
    else:
      stderr.writeLine("unknown layers action: " & action)
      return 2
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1
  finally:
    closeContentDb(db)

proc twodaText*(db: DbConn, session, sheetName: string): string =
  ## Reconstructs an effective 2DA sheet as tab-separated text (NULL = ****).
  let name = sheetName.toLowerAscii
  let colsJson = db.getValue(sql"""
    SELECT columns_json FROM effective_twoda_sheets
    WHERE session_id = ? AND name = ?""", session, name)
  if colsJson.len == 0:
    raise newException(ValueError, "2DA not found in session: " & name)
  var cols: seq[string] = @[]
  for c in parseJson(colsJson):
    cols.add c.getStr
  let rows = db.getAllRows(sql"""
    SELECT c.row_idx, c.col, c.value
    FROM effective_twoda_sheets ets
    JOIN twoda_cells c ON c.sheet_id = ets.sheet_id
    WHERE ets.session_id = ? AND ets.name = ?""", session, name)
  var cells = initTable[int, Table[string, string]]()
  var maxRow = -1
  for r in rows:
    let idx = r[0].parseInt
    if idx > maxRow: maxRow = idx
    if r[2].len > 0:
      if not cells.hasKey(idx): cells[idx] = initTable[string, string]()
      cells[idx][r[1]] = r[2]
  result = cols.join("\t") & "\n"
  for idx in 0 .. maxRow:
    var line = $idx
    for c in cols:
      line.add("\t")
      if cells.hasKey(idx) and cells[idx].hasKey(c) and cells[idx][c].len > 0:
        line.add cells[idx][c]
      else:
        line.add "****"
    result.add line & "\n"

proc runDump*(args: seq[string]): int =
  if args.len == 0:
    stderr.writeLine("usage: newnw dump twoda|tlk|gff ... [--db path]")
    return 2
  let kind = args[0]
  var dbPath = DefaultDb
  var session = "default"
  var objKind = ""
  var language = "en"
  var pos: seq[string] = @[]
  var i = 1
  while i < args.len:
    case args[i]
    of "--db":
      if i + 1 < args.len: dbPath = args[i + 1]; inc i
    of "--session":
      if i + 1 < args.len: session = args[i + 1]; inc i
    of "--kind":
      if i + 1 < args.len: objKind = args[i + 1]; inc i
    of "--language":
      if i + 1 < args.len: language = args[i + 1]; inc i
    else:
      pos.add args[i]
    inc i
  if pos.len == 0:
    stderr.writeLine("usage: newnw dump twoda <sheet> | dump tlk <strref> | dump gff <resref> [--kind k]")
    return 2
  if not requireDb(dbPath): return 1
  let db = openContentDb(dbPath)
  try:
    case kind
    of "twoda":
      stdout.write(twodaText(db, session, pos[0]))
    of "tlk":
      let strref = pos[0].parseBiggestInt
      let text = db.getValue(sql"""
        SELECT t.text FROM tlk_strings t
        JOIN content_layers cl ON cl.id = t.layer_id
        WHERE t.strref = ? AND t.language = ?
        ORDER BY cl.priority DESC LIMIT 1""", strref, language)
      if text.len == 0:
        stderr.writeLine("tlk strref not found: ", strref)
        return 1
      echo text
    of "gff":
      let resref = pos[0].toLowerAscii
      var text: string
      if objKind.len > 0:
        text = db.getValue(sql"""
          SELECT g.json FROM gff_objects g
          JOIN effective_resources er ON er.resource_id = g.resource_id
          WHERE er.session_id = ? AND er.resref = ? AND g.obj_kind = ?
          LIMIT 1""", session, resref, objKind.toLowerAscii)
      else:
        text = db.getValue(sql"""
          SELECT g.json FROM gff_objects g
          JOIN effective_resources er ON er.resource_id = g.resource_id
          WHERE er.session_id = ? AND er.resref = ?
          ORDER BY g.obj_kind LIMIT 1""", session, resref)
      if text.len == 0:
        stderr.writeLine("gff object not found: ", resref,
                         (if objKind.len > 0: " (" & objKind & ")" else: ""))
        return 1
      echo text
    else:
      stderr.writeLine("unknown dump kind: " & kind)
      return 2
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1
  finally:
    closeContentDb(db)
