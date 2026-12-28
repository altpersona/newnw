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

## Next build items (M1 complete; M2 + P0.6 next)
M1 is done (5/5): NCS loader/VM, native surface v1 + miner, oracle harness,
fixture assertions (OnModuleLoad chain covered event clean).

1. **P0.6 legacy protocol spike** (fixed session budget, parallel).
2. **Full EE data set** for V0 audio/VFX (P0.4 finding, blocks V0 only).
3. **M2 d20 sim core**: M2.1 world/time (objects, areas, clock/rounds,
   heartbeat, events), then characters/classes (PRC8 native), combat,
   effects, items/inventory, script bridge/save+BIC, space/pathfinding
   (WOK/PWK/DWK), interaction (DLG, merchants, rest/death, henchmen),
   oracle stat comparison.
4. **Grow natives on demand** from `reports/builtin-frequency.csv` and
   fixture chain stops (next: DelayCommand #7, 2DA string lookups #710 wired
   to content DB, events/module scripts).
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
