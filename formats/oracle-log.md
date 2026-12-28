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
