# newnw CLI specification (content pipeline)

_Status: 2026-12-26, M0.5. Binary: `bin/newnw` (built with
`nim c -o:bin/newnw src/newnw.nim`). Default DB: `data/db/content.sqlite`._

## Commands

| Command | Purpose |
|---|---|
| `newnw --version` / `--help` | version / usage |
| `newnw resman stats --root <dir> [...]` | layer stack + resource census (M0.1/M0.2) |
| `newnw import --root <dir> [--db <path>] [--force\|--rebuild] [--language en] [--userdir <dir>] [--hak a,b] [--module m.mod] [--dirs d] [--erfs a,b] [--no-sysovr]` | import layer stack into content DB (M0.4) |
| `newnw query [--db <path>] "<sql>"` | run SQL; SELECT/WITH/PRAGMA/EXPLAIN rows printed tab-separated (no header); other statements print affected rows |
| `newnw db info [--db <path>]` | schema version, integrity, table counts |
| `newnw layers list [--db <path>]` | layers table: id, layer_key, kind, priority, sig[0..12], source_date, enabled (priority desc) |
| `newnw layers show <id\|key> [--db <path>]` | layer metadata + resource/GFF/2DA/TLK counts |
| `newnw layers enable\|disable <id\|key> [--session <id>] [--db <path>]` | toggle a layer in `session_layers` (default session `default`) |
| `newnw dump twoda <sheet> [--session <id>] [--db <path>]` | effective 2DA as TSV; missing/`****` cells shown as `****` |
| `newnw dump tlk <strref> [--language en] [--db <path>]` | effective TLK text for a strref (highest-priority layer) |
| `newnw dump gff <resref> [--kind <kind>] [--session <id>] [--db <path>]` | effective GFF object's stored canonical JSON |
| `newnw bic import <file.bic> [--out <save.json>]` | import a BIC character into a `newnw-save` JSON document (stdout without `--out`) |

- Layer refs: numeric id, exact `layer_key` (e.g. `base:data/base`,
  `module:PRC8_Tester.mod`), or a unique substring (`base`, `PRC8_Tester`).
- Read commands refuse a missing DB (no accidental empty DB creation except
  `import`, which creates/initializes it).
- Exit 0 on success, 1 on error, 2 on usage error.
- `dump` commands read the session's **effective** view; disable a layer with
  `layers disable` to fall back to the next enabled layer.

## Gate-query examples

```
newnw query --db data/db/content.sqlite \
  "SELECT class_id, label, hit_die, level, bab FROM v_classes_bab WHERE label='Barbarian' ORDER BY level"
newnw dump twoda classes --db data/db/content.sqlite
newnw dump gff blackhatbandi001 --kind utc --db data/db/content.sqlite
```

## Verified 2026-12-26 (M0.5)

On `/tmp/newnw_base.sqlite` (base + PRC8_Tester module) and
`/tmp/newnw_tlk.sqlite` (base + prc8_consortium.tlk layer):

- `db info`: `schema_version: 1`, `integrity: ok`, content_layers 2,
  resources 100,149, gff_objects 6,787, twoda_sheets 601,
  twoda_cells 280,123.
- `layers list`: module priority 500 then base 0; `layers show module:PRC8_Tester.mod`
  → 292 resources / 188 GFF.
- `query` on `v_classes` → `0\tBarbarian\t12`.
- `dump twoda classes` → header columns + `0 Barbarian … 12 CLS_ATK_1 …`
  matching `nwn resman cat` output.
- `dump tlk 12336` → "Listen to me, comrades! …".
- `dump gff blackhatbandi001 --kind utc` → canonical UTC JSON.
- `layers disable` then `list` shows `enabled=0`; `layers enable` restores.

Tests: `tests/dbcli_tests.nim` (resolveLayerId id/key/substring/missing;
layer counts; `twodaText` cell reconstruction with `****`; disabled layer
absent from effective view) — 15/15 total pass.
