# M0.6 report — corpus prep, full-corpus import, feature audit (2026-12-26)

## 1. Corpus inventory and build

Manifest after build (`tools/corpus/manifest.py` → `reports/corpus-manifest.json`):

- 77 top-level dirs: **44 built_mod, 6 nasher_project, 26 source_only, 1 PRC8 source**.
- 45 buildable projects (nasher.cfg + `src/` + module target); 65 module
  targets total.
- **61 modules built** from 41 projects, total **1,505.5 MB** (largest 125.2 MB,
  smallest 1.3 MB), via `tools/corpus/build_modules.py` →
  `reports/corpus-build.json`.
- **10 `nasher.cfg` Windows include paths patched** from
  `D:/NWN Repos/PRC8/nwn/nwnprc/trunk/include` to the local
  `../prc/PRC8/nwn/nwnprc/trunk/include` (all under the 45 buildable
  projects; no Windows paths remain: manifest `windows_include_paths: 0`).
- Multi-module projects: AHttD 7, Aielund 7, Swordflight 5, TalesOfArterra 3,
  TorturedHearts 3.
- **4 build failures** (source defects, not importer): `Alangara_PRC8`,
  `Ancordia_PRC8`, `AOC_PRC8`, `BeyondTheCage` — nasher error
  `This module does not have a valid starting area!` (source `module.ifo`
  has no `Mod_StartArea`). Logged with tails in `reports/corpus-build.json`.
- 2 nasher.cfg projects have no `src/` (`LordsOfDarkness_PRC8`,
  `Shadohaunt_PRC8`); 26 dirs are source-only (no nasher build config);
  3 prebuilt non-buildable modules ride along: HoS_PRC8, Underworld 2, UW2
  (same basename as Underworld 2 — deduped).

## 2. Full-corpus import

- Command: `python3 tools/corpus/import_corpus.py` (runs
  `newnw import --root data/base --db data/db/corpus.sqlite --module <file>`
  per module; resumable; results in `reports/corpus-import.json`).
- **63 modules imported (63 ok, 0 failed, 0 resource errors)** — the 61
  freshly built targets plus HoS_PRC8 and Underworld 2 prebuilt modules,
  across 43 projects. (UW2's module has the same basename as Underworld 2 and
  is deduped; probe.mod excluded.)
- `data/db/corpus.sqlite` (integrity ok): 64 layers (base + 63 module),
  **324,022 resources** (99,857 base + 224,165 module), **96,032 GFF objects**
  (6,599 base + 89,433 module), 601 2DA sheets / 280,123 cells (base; module
  .mod files carry no 2DA), **42,677 TLK strings** (module-embedded).
- All 63 layers enrolled in `session_layers`; `enabled=1`.
- Import of a module is data-only (does not require resolving hak references);
  PRC8/CEP 2DAs and TLK are imported separately in `data/db/prc8.sqlite`
  (`reports/m0-gate-prc8.md`).

## 3. PRC8 fixture / gate DB

- `data/db/prc8.sqlite` (base + 10 PRC8 haks + `PRC8_Tester.mod` + custom TLK
  layer): 13 layers, 128,494 resources, 18,905 GFF, 2,167 2DA sheets,
  1,856,131 cells, 26,431 TLK strings, **0 errors** (1m43s).
- Gate query `v_classes_bab` on PRC8 classes verified: 255 classes (= all
  rows in PRC8's own `classes.2da`, matches `nwn resman cat`), Hexblade
  hit die 10, BAB 1..6. Details: `reports/m0-gate-prc8.md`.

## 4. Feature audit (feeds visuals + M1/M2 scope)

`tools/corpus/feature_audit.py` → `reports/corpus-feature-audit.md` / `.json`:

- 77 projects, 136,435 `.nss`, 44,608 `.ncs`.
- Assets under project trees: mdl 60,809; tga 26,136; dds 6,284; plt 3,378;
  wav 2,022; bmu 44; sef 0.
- Script usage totals: **NUI 94,672 refs in 50 projects**; NWNX_* 100,767 in
  55; Get2DAString 12,656 in 63; GetObjectUUID 2,389 in 50;
  JsonParse/JsonDump 942 in 52; Get/SetObjectVisualTransform 186 in 52;
  HashString 0.
- 57 READMEs mention CEP.

Implications:
- EE **NUI** is pervasive (50/77 projects) → V2 UI shell must implement NUI
  form/layout rendering + events, not just classic radial/HUD.
- **Get2DAString** is used in 63 projects (12,656 refs) → DB-backed 2DA lookup
  natives and fast `twoda_cells`/typed views are M1 priorities; keep the 2DA
  semantics exact.
- **NWNX_*** references are pervasive (55 projects) even though NWNX plugins
  are out of scope → corpus scripts tolerate/guard them; M1 native surface
  must resolve `NWNX_*` calls predictably (no-op/fail-safe or recorded
  unsupported) instead of hard-crashing.
- Corpus sources ship their own art/audio (60k mdl, 26k tga, 2k wav, 44 bmu)
  → V0/V1 can exercise art/audio using corpus haks without waiting for a
  complete base EE install; SEF count is 0 in project trees.
