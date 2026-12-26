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
