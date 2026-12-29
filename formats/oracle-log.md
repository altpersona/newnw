# Oracle log specification (M1)

_Status: 2026-12-26, P0.5 prototype verified on `PRC8_Tester`._

The oracle is the real NWN:EE engine (`nwnxee/unified`) running a module
headless; its semantic event log is diffed against `newnw verify <fixture>`.
This file defines the capture, normalization, and diff contract.

## Pinned runtime

- Image: `docker.io/nwnxee/unified:build8193.37.17`
  digest `sha256:47bc9e7edcebcfee2a6040cb3fbc492ff0e38d7d4292f4d2f655f846b82f30a5`
  (build 8193.37-17, linux/amd64).
- Mounts (read-only):
  - local EE user data `hak/` → `/nwn/home/hak`
  - local EE user data `tlk/` → `/nwn/home/tlk`
  - fixture modules dir (`../prc/PRC8/nwn/nwnprc/trunk/CompiledResources`) →
    `/nwn/home/modules`
- Env: `NWN_MODULE=<module>`, `NWN_TAIL_LOGS=y`, `NWN_PUBLICSERVER=0`,
  `NWN_MAXCLIENTS=1`, passwords dummy.
- Launch: `docker run --rm ...` with a wall-clock timeout
  (`ORACLE_SECS`, default 25); server stops with SIGTERM/`Server shutting
  down`.
- Reproducer: `tools/oracle/run_smoke.sh [out.log]`.

## Capture channel

Use **only** `NWNX_ServerLogRedirector` lines
(`<level> [HH:MM:SS] [NWNX_ServerLogRedirector] [<file>:<line>] (Server) <msg>`).
The raw NWN log tail (`NWN_TAIL_LOGS=y`) and container shell output carry
the same lines a second time / with shell noise and are ignored.

`tools/oracle/normalize.py <log> -o <events.jsonl>`:
- strips ANSI/CR, timestamp, and NWNX prefix;
- drops header lines (`Messages for:`, date, dashes);
- drops load-time noise substrings: `Module 2da cache fingerprint`,
  `Starting/Unable to load 2da cache object`, `RunLookupLoop`,
  `RunNextLoop`, `MakeLookupLoop`, `FileEnd for`, `Loading module`/`Module`,
  `Loading NWN resources/Plugin/NWScript`, `Deleting composite bonus list`;
- collapses consecutive duplicates;
- emits `{"seq": N, "event": "<text>"}`.

## Event model

- `seq`: 0-based ordinal in the canonical event stream.
- `event`: normalized text of the engine/script log line.
- M1 grows this schema (optional fields: `kind`, `script`, `object`,
  `args`) once script-level events are emitted deliberately via PrintString
  family (covered events) and, if needed, NWNX_Events subscriptions.
- **Covered events** = events the fixture actually emits through the above
  channel; the M1 gate is a clean diff on covered events, not on engine
  load internals.

## Determinism rules

- M1 tests avoid wall-clock/RNG-dependent paths; load-time cache/order
  noise is excluded by the filters above.
- M2 statistical comparisons (round counts, damage distributions, XP totals)
  use either a hooked fixed seed or distribution comparison with annotated
  tolerance — not exact log diff.
- Divergences are bugs unless explicitly listed in the fixture's annotation
  file (`tests/corpus/<fixture>/annotations.jsonl`, format defined with M1
  harness: expected side, seq/regex, reason).

## Fixture assertions (M1.5)

- `tests/corpus/PRC8_Tester/assertions.json`: `fixture` (name),
  `module_file`, `entry_script` (`hif_onmoduleload`), `covered_events`
  (exact event strings), `notes`.
- Run: `newnw fixture run --assertions tests/corpus/PRC8_Tester/assertions.json
  [--root data/base] [--hak-dir <dir>] [--module <path>] [--entry <script>]
  [--two-da-db data/db/prc8.sqlite] [--oracle-log <path>] [--jsonl]`.
- Execution: `ScriptHost` resolves `ExecuteScript` resrefs through the layer
  stack (base + PRC8 haks + module), supplies logging natives
  (WriteTimestampedLogEntry/PrintString → ctx.logs), 2DA lookups from the
  content DB, no-ops for SendMessageToPC/FloatingTextStringOnCreature, and
  stops gracefully at unimplemented natives (errors/stoppedAt recorded).
- Covered-event diff: both sides are normalized and filtered to
  `covered_events` before `diffEvents`.
- Verified 2026-12-28: chain `hif_onmoduleload → ExecuteScript("prc_onmodload")
  → WriteTimestampedLogEntry("PersonalSwitch Running")` emits the covered
  event; with the nwnxee smoke log: `covered_events: oracle=1 newnw=1`,
  `status: clean`, exit 0. Next stop (on demand): DelayCommand #7.
- Coverage grows with natives (miner CSV) and new assertion entries; do not
  add events to `covered_events` until the newnw side can emit them.

## Harness (M1.4)

- Newnw side: `newnw script run <file.ncs> [--jsonl] [--module-name N]
  [--module-tag T] [--area-name N] [--area-tag T]` runs an NCS image in the
  VM with V1 natives and default module + area objects, emitting captured
  log events (`ctx.logs`) as lines or `{"seq","event"}` JSONL.
- Normalization (`src/newnw/oracle.nim`, mirrors `tools/oracle/normalize.py`):
  oracle side keeps only NWNX_ServerLogRedirector lines, strips the prefix,
  drops headers (`Messages for:`, date lines, dashes) and load-time noise,
  collapses consecutive duplicates; newnw side strips surrounding whitespace
  and drops empty lines (`normalizeEvents`).
- Diff: `newnw verify --ncs <file.ncs> --oracle-log <path>
  [--annotations <path>] [module/area options]` prints oracle/newnw event
  counts, `status: clean|DIFF`, and an LCS report (`- oracle:` / `+ newnw:`);
  exit 0 clean, 1 diff, 2 usage. `newnw script run --jsonl` gives the same
  events as JSONL for tooling.
- Annotation file: JSONL, one object per tolerated event:
  `{"contains": "<substring>", "side": "oracle|newnw|both", "reason": "..."}`.
  Matching events are dropped from that side before the diff (e.g. float
  formatting differences while parity work is pending).
- Verified 2026-12-27: synthetic clean match → exit 0; missing-event mismatch
  → `status: DIFF` exit 1; same mismatch + annotations → clean exit 0; real
  captured oracle smoke log vs a toy script shows expected startup-event
  diff (4 oracle events vs 4 newnw print events). 37/37 tests total.

## Prototype result (2026-12-26)

- Container booted build 8193.37-17, loaded `PRC8_Tester` with the 10 PRC8
  haks + `prc8_consortium.tlk`, ran the module's OnModuleLoad/2DA loops
  (`PersonalSwitch Running`, `Removing old PRC version databases` from
  module scripts), and shut down cleanly on timeout.
- Two independent runs (30s and 22s timeouts) normalized to the identical
  4-event stream: `PersonalSwitch Running`, `NWNxEE detected.`,
  `Removing old PRC version databases`, `Server shutting down`.
- Diff check (2 lines):
  `python3 tools/oracle/normalize.py a.log -o a.jsonl && python3
  tools/oracle/normalize.py b.log -o b.jsonl && diff a.jsonl b.jsonl`
  → exit 0.
- Remaining for M1: deliberate covered-event emission from fixture scripts
  (PrintString family), optional NWNX_Events hooks, and `newnw verify`
  wrapping the mirrored-word command on the newnw side.

## M2.9 combat statistics and oracle stat comparison

### Stats model (`src/newnw/stats.nim`)

`World.stats: CombatStats` accumulates a run's combat statistics during the
event loop:

- `rounds`: distinct combat rounds in which at least one combat turn ran
  (`combatTurn` records round index `simMs div RoundMs`);
- `attacks`, `hits`, `misses`, `crits`, `kills`: recorded in `performAttack`
  around `resolveAttack`/`applyDamage`/death; `kills` increments on a combat
  death;
- `damageSamples`: applied damage per damaging hit (`applyDamage.applied`);
  `damageTotal` and `damageByType` (DAMAGE_TYPE_* -> applied total);
  `roundDamage`: total applied damage per combat round (index matches the
  round opened by `recordRound`);
- `xpTotal`: net XP delta from `GiveXPToCreature`, `SetXP` (via
  `EngineCtx.onXpGained`) and module journal final-entry XP.

Serialized as `newnw-stats-v1` JSON (`toJson`/`statsFromJson`):
`format`, `rounds`, `attacks`, `hits`, `misses`, `crits`, `kills`,
`damageTotal`, `damageSamples`, `damageByType` (string keys),
`roundDamage`, `xpTotal`. Stats are transient run data, not saved.

Summary metrics (`summarize`) evaluate `damage` and `roundDamage`
distributions (count, total, mean, population stdDev, min/max, nearest-rank
p10..p90, histogram bucket shares over `bucketBase`/`bucketWidth`), plus the
integer counters and totals.

### Annotated tolerance comparison

- Metrics are compared by `compareSummaries` (summary JSON) or
  `compareHistograms` (any two distributions, used for the dice probe).
  Metric names: `rounds`, `attacks`, `hits`, `misses`, `crits`, `kills`,
  `damageTotal`, `xpTotal`, `damage.<stat>`, `roundDamage.<stat>`, with
  `<stat>` = `count|mean|stdDev|min|max|p10|p25|p50|p75|p90` or
  `bin.<lo>-<hi>` (share of samples in that bucket).
- Without an annotation a metric must match exactly (`|delta| <= 1e-9`).
  Annotations are JSONL lines:
  `{"metric": "<name|prefix*>", "abs": 0.0, "rel": 0.0, "side": "both|newnw|oracle", "reason": "..."}`
  (`reason` required, tolerances non-negative, `side` defaults to `both`;
  first matching annotation wins). Allowed delta is
  `max(abs, rel * |reference|)`.
- `newnw stats compare <observed.json> <reference.json>
  [--annotations <jsonl>] [--side <name>] [--damage-bucket N]
  [--round-bucket N]` prints one line per metric (`OK`/`FAIL`, annotated
  reason) and `status: clean|DIFF`; exit 0 clean, 1 divergence.

### Oracle dice probe (dual-run)

- `tests/fixtures/stats_probe.nss` compiled with the official compiler to
  `stats_probe.ncs` emits two lines via `WriteTimestampedLogEntry`:
  `NWNSTATS d20 2000 <c1>..<c20>` (2000 `d20()` rolls) and
  `NWNSTATS dmg 2000 <c4>..<c9>` (2000 `1d6()+3` rolls, i.e. a 1d6 weapon
  damage distribution). The same compiled NCS runs in the oracle module and
  in newnw's VM.
- `tools/oracle/stats_probe.sh` unpacks the fixture module, injects
  `nw_stats_probe.ncs`, points `hif_onmoduleload` at it, runs the pinned
  nwnxee image, normalizes with `normalize.py`, and writes the NWNSTATS
  events to `tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl`.
- Captured 2026-12-28 (oracle baseline committed): d20 counts sum 2000,
  dmg counts sum 2000. `tests/stats_tests.nim` runs the probe in a newnw
  `World`, compares both distribution pairs against the oracle baseline with
  `tests/corpus/PRC8_Tester/stats_annotations.jsonl` (2000-sample noise
  tolerances, reasons recorded), and checks the comparison fails without
  those annotations. Full engine round-count/XP dual-run against the oracle
  awaits a combat-capable oracle fixture module; the comparison harness and
  `CombatStats` schema are the contract for it.

### Oracle combat dual-run (combat_probe)

- Fixture: `tests/fixtures/combat_probe/` holds shared compiled scripts
  (`nw_cp_main/attacked/damaged/death.nss/.ncs`), creature templates
  `nw_cp_duelist.utc` / `nw_cp_target.utc`, weapon `nw_cp_sword.uti`, and
  GIT `nw_cp.git`. Sheet: Fighter 5 (BAB 5), STR 20 (+5), DEX/CON/INT/WIS/CHA
  10, Human, short sword (1d6+5, 19-20/x2); AC 10, attack bonus +10. A normal
  hit deals 6..11 and a confirmed crit 12..22, so crits are identifiable
  from damage alone. `nw_cp.git` places 8 duelist pairs (`nwcp_aN`/`nwcp_dN`,
  5000 HP each) plus a kill pair (`nwcp_ka` vs 12-HP `nwcp_kd`).
- Module build: `tools/oracle/combat_probe.sh` extracts `PRC8_Tester.mod`
  to a temp dir, `combat_probe_build.py` writes the fixture binaries and a
  minimal module (module.ifo with only `Mod_OnModLoad=nw_cp_main`, empty hak
  list/heartbeats; `limbo001` area files from the seed; our GIT/templates/
  scripts), runs `run_smoke.sh` for `ORACLE_SECS` (default 100), normalizes,
  filters `NWNCOMBAT` events and writes
  `tests/corpus/PRC8_Tester/oracle_combat_probe.jsonl`.
- Scripts: `nw_cp_main` seeds `nwcp_hp` locals and pairs every creature
  with `AssignCommand(a, ActionAttack(d))` both ways; `nw_cp_attacked` logs
  `NWNCOMBAT attack <attacker> <self>` per attack attempt; `nw_cp_damaged`
  logs `NWNCOMBAT hit <attacker> <self> <hpDelta> <GetTotalDamageDealt>`;
  `nw_cp_death` gives the killer 150 XP and logs before/after XP.
- Oracle behaviours observed (2026-12-28): `GetTotalDamageDealt` equals the
  per-hit HP delta (the triggering damage event, not a lifetime total);
  OnDamaged does **not** fire for the killing blow, so a death contributes
  one hit (`hits += deaths`) and an XP award of 150 but no damage sample.
- Oracle summary reconstruction (`oracleCombatStats` in
  `tests/stats_tests.nim`): endurance-round count `R` is the minimum attack
  count over the `nwcp_aN`/`nwcp_dN` creatures (a timeout-cut partial round
  is dropped per attacker); `rounds = R`; `hits = recordedHits + deaths`;
  `misses = attacks - hits`; `damageSamples` = logged hit deltas;
  `crits` = recorded hits with damage >= 12; `roundDamage[r]` sums hits by
  the attacker's attack ordinal `r` (all creatures start in round 1).
  Captured baseline: 18 rounds, 291 attacks, 281 hits (incl. kill), 1 kill,
  XP 150, 280 damage samples, 27 identifiable crits, `roundDamage` mean
  146.8.
- Newnw side: `runCombatProbeWorld` loads the same GIT/templates/UTI and
  the same compiled NCS from the fixture dir with base-game rules
  (`applyCreatureSheet` in `space.nim`), runs `nw_cp_main` on module load,
  `advance(0)` to flush the queued `AssignCommand/ActionAttack` actions, then
  advances `R` rounds. `CombatStats` is compared to the oracle summary with
  `tests/corpus/PRC8_Tester/combat_annotations.jsonl` (sampling tolerances;
  the killing blow's damage is absent from the oracle samples and its crit
  status is unknown). The fixture log is also cross-checked:
  `GetTotalDamageDealt` in newnw equals the applied damage samples in order.
- Fix found by the dual-run: newnw's `GetTotalDamageDealt` /
  `GetDamageDealtByType` returned lifetime totals; they now report the last
  damage event (`CombatState.lastDamageTotal` / `lastDamageTaken`) to match
  the oracle.
