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

## Next build items (P0 remaining → M0)
1. **P0.6 legacy protocol spike** (fixed session budget, parallel):
   handshake/login/enter/move/chat/dialog against local stock nwserver;
   query legacy listing; go/no-go for M3.5.
2. **Full EE data set** for V0 audio/VFX: local GOG archive is inconsistent
   (key/bif mismatch); get/refresh a consistent EE data tree (Steam
   8193.37.17 or repaired GOG) — P0.4 finding, blocks V0 only.
3. **M0.2 resman stack v1** — done 0.2.0: layers, priority tests,
   signatures/dates (`formats/resman.md`); engine-verify layer order at M0
   gate.
4. **M0.3 content DB schema v0** — done 0.3.0 (`formats/content-db.md`).
5. **M0.4 importers** — done 0.4.0 (`newnw import`; GFF/2DA/TLK + module
   pipeline; `reports/import-check-2026-12-26.md`).
6. **M0.5 CLI + query surface** — done 0.5.0 (`formats/cli.md`:
   query/db info/layers/dump).
7. **M0.6 corpus prep + full-corpus import + feature audit** (remaining M0).

## Later
- M1 NCS executor design — start from `../nwn` asm/disassembler semantics.
- PRC8 2DA inventory: which tables the class system actually reads
   (cls_feat_*, classes.2da, spell tables) → schema coverage list.
- Asset completeness check: data/base vs full EE install (M4 dependency).
- **Legacy protocol bridge spike (timeboxed):** handshake/login/enter/move/
  chat + one dialog against local docker stock nwserver; message tables from
  RE; exit criteria scope M3.5.
