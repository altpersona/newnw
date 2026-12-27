# TODO — newnw

Open items only. History: CHANGELOG.md (create at first code change).
Gotchas: LESSONS.md (create as they happen). Architecture: DEV_NOTES.md.
Full plan-of-record: ROADMAP.md (workshop draft — see its §6 open decisions).
Execution plan: ACTION_PLAN.md.

## Standing rules
- **Nothing on .22 without explicit named per-action approval.** Local docker
  only.
- Act autonomously on anything not strictly needing the user (prc9 rule,
  carried). Pause for: game-client actions, .22 work,
  destructive/irreversible ops.

## Done
- 2026-10-08: base game data extracted to `data/base/` and verified readable
  via `../nwn/bin/nwn resman grep`. Charter in DEV_NOTES.md.
- 2026-12-26: newnw 0.1.0 skeleton + `resman stats` parity (99,857 / 25
  types); corpus manifest (`reports/corpus-manifest.json`, 77 dirs);
  `PRC8_Tester.mod` deps verified (`reports/fixture-check.md`).
- 2026-12-26: P0.3 PRC8 artifacts manifest (`reports/prc8-artifacts.json`);
  P0.4 asset census (`reports/asset-census.md`); P0.5 oracle spec + pinned
  image + smoke prototype (`formats/oracle-log.md`, `tools/oracle/`).

## Next build items (M0 complete; M1 + P0.6 next)
M0 is done (6/6): content pipeline, DB schema/importers, CLI/query surface,
corpus prep/import, feature audit (2026-12-27; `reports/import-report.md`,
`reports/m0-gate-prc8.md`).

1. **P0.6 legacy protocol spike** (fixed session budget, parallel):
   handshake/login/enter/move/chat/dialog against local stock nwserver;
   query legacy listing; go/no-go for M3.5.
2. **Full EE data set** for V0 audio/VFX: local GOG archive is inconsistent
   (key/bif mismatch); get/refresh a consistent EE data tree (Steam
   8193.37.17 or repaired GOG) — P0.4 finding, blocks V0 only.
3. **M1 NCS executor + oracle**: M1.1 loader/decode + M1.2 VM core +
   M1.3 native surface v1 + builtin miner done (`src/newnw/{ncs,nwvm,natives}.nim`,
   `reports/builtin-frequency.csv`). Next: **M1.4 oracle harness**
   (`formats/oracle-log.md`: dual-run wrapper + normalized diff, `newnw
   verify`), **M1.5 fixture assertions** (`PRC8_Tester` OnModuleLoad chain),
   and grow natives on demand from the miner ranking.
4. **M1 priorities from feature audit**: 2DA lookup natives (Get2DAString in
   63 projects), NWNX_* call handling (55 projects), EE builtins (NUI 50
   projects, GetObjectUUID, JsonParse, VisualTransform).
5. **Corpus issues to revisit**: 4 projects fail pack (missing Mod_StartArea:
   Alangara, Ancordia, AOC, BeyondTheCage), 2 nasher projects lack src
   (LordsOfDarkness, Shadohaunt), 26 source_only dirs.

## Later
- M1 NCS executor design — start from `../nwn` asm/disassembler semantics.
- PRC8 2DA inventory: which tables the class system actually reads
   (cls_feat_*, classes.2da, spell tables) → schema coverage list.
- Asset completeness check: data/base vs full EE install (M4 dependency).
- **Legacy protocol bridge spike (timeboxed):** handshake/login/enter/move/
  chat + one dialog against local docker stock nwserver; message tables from
  RE; exit criteria scope M3.5.
