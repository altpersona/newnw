# Content DB specification (schema v0)

_Status: 2026-12-26, implemented in `src/newnw/contentdb.nim` (M0.3)._

SQLite content database for imported game content. Derived/rebuildable: source
files are canonical; on schema change the DB is rebuilt by re-import (no
migrations). `meta.schema_version = 1` denotes schema v0; opening a DB with a
different version fails loudly. (The runtime server-state DB is separate and
will own migrations.)

Default file: `data/db/content.sqlite` (gitignored with `data/`).

## Pragma / lifecycle

- `journal_mode = WAL`, `foreign_keys = ON` per connection.
- `openContentDb(path)`: opens; initializes schema when new; raises
  `ValueError` on schema version mismatch (rebuild by re-import).
- `initContentDb(db)` creates tables/views and stamps
  `meta.schema_version` + `meta.generator`.
- `checkIntegrity(db)` → `PRAGMA integrity_check`.

## Tables

| Table | Contents |
|---|---|
| `meta(key, value)` | `schema_version`, `generator` |
| `content_layers` | one row per resman layer: `layer_key` (e.g. `base:data/base`, `hak:file.hak`, `module:PRC8_Tester.mod`), `kind` (`base/hak/module/sysovr/override/development`), `path`, `priority`, `signature`, `source_date`, `enabled`, `imported_at` |
| `resources` | per-layer resource row: `(layer_id, resref, res_type, ext, size, content_hash)`; unique `(layer_id, resref, res_type)`; index for `(resref, res_type, layer_id)` |
| `gff_objects` | GFF object envelope: `resource_id` (unique), `layer_id`, `resref`, `obj_kind` (`ifo`, `are`, `git`, `utc`, ...), `json` (canonical GFF JSON, lossless) |
| typed GFF tables | `module_ifo`, `area_are`, `area_git`, `utc`, `uti`, `utp`, plus `utd/utm/ute/uts/utw/dlg/jrl/fac` keyed by `object_id → gff_objects(id)` |
| `twoda_sheets` | one row per 2DA sheet per layer: `layer_id`, `resource_id`, `name` (lowercase sheet name, e.g. `classes`), `columns_json` (original column order), `default_value` (2DA `DEFAULT:` row, NULL if none) |
| `twoda_cells` | `(sheet_id, row_idx, col, value)` — raw text cells, original `row_idx` and column names preserved; empty/`****` cells are NULL (engine semantics) |
| `tlk_strings` | per-layer TLK rows: `(layer_id, language, strref, text)` |
| `session_layers` | content selection per session: `(session_id, layer_id, enabled)`; `'default'` session used until the UI menu exists |

All tables carry layer provenance (`layer_id`); deleting a layer cascades to
its resources, GFF objects, typed rows, sheets/cells, and TLK strings.

## Typed GFF columns in v0

Populated fields were verified against GFF samples (PRC8_Tester module,
2026-12-26); raw `json` remains the lossless source.

- `module_ifo`: `mod_name`, `mod_custom_tlk`, `expansion_pack`, `mod_version`
- `area_are`: `resref`, `tag`, `tileset`, `width`, `height`, `no_rest`
- `area_git`: counts for `creature`, `door`, `encounter`, `placeable`,
  `sound`, `store`, `trigger`, `waypoint` lists
- `utc`: `tag`, `template_resref`, `conversation`, `challenge_rating`,
  `current_hit_points`, `hit_points`, `faction_id`, `appearance_type`, `plot`
- `uti`: `tag`, `template_resref`, `base_item`, `plot`, `stack_size`
- `utp`: `tag`, `template_resref`, `conversation`, `hp`, `has_inventory`, `plot`
- `utd/utm/ute/uts/utw/dlg/jrl/fac`: `object_id` only in v0; columns added at
  M0.4 as importers validate each type's fields.

## Views (session-aware resolution)

Priority comes from `content_layers.priority` (M0.2; higher wins); only
enabled layers in `session_layers` participate.

- `effective_resources(session_id, resref, res_type, layer_id,
  resource_id, ext, content_hash, source_priority)` — highest-priority
  resource per `(session, resref, res_type)`.
- `effective_twoda_sheets(session_id, sheet_id, name, layer_id, columns_json)`
  — winning 2DA sheet per session.
- `v_classes(session_id, class_id, label, name, hit_die,
  attack_bonus_table, source_layer)` — pivoted from `classes.2da` cells;
  `class_id = row_idx` (original row index).
- `v_classes_bab(session_id, class_id, label, hit_die, level, bab)` — joins
  each class's `AttackBonusTable` to its `BAB` cells (`level = row_idx + 1`).

Example (M0 gate query):

```sql
SELECT class_id, label, hit_die, level, bab
FROM v_classes_bab
WHERE label = 'Barbarian'
ORDER BY level;
```

## Importers (M0.4)

`src/newnw/importer.nim` (`importStack`) fills the DB from a layer stack:
- per layer: upsert by `layer_key`; unchanged signature → skip; changed
  signature → delete that layer's resources/TLK rows (GFF/2DA cascade) and
  re-import; all in one transaction;
- resources: `resources` row + SHA-1;
- `.2da`: `twoda_sheets`/`twoda_cells` (lenient neverwinter reader; fallback
  header parser for all-empty tables);
- `.tlk`: `tlk_strings` for non-empty entries;
- GFF extensions: `gff_objects` with canonical JSON + typed core row;
- new layers are enrolled in session `'default'`.

CLI: `newnw import --root <dir> [--userdir] [--hak a,b] [--module m.mod]
[--dirs d] [--db data/db/content.sqlite] [--force]` → layer/resource/error
counts; exit 1 if any resource errors.

## Verified 2026-12-26 (tests/contentdb_tests.nim)

- init creates all tables/views, `schema_version = 1`, `integrity_check = ok`
- classes → `CLS_ATK_1` join produces hit die + BAB progression rows
- higher-priority override layer wins in `v_classes`; disabling its
  `session_layers` row restores the base class
- schema version mismatch raises `ValueError`
- GFF typed rows join back to `gff_objects`; TLK lookups work; deleting a
  layer cascades to 0 rows across dependent tables
