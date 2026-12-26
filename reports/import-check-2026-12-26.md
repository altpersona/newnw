# Import check — M0.4 (2026-12-26)

CLI: `newnw import --root <dir> [--userdir] [--hak] [--module] [--dirs] --db <path>`

## Base data (`data/base`)

```
import: layers total=1 imported=1 skipped=0
resources=99857 gff_objects=6599 twoda_sheets=601 twoda_cells=280123 tlk_strings=0 errors=0
```
- 0 errors, ~17 s; second run: `imported=0 skipped=1` (unchanged signature).
- Matches `../nwn` census: 99,857 resources; 601 `.2da`; 6,599 GFF objects
  (uti 2763, utc 1582, utp 1453, uts 301, utt 153, ute 91, utd 86, utm 42,
  dlg 40, itp 75, utw 13).
- 2DA spot check `classes.2da` row 0: `Label=Barbarian, HitDie=12,
  AttackBonusTable=CLS_ATK_1` (matches `nwn resman cat`).
- Query: `SELECT class_id,label,hit_die,level,bab FROM v_classes_bab WHERE
  label='Barbarian' ORDER BY level LIMIT 5` →
  `0|Barbarian|12|1|1 … 0|Barbarian|12|5|5`.

## Fixture module (`PRC8_Tester.mod`, added to same DB)

```
import: layers total=2 imported=1 skipped=1
resources=292 gff_objects=188 twoda_sheets=0 twoda_cells=0 tlk_strings=0 errors=0
```
- ~0.9 s; module layer resources 292; `utc` 63, `area_are` 16,
  `module_ifo`: `mod_name=PRC8 Tester`, `mod_custom_tlk=prc8_consortium`.
- GFF JSON spot check: stored `blackhatbandi001.utc` JSON ==
  `../nwn/bin/nwn gff -i … -k json` (111 keys, exact semantic match).

## Custom TLK (`~/.local/share/Neverwinter Nights/tlk/prc8_consortium.tlk`)

```
resources=99858 … tlk_strings=26431 errors=0
```
- 26,431 strings imported, 0 errors.

## Bugs / notes

- neverwinter 2.1.1 `readTwoDA` crashes (`IndexDefect`) when all rows are
  empty (pops last row then indexes -1). `importer.readTwoDASafe` falls back
  to header/default parsing for those tables.
- Empty cells and `****` are stored as SQL NULL (engine semantics); quote
  handling and defaults follow neverwinter's lenient 2DA reader.
- Automated tests: 13/13 pass (`nim c -r tests/all.nim`), including 2DA+TLK
  import, re-import skip, content-change re-import, fixture module import
  (292 resources / 188 GFF), layer priority/session, DB integrity/cascade.
