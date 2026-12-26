## Content importer: layer stack → SQLite content DB (resources, 2DA, TLK,
## GFF objects + typed core tables).

import std/[streams, strutils, sets, algorithm, json, options]

import db_connector/db_sqlite
import neverwinter/[resman, resref, twoda, tlk, gff, gffjson, checksums]
import newnw/layers

type
  ImportReport* = object
    layersTotal*: int
    layersImported*: int
    layersSkipped*: int
    resources*: int
    gffObjects*: int
    twodaSheets*: int
    twodaCells*: int
    tlkStrings*: int
    errors*: seq[string]

const GffExts* = [
  "ifo", "are", "git", "gic", "utc", "uti", "utp", "utd", "utm", "ute",
  "uts", "utt", "utw", "dlg", "jrl", "fac", "bic", "itp", "gui", "gff",
]

proc unwrap(n: JsonNode): JsonNode =
  if n.kind == JObject and n.hasKey("value"): n["value"] else: n

proc scalarText(v: JsonNode): string =
  case v.kind
  of JString: v.getStr
  of JInt: $v.getInt
  of JFloat: $v.getFloat
  of JBool: (if v.getBool: "1" else: "0")
  else: ""

proc jText(node: JsonNode, field: string): string =
  ## Text value of a GFF JSON field; locstrings pick entry "0" (English).
  if node.kind != JObject or not node.hasKey(field): return ""
  let v = unwrap(node[field])
  result = scalarText(v)
  if result.len == 0 and v.kind == JObject:
    if v.hasKey("0") and v["0"].kind == JString:
      result = v["0"].getStr
    else:
      for k, vv in v:
        if vv.kind == JString:
          result = vv.getStr
          break

proc jListLen(node: JsonNode, field: string): int =
  if node.kind == JObject and node.hasKey(field):
    let v = unwrap(node[field])
    if v.kind == JArray: v.len else: 0
  else: 0

proc readTwoDASafe(data: string): TwoDA =
  ## readTwoDA crashes on a 2DA whose rows are all empty (neverwinter 2.1.1
  ## pops the last row then indexes -1). Fall back to header-only parsing.
  try:
    return readTwoDA(newStringStream(data))
  except IndexDefect:
    result = newTwoDA()
    let lines = data.splitLines()
    var i = 0
    while i < lines.len and lines[i].strip().len == 0: inc i
    if i < lines.len: inc i  # "2DA V2.0"
    while i < lines.len and lines[i].strip().len == 0: inc i
    if i < lines.len and lines[i].strip().startsWith("DEFAULT:"):
      let d = lines[i].strip
      if d.len > 8: result.default = some(d[8 .. ^1].strip)
      inc i
      while i < lines.len and lines[i].strip().len == 0: inc i
    if i < lines.len:
      var cols: seq[string] = @[]
      for part in lines[i].strip().splitWhitespace(): cols.add(part)
      if cols.len > 0: result.columns = cols

proc ensureLayer(db: DbConn, layer: Layer): tuple[id: int64, changed: bool] =
  let row = db.getAllRows(sql"""
    SELECT id, signature FROM content_layers WHERE layer_key = ?""",
    layer.id)
  let kind = layerKindLabel(layer.kind)
  if row.len == 0:
    let id = db.insertID(sql"""
      INSERT INTO content_layers
        (layer_key, kind, path, priority, signature, source_date)
      VALUES (?, ?, ?, ?, ?, ?)""",
      layer.id, kind, layer.path, layer.priority, layer.signature,
      layer.sourceDate)
    discard db.execAffectedRows(sql"""
      INSERT OR IGNORE INTO session_layers (session_id, layer_id, enabled)
      VALUES ('default', ?, 1)""", id)
    return (id, true)
  let id = row[0][0].parseInt.int64
  let oldSig = row[0][1]
  discard db.execAffectedRows(sql"""
    UPDATE content_layers
    SET kind = ?, path = ?, priority = ?, signature = ?, source_date = ?,
        enabled = 1
    WHERE id = ?""",
    kind, layer.path, layer.priority, layer.signature,
    layer.sourceDate, id)
  discard db.execAffectedRows(sql"""
    INSERT OR IGNORE INTO session_layers (session_id, layer_id, enabled)
    VALUES ('default', ?, 1)""", id)
  result = (id, oldSig != layer.signature)

proc populateTyped(db: DbConn, objId: int64, ext: string, j: JsonNode,
                   fallbackResref: string) =
  case ext
  of "ifo":
    db.exec(sql"""
      INSERT INTO module_ifo
        (object_id, mod_name, mod_custom_tlk, expansion_pack, mod_version)
      VALUES (?, NULLIF(?, ''), NULLIF(?, ''), CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER))""",
      objId, jText(j, "Mod_Name"), jText(j, "Mod_CustomTlk"),
      jText(j, "Expansion_Pack"), jText(j, "Mod_Version"))
  of "are":
    var resref = jText(j, "ResRef")
    if resref.len == 0: resref = fallbackResref
    db.exec(sql"""
      INSERT INTO area_are
        (object_id, resref, tag, tileset, width, height, no_rest)
      VALUES (?, NULLIF(?, ''), NULLIF(?, ''), NULLIF(?, ''),
              CAST(NULLIF(?, '') AS INTEGER), CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER))""",
      objId, resref, jText(j, "Tag"), jText(j, "Tileset"),
      jText(j, "Width"), jText(j, "Height"), jText(j, "NoRest"))
  of "git":
    db.exec(sql"""
      INSERT INTO area_git
        (object_id, creature_count, door_count, encounter_count,
         placeable_count, sound_count, store_count, trigger_count,
         waypoint_count)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
      objId, jListLen(j, "Creature List"), jListLen(j, "Door List"),
      jListLen(j, "Encounter List"), jListLen(j, "Placeable List"),
      jListLen(j, "SoundList"), jListLen(j, "StoreList"),
      jListLen(j, "TriggerList"), jListLen(j, "WaypointList"))
  of "utc":
    db.exec(sql"""
      INSERT INTO utc
        (object_id, tag, template_resref, conversation, challenge_rating,
         current_hit_points, hit_points, faction_id, appearance_type, plot)
      VALUES (?, NULLIF(?, ''), NULLIF(?, ''), NULLIF(?, ''),
              CAST(NULLIF(?, '') AS REAL), CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER), CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER), CAST(NULLIF(?, '') AS INTEGER))""",
      objId, jText(j, "Tag"), jText(j, "TemplateResRef"),
      jText(j, "Conversation"), jText(j, "ChallengeRating"),
      jText(j, "CurrentHitPoints"), jText(j, "HitPoints"),
      jText(j, "FactionID"), jText(j, "Appearance_Type"), jText(j, "Plot"))
  of "uti":
    db.exec(sql"""
      INSERT INTO uti
        (object_id, tag, template_resref, base_item, plot, stack_size)
      VALUES (?, NULLIF(?, ''), NULLIF(?, ''), CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER), CAST(NULLIF(?, '') AS INTEGER))""",
      objId, jText(j, "Tag"), jText(j, "TemplateResRef"),
      jText(j, "BaseItem"), jText(j, "Plot"), jText(j, "StackSize"))
  of "utp":
    db.exec(sql"""
      INSERT INTO utp
        (object_id, tag, template_resref, conversation, hp, has_inventory,
         plot)
      VALUES (?, NULLIF(?, ''), NULLIF(?, ''), NULLIF(?, ''),
              CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER),
              CAST(NULLIF(?, '') AS INTEGER))""",
      objId, jText(j, "Tag"), jText(j, "TemplateResRef"),
      jText(j, "Conversation"), jText(j, "HP"), jText(j, "HasInventory"),
      jText(j, "Plot"))
  else:
    discard

proc importResource(db: DbConn, lid: int64,
                    resref, ext: string, resType: int, data: string,
                    language: string, rep: var ImportReport) =
  let hash = $secureHash(data)
  let resourceId = db.insertID(sql"""
    INSERT INTO resources (layer_id, resref, res_type, ext, size, content_hash)
    VALUES (?, ?, ?, ?, ?, ?)""",
    lid, resref, resType, ext, data.len, hash)
  inc rep.resources

  if ext == "2da":
    let t = readTwoDASafe(data)
    let cols = t.columns
    let colsJson = $ %cols
    let defVal = if t.default.isSome: t.default.get else: ""
    let sheetId = db.insertID(sql"""
      INSERT INTO twoda_sheets
        (layer_id, resource_id, name, columns_json, default_value)
      VALUES (?, ?, ?, ?, NULLIF(?, ''))""",
      lid, resourceId, resref, colsJson, defVal)
    inc rep.twodaSheets
    for rIdx, row in t.rows:
      for cIdx, cell in row:
        if cell.isSome and cIdx < cols.len:
          db.exec(sql"""
            INSERT INTO twoda_cells (sheet_id, row_idx, col, value)
            VALUES (?, ?, ?, ?)""", sheetId, rIdx, cols[cIdx], cell.get())
          inc rep.twodaCells
  elif ext == "tlk":
    let tlk = readSingleTlk(newStringStream(data), useCache = false)
    for i in 0 .. tlk.highest:
      let entry = tlk[StrRef(i)]
      if entry.isSome and
         (entry.get().text.len > 0 or entry.get().soundResRef.len > 0):
        db.exec(sql"""
          INSERT INTO tlk_strings (layer_id, language, strref, text)
          VALUES (?, ?, ?, ?)""", lid, language, i, entry.get().text)
        inc rep.tlkStrings
  elif ext in GffExts:
    let root = readGffRoot(newStringStream(data))
    let j = toJson(root)
    let objId = db.insertID(sql"""
      INSERT INTO gff_objects (resource_id, layer_id, resref, obj_kind, json)
      VALUES (?, ?, ?, ?, ?)""",
      resourceId, lid, resref, ext, $j)
    populateTyped(db, objId, ext, j, resref)
    inc rep.gffObjects

proc importStack*(db: DbConn, stack: ResStack, language = "en",
                  force = false): ImportReport =
  ## Import every layer of the stack into the content DB.
  ## Unchanged layers (same signature) are skipped; changed layers are
  ## replaced (delete + re-import) in one transaction.
  db.exec(sql"BEGIN IMMEDIATE")
  try:
    for layer in stack.layers:
      inc result.layersTotal
      let (lid, changed) = ensureLayer(db, layer)
      if not changed and not force:
        inc result.layersSkipped
        continue
      # Replace the layer's imported content (gff/twoda cascade via resources).
      db.exec(sql"DELETE FROM resources WHERE layer_id = ?", lid)
      db.exec(sql"DELETE FROM tlk_strings WHERE layer_id = ?", lid)

      # Effective resources within the layer, highest-priority container first.
      var seen = initHashSet[ResRef]()
      var entries: seq[tuple[rr: ResRef, container: ResContainer]] = @[]
      for ci in countdown(layer.containers.high, 0):
        let c = layer.containers[ci]
        for rr in c.contents:
          if rr notin seen:
            seen.incl rr
            entries.add((rr, c))
      entries.sort(proc (a, b: tuple[rr: ResRef, container: ResContainer]): int =
        cmp($a.rr, $b.rr))
      for (rr, container) in entries:
        let resref = resRef(rr).toLowerAscii
        let resolved = rr.resolve()
        let ext = if resolved.isSome: resolved.get().resExt.toLowerAscii
                  else: "x" & $int(rr.resType)
        try:
          let resOpt = container[rr]
          if resOpt.isNone:
            result.errors.add(resref & "." & ext & ": resource vanished")
            continue
          let data = resOpt.get().readAll()
          importResource(db, lid, resref, ext, int(rr.resType),
                         data, language, result)
        except CatchableError as e:
          result.errors.add(resref & "." & ext & ": " & e.msg)
      inc result.layersImported
    db.exec(sql"COMMIT")
  except CatchableError:
    db.exec(sql"ROLLBACK")
    raise
