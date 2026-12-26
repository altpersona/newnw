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

## Next build items (M0 — content import)
1. **Wire `../nwn/` as dependency** (or vendor the parsing subset) so newnw
   code reads key/erf/gff/twoda/tlk directly; hello-world binary loads
   data/base resman.
2. **Typed schema v0**: module.ifo / ARE / UTC structs from GFF; 2DA + TLK
   loaders, no row caps.
3. **`newnw import <module>`**: resman stack = data/base + PRC8 haks
   (../prc/PRC8) + module ERFs + live override/dev layers → typed content DB;
   content signatures + source dates per layer; session view from selected
   layers; dump counts + spot-check against `../nwn` toolchain output.
4. **Corpus fixture**: pick one small PRC8-merged module (candidates in
   ../prc/) as the M0/M1 regression target + assertion set.

## Later
- M1 NCS executor design — start from `../nwn` asm/disassembler semantics.
- PRC8 2DA inventory: which tables the class system actually reads
   (cls_feat_*, classes.2da, spell tables) → schema coverage list.
- Asset completeness check: data/base vs full EE install (M4 dependency).
- **Legacy protocol bridge spike (timeboxed):** handshake/login/enter/move/
  chat + one dialog against local docker stock nwserver; message tables from
  RE; exit criteria scope M3.5.
