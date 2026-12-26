# CHANGELOG — newnw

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
