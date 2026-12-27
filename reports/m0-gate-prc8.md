# M0 gate — PRC8 fixture DB (`data/db/prc8.sqlite`)

Verified 2026-12-26. Import command shape:

```
newnw import --root data/base \
  --hak "$H/prc8_2das.hak,…,$H/prc8_craft2das.hak"   # all 10 required haks
  --module ../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod \
  --dirs <tlk-layer-dir>   # contains prc8_consortium.tlk
  --db data/db/prc8.sqlite
```

Result:

```
import: layers total=13 imported=13 skipped=0
resources=128494 gff_objects=18905 twoda_sheets=2167
twoda_cells=1856131 tlk_strings=26431 errors=0
```
(13 layers = base + 10 PRC8 haks + module + TLK dir layer; 1m43s, 0 errors.)

## Gate query — PRC8 classes with hit die and BAB progression

- `SELECT count(*) FROM v_classes` → **255**; matches
  `../nwn/bin/nwn resman cat --root data/base --erfs <10 haks> classes.2da`
  (255 numbered rows). PRC8's own `classes.2da` occupies all 255 legacy rows;
  the DB stores every row without an engine cap.
- Spot check `v_classes` rows: `0 Barbarian 12 CLS_ATK_1`,
  `1 Bard 6 CLS_ATK_2`, …, `61 Hexblade 10 CLS_ATK_1`.
- `v_classes_bab` for class 61:
  `61 Hexblade 10 1 1` … `61 Hexblade 10 6 6` (hit die 10, BAB +1/level).

## TLK

`prc8_consortium.tlk` imported as 26,431 non-empty strings; `dump tlk 12336`
returns its text.

## Notes

- Rows/state/commands are from the content DB; no engine cap applied.
- This DB is the M0/M1 fixture base: `PRC8_Tester.mod` + PRC8 haks + base.
- Full-corpus (all built modules) import is reported separately in
  `reports/corpus-prep.md`.
