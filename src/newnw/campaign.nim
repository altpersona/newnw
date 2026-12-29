## Campaign database and campaign-variable natives (M2.6).
## Persistent script variables ("campaign DB") live in a SQLite server-state
## DB (SQLite file, or `:memory:` when no path is given). Variables are keyed
## by (database tag, variable name); values are int, float, string, location
## or JSON text. Locations are stored as structured columns (area handle +
## position + facing) because the area object handle is not portable.

import std/[strutils, tables]

import db_connector/db_sqlite

import newnw/[nwvm, natives]

type
  CampaignStore* = ref object
    db*: DbConn
    memory*: bool
    path*: string

  CampaignRow* = object
    database*: string
    name*: string
    vtype*: int32            # 1 int, 2 float, 3 string, 4 location, 6 json
    intVal*: int64
    floatVal*: float64
    strVal*: string
    locArea*: uint32
    locX*, locY*, locZ*, locFacing*: float32

const CampaignSchema = """
  CREATE TABLE IF NOT EXISTS campaign_variables (
    database_tag TEXT NOT NULL,
    name TEXT NOT NULL,
    vtype INTEGER NOT NULL,
    int_val INTEGER NOT NULL DEFAULT 0,
    float_val REAL NOT NULL DEFAULT 0,
    str_val TEXT NOT NULL DEFAULT '',
    loc_area INTEGER NOT NULL DEFAULT 0,
    loc_x REAL NOT NULL DEFAULT 0,
    loc_y REAL NOT NULL DEFAULT 0,
    loc_z REAL NOT NULL DEFAULT 0,
    loc_facing REAL NOT NULL DEFAULT 0,
    PRIMARY KEY (database_tag, name)
  )"""

proc openCampaignDb*(path: string = ""): CampaignStore =
  ## Opens (or creates) a campaign DB. Empty path = in-memory DB.
  let target = if path.len == 0: ":memory:" else: path
  let db = open(target, "", "", "")
  discard db.getValue(sql"PRAGMA journal_mode = WAL")
  db.exec(sql(CampaignSchema))
  result = CampaignStore(db: db, memory: path.len == 0, path: path)

proc closeCampaignDb*(s: CampaignStore) =
  if s != nil and s.db != nil:
    close(s.db)
    s.db = nil

proc campaignSetInt*(s: CampaignStore, database, name: string, v: int32) =
  s.db.exec(sql"""
    INSERT INTO campaign_variables (database_tag, name, vtype, int_val)
    VALUES (?, ?, 1, ?)
    ON CONFLICT(database_tag, name) DO UPDATE SET
      vtype = 1, int_val = excluded.int_val, float_val = 0,
      str_val = '', loc_area = 0, loc_x = 0, loc_y = 0, loc_z = 0,
      loc_facing = 0""", database, name, int64(v))

proc campaignSetFloat*(s: CampaignStore, database, name: string, v: float32) =
  s.db.exec(sql"""
    INSERT INTO campaign_variables (database_tag, name, vtype, float_val)
    VALUES (?, ?, 2, ?)
    ON CONFLICT(database_tag, name) DO UPDATE SET
      vtype = 2, int_val = 0, float_val = excluded.float_val,
      str_val = '', loc_area = 0, loc_x = 0, loc_y = 0, loc_z = 0,
      loc_facing = 0""", database, name, float64(v))

proc campaignSetString*(s: CampaignStore, database, name, v: string) =
  s.db.exec(sql"""
    INSERT INTO campaign_variables (database_tag, name, vtype, str_val)
    VALUES (?, ?, 3, ?)
    ON CONFLICT(database_tag, name) DO UPDATE SET
      vtype = 3, int_val = 0, float_val = 0, str_val = excluded.str_val,
      loc_area = 0, loc_x = 0, loc_y = 0, loc_z = 0, loc_facing = 0""",
    database, name, v)

proc campaignSetJson*(s: CampaignStore, database, name, v: string) =
  s.db.exec(sql"""
    INSERT INTO campaign_variables (database_tag, name, vtype, str_val)
    VALUES (?, ?, 6, ?)
    ON CONFLICT(database_tag, name) DO UPDATE SET
      vtype = 6, int_val = 0, float_val = 0, str_val = excluded.str_val,
      loc_area = 0, loc_x = 0, loc_y = 0, loc_z = 0, loc_facing = 0""",
    database, name, v)

proc campaignSetLocation*(s: CampaignStore, database, name: string,
                          l: Location) =
  s.db.exec(sql"""
    INSERT INTO campaign_variables
      (database_tag, name, vtype, loc_area, loc_x, loc_y, loc_z, loc_facing)
    VALUES (?, ?, 4, ?, ?, ?, ?, ?)
    ON CONFLICT(database_tag, name) DO UPDATE SET
      vtype = 4, int_val = 0, float_val = 0, str_val = '',
      loc_area = excluded.loc_area, loc_x = excluded.loc_x,
      loc_y = excluded.loc_y, loc_z = excluded.loc_z,
      loc_facing = excluded.loc_facing""",
    database, name, int64(l.areaId), float64(l.x), float64(l.y),
    float64(l.z), float64(l.facing))

proc campaignGetInt*(s: CampaignStore, database, name: string): int32 =
  let v = s.db.getValue(sql"""
    SELECT int_val FROM campaign_variables
    WHERE database_tag = ? AND name = ? AND vtype = 1""", database, name)
  if v.len == 0: 0'i32 else: int32(parseInt(v))

proc campaignGetFloat*(s: CampaignStore, database, name: string): float32 =
  let v = s.db.getValue(sql"""
    SELECT float_val FROM campaign_variables
    WHERE database_tag = ? AND name = ? AND vtype = 2""", database, name)
  if v.len == 0: 0.0'f32 else: float32(parseFloat(v))

proc campaignGetString*(s: CampaignStore, database, name: string): string =
  result = s.db.getValue(sql"""
    SELECT str_val FROM campaign_variables
    WHERE database_tag = ? AND name = ? AND vtype = 3""", database, name)

proc campaignGetJson*(s: CampaignStore, database, name: string): string =
  let v = s.db.getValue(sql"""
    SELECT str_val FROM campaign_variables
    WHERE database_tag = ? AND name = ? AND vtype = 6""", database, name)
  if v.len == 0: "null" else: v

proc campaignGetLocation*(s: CampaignStore, database, name: string):
    Location =
  let row = s.db.getRow(sql"""
    SELECT loc_area, loc_x, loc_y, loc_z, loc_facing
    FROM campaign_variables
    WHERE database_tag = ? AND name = ? AND vtype = 4""", database, name)
  if row.len == 0: return Location()
  result.areaId = uint32(parseInt(row[0]))
  result.x = float32(parseFloat(row[1]))
  result.y = float32(parseFloat(row[2]))
  result.z = float32(parseFloat(row[3]))
  result.facing = float32(parseFloat(row[4]))

proc campaignDelete*(s: CampaignStore, database, name: string) =
  s.db.exec(sql"""
    DELETE FROM campaign_variables
    WHERE database_tag = ? AND name = ?""", database, name)

proc campaignDestroyDb*(s: CampaignStore, database: string) =
  s.db.exec(sql"DELETE FROM campaign_variables WHERE database_tag = ?",
            database)

proc campaignDatabases*(s: CampaignStore): seq[string] =
  for row in s.db.getAllRows(sql"""
    SELECT DISTINCT database_tag FROM campaign_variables
    ORDER BY database_tag"""):
    result.add row[0]

proc campaignRows*(s: CampaignStore, database: string): seq[CampaignRow] =
  for row in s.db.getAllRows(sql"""
    SELECT database_tag, name, vtype, int_val, float_val, str_val,
           loc_area, loc_x, loc_y, loc_z, loc_facing
    FROM campaign_variables WHERE database_tag = ?
    ORDER BY name""", database):
    result.add CampaignRow(
      database: row[0], name: row[1], vtype: int32(parseInt(row[2])),
      intVal: int64(parseInt(row[3])), floatVal: parseFloat(row[4]),
      strVal: row[5], locArea: uint32(parseInt(row[6])),
      locX: float32(parseFloat(row[7])), locY: float32(parseFloat(row[8])),
      locZ: float32(parseFloat(row[9])), locFacing: float32(parseFloat(row[10])))

proc campaignPutRow*(s: CampaignStore, r: CampaignRow) =
  case r.vtype
  of 1: s.campaignSetInt(r.database, r.name, int32(r.intVal))
  of 2: s.campaignSetFloat(r.database, r.name, float32(r.floatVal))
  of 3: s.campaignSetString(r.database, r.name, r.strVal)
  of 4:
    s.campaignSetLocation(r.database, r.name,
      Location(areaId: r.locArea, x: r.locX, y: r.locY, z: r.locZ,
               facing: r.locFacing))
  of 6: s.campaignSetJson(r.database, r.name, r.strVal)
  else: discard

# Campaign objects (StoreCampaignObject / RetrieveCampaignObject): stored as
# a JSON object record under vtype 5 in the same variable namespace.
proc campaignSetObject*(s: CampaignStore, database, name, blob: string) =
  s.db.exec(sql"""
    INSERT INTO campaign_variables (database_tag, name, vtype, str_val)
    VALUES (?, ?, 5, ?)
    ON CONFLICT(database_tag, name) DO UPDATE SET
      vtype = 5, int_val = 0, float_val = 0, str_val = excluded.str_val,
      loc_area = 0, loc_x = 0, loc_y = 0, loc_z = 0, loc_facing = 0""",
    database, name, blob)

proc campaignGetObject*(s: CampaignStore, database, name: string): string =
  s.db.getValue(sql"""
    SELECT str_val FROM campaign_variables
    WHERE database_tag = ? AND name = ? AND vtype = 5""", database, name)

proc installCampaignNatives*(vm: Vm, ctx: EngineCtx,
                             getStore: proc (): CampaignStore) =
  ## Campaign variable natives: Set/GetCampaignInt(590/596),
  ## Set/GetCampaignFloat(589/595), Set/GetCampaignString(593/599),
  ## Set/GetCampaignLocation(592/598), Set/GetCampaignJson(1002/1003),
  ## DeleteCampaignVariable(601), DestroyCampaignDatabase(594).
  vm.defineNative(590'u16, "SetCampaignInt",
    @[nkString, nkString, nkInt, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      getStore().campaignSetInt(args[0].strVal, args[1].strVal,
                                args[2].intVal)
      vmInt(0))
  vm.defineNative(596'u16, "GetCampaignInt",
    @[nkString, nkString, nkObject], nrInt,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmInt(getStore().campaignGetInt(args[0].strVal, args[1].strVal)))
  vm.defineNative(589'u16, "SetCampaignFloat",
    @[nkString, nkString, nkFloat, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      getStore().campaignSetFloat(args[0].strVal, args[1].strVal,
                                  args[2].floatVal)
      vmInt(0))
  vm.defineNative(595'u16, "GetCampaignFloat",
    @[nkString, nkString, nkObject], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmFloat(getStore().campaignGetFloat(args[0].strVal, args[1].strVal)))
  vm.defineNative(593'u16, "SetCampaignString",
    @[nkString, nkString, nkString, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      getStore().campaignSetString(args[0].strVal, args[1].strVal,
                                   args[2].strVal)
      vmInt(0))
  vm.defineNative(599'u16, "GetCampaignString",
    @[nkString, nkString, nkObject], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(getStore().campaignGetString(args[0].strVal, args[1].strVal)))
  vm.defineNative(592'u16, "SetCampaignLocation",
    @[nkString, nkString, nkLocation, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let l = if ctx.locations.hasKey(args[2].locVal):
                ctx.locations[args[2].locVal]
              else: Location()
      getStore().campaignSetLocation(args[0].strVal, args[1].strVal, l)
      vmInt(0))
  vm.defineNative(598'u16, "GetCampaignLocation",
    @[nkString, nkString, nkObject], nrLocation,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let l = getStore().campaignGetLocation(args[0].strVal, args[1].strVal)
      let id = ctx.nextLocId
      inc ctx.nextLocId
      ctx.locations[id] = l
      ctx.lastLocation = id
      vmLocation(id))
  vm.defineNative(1002'u16, "SetCampaignJson",
    @[nkString, nkString, nkString, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      getStore().campaignSetJson(args[0].strVal, args[1].strVal,
                                 args[2].strVal)
      vmInt(0))
  vm.defineNative(1003'u16, "GetCampaignJson",
    @[nkString, nkString, nkObject], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(getStore().campaignGetJson(args[0].strVal, args[1].strVal)))
  vm.defineNative(601'u16, "DeleteCampaignVariable",
    @[nkString, nkString, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      getStore().campaignDelete(args[0].strVal, args[1].strVal)
      vmInt(0))
  vm.defineNative(594'u16, "DestroyCampaignDatabase", @[nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      getStore().campaignDestroyDb(args[0].strVal)
      vmInt(0))
