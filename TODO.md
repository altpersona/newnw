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

## Next build items (P0 remaining → M0)
1. **P0.3 PRC8 artifacts**: all 10 required `prc8_*.hak` + `prc8_consortium.tlk`
   exist in `~/.local/share/Neverwinter Nights/{hak,tlk}` — record artifact
   paths/sizes in a manifest for the import stack.
2. **P0.4 asset census**: `data/base` vs local EE data (audio/SEF/VIS/movies)
   → report; correct docs.
3. **P0.5 oracle instrumentation spec** + pin nwnxee docker image.
4. **P0.6 legacy protocol spike** (fixed session budget, parallel).
5. **M0.2 resman stack v1**: layers (base, hak, module, override,
   development), priority tests, layer signatures/dates.
6. **M0.3 content DB schema v0** (`formats/content-db.md`, tests).

## Later
- M1 NCS executor design — start from `../nwn` asm/disassembler semantics.
- PRC8 2DA inventory: which tables the class system actually reads
   (cls_feat_*, classes.2da, spell tables) → schema coverage list.
- Asset completeness check: data/base vs full EE install (M4 dependency).
- **Legacy protocol bridge spike (timeboxed):** handshake/login/enter/move/
  chat + one dialog against local docker stock nwserver; message tables from
  RE; exit criteria scope M3.5.
