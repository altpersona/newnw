# CHANGELOG — newnw

## 0.5.0 — 2026-12-26
- M0.5 CLI + query surface (`src/newnw/dbcli.nim`, `formats/cli.md`):
  `query`, `db info`, `layers list|show|enable|disable`, `dump
  twoda|tlk|gff`; `import --rebuild` alias; session-effective dump views.
- Tests (`tests/dbcli_tests.nim`): layer ref resolution, counts, 2DA TSV
  reconstruction with `****`, disabled-layer exclusion (15/15 total).
- Verified on base+module DB and TLK DB: schema 1/integrity ok, 100,149
  resources / 6,787 GFF, v_classes query, 2DA dump matches nwn, TLK strref
  12336 text, GFF JSON dump, enable/disable session toggle.

## 0.4.0 — 2026-12-26
- M0.4 importers (`src/newnw/importer.nim`): `importStack` fills resources,
  `twoda_sheets`/`twoda_cells`, `tlk_strings`, `gff_objects` + typed core
  rows; per-layer signature skip/replace; transactions; per-resource errors.
- `twoda_sheets.default_value` added; empty/`****` cells stored NULL.
- CLI: `newnw import --root … [--userdir] [--hak] [--module] [--dirs]
  [--db] [--force]`.
- `readTwoDASafe` fallback for neverwinter 2.1.1 crash on all-empty 2DAs.
- Verified: base import 99,857 resources / 6,599 GFF / 601 2DA sheets /
  280,123 cells / 0 errors / ~17 s; re-import skips unchanged; PRC8_Tester
  module 292 resources / 188 GFF / 0 errors; custom `prc8_consortium.tlk`
  26,431 strings; GFF JSON equals `nwn gff` output; `v_classes_bab` returns
  Barbarian BAB 1–5 from base data. Report:
  `reports/import-check-2026-12-26.md`.

## 0.3.0 — 2026-12-26
- M0.3 content DB schema v0 (`src/newnw/contentdb.nim`, `formats/content-db.md`):
  SQLite with WAL/foreign_keys, `schema_version = 1`, `content_layers`,
  `resources`, `gff_objects` + typed core tables (`module_ifo`, `area_are`,
  `area_git`, `utc`, `uti`, `utp`, `utd`, `utm`, `ute`, `uts`, `utw`, `dlg`,
  `jrl`, `fac`), `twoda_sheets`/`twoda_cells` keeping original row indices and
  column names, `tlk_strings`, `session_layers`.
- Session views: `effective_resources`, `effective_twoda_sheets`,
  `v_classes`, `v_classes_bab` (highest-priority enabled layer wins).
- Tests (`tests/contentdb_tests.nim`): init/integrity/version mismatch,
  classes→`cls_atk_1` BAB join, override priority + session toggle, GFF
  typed/TLK roundtrip, cascade deletes.

## 0.2.0 — 2026-12-26
- M0.2 layered resman stack (`src/newnw/layers.nim`): base key/bif, haks
  (listed order, later wins), module, system ovr (root + lang), user
  override, development; priority order + per-layer SHA-1 content signature
  and source date (`formats/resman.md`).
- `newnw resman stats` now builds the stack: new options `--userdir`,
  `--hak`, `--module`, `--no-sysovr`; `--dirs`/`--erfs` map to override dirs
  and hak layers; prints layers before counts.
- Tests: priority (later hak wins, override beats hak), signature stability
  and content sensitivity, user override shadows `data/base classes.2da`.
- Verified: base parity 99,857; base + 10 PRC8 haks + `PRC8_Tester.mod` =
  126,289 resources.

## 0.1.0 — 2026-12-26
- Project skeleton: `newnw.nimble`, `nim.cfg`, `src/newnw.nim` CLI with
  `resman stats --root <dir>` (total, per-extension histogram, containers).
- Verified parity with `../nwn/bin/nwn resman grep --all` on `data/base`:
  99,857 resources, 25 types (histogram identical after CR strip).
- Tests: `tests/all.nim` (synthetic resman fixture + `data/base` parity).
- Tools: `tools/corpus/manifest.py` → `reports/corpus-manifest.json`
  (77 corpus dirs classified: 4 built_mod, 46 nasher_project, 26 source_only,
  1 prc8-source; 47 Windows include paths; 57 READMEs mention CEP).
- Reports: `reports/fixture-check.md` — `PRC8_Tester.mod` deps verified
  (10 PRC8 haks + `prc8_consortium.tlk` present in local EE user data).
- `tools/corpus/prc8_artifacts.py` → `reports/prc8-artifacts.json`: 11/11
  required PRC8 artifacts present (787.5 MB, sha256 recorded) + 13 extra
  PRC8 merge haks present.
- `reports/asset-census.md`: data/base = 236 MB, art present, no
  audio/movies/SEF/VIS; local GOG EE archive fails resman load (key/bif
  mismatch on tileset_tcm02.bif) → consistent full EE data set required
  before V0.
- Oracle (P0.5): `formats/oracle-log.md`, `tools/oracle/normalize.py`,
  `tools/oracle/run_smoke.sh`; pinned `nwnxee/unified:build8193.37.17`
  (digest 47bc9e7e…); `PRC8_Tester` boots headless in container, two runs
  normalize to an identical 4-event stream.
