# DEV_NOTES — newnw

_Last updated: 2026-12-28_

## What this is
A ground-up replacement runtime for Neverwinter Nights (2002 / Aurora Engine):
new server + new client, consuming the original game's content. Keep the look
and feel — it lives in the assets (MDL/PLT, TLK, UI art, camera feel), not the
engine — while dropping Aurora's engine limits. PRC8 content (prc/PRC8, 5,192
.nss sources) imports as first-class native content, not a hak-overlay
workaround.

## User decisions (2026-10-08, charter session)
- **End state: full new engine, new client + new server.** Stretch, explicitly
  wanted: reuse the existing NWN:EE server wherever possible — as test oracle
  for sure, as a live protocol-bridge backend if RE (nwserver_re) bears out.
- **Compatibility bar: content matters, format does not.** Modules and PRC8
  get imported/converted into newnw's native schema; drop-in byte-compat of
  .mod files is NOT a requirement. Behavioral fidelity of the content IS.

## User decisions (2026-12-26)
- **Override/dev folders remain live content.** Players can drop files (e.g.
  a .2da) into override/ or the dev folder and have the game use them during
  play, as the original engine does — these are resman layers, not import-only
  inputs. With the SQL content DB: session-start scan/refresh imports changed
  layers into the session view; original files stay canonical.
- **Session content menu.** A player-facing menu section lets players choose
  which imported content is active in a given session.
- **Content signatures + dates.** Imported content is tracked by signature
  (content hash) + source date to organize imports and detect change/staleness
  (provenance surfaced in the menu).
- **Maximum legacy compatibility; legacy-server connect is the prize.** Be as
  compatible with the NWN:EE ecosystem as possible. The big win (user,
  2026-12-26) is newnw client ↔ legacy EE nwserver; the reverse direction
  (EE client ↔ newnw server) stays the PW-strangler path. M3.5 protocol
  bridge is promoted from optional stretch to a planned compatibility track,
  gated on a timeboxed protocol spike.
- **Legacy key identity imported directly; verification pluggable.** Read the
  EE-compatible `cdkey.ini` (key + public-key derivation, duplicate-key rule,
  script-visible public key) so a newnw client can present the player's owned
  key to legacy servers. Online ownership verification (Beamdog master-server
  key-authentication, Steam/GOG tickets) is an optional external auth
  provider — never a core-play dependency; server-local accounts remain the
  baseline.
- **Target scope: solo + friends, non-commercial.** Personal play and a small
  private server for friends (T1/T2). Not a public PW, not a commercial
  product — no monetization/commercial distribution; T3/PW-scale ops becomes
  optional/later, not the bar.
- **BIC import in scope.** Existing NWN character files (BIC) must import
  into the new save format.
- **Fixture = PRC8_Tester.mod**
  (`../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod`, 3.5 MB,
  292 resources, 16 areas, 53 nss) as the M0/M1 base fixture; verify its
  hak/TLK deps in P0.2.
- **Content DB defaults confirmed:** content DB is derived/rebuildable (no
  migrations; schema change = re-import); two DBs — one content SQLite +
  one server-state DB (user left the count to us); generic 2DA cells + typed
  views; resman priority verified against the real engine.
- **Server listing follows legacy (user 2026-12-26).** Compatible with the
  legacy nwserver means using the existing NWN:EE server listing service
  (Beamdog master server) the way the original does: newnw client queries it
  for the server browser; newnw server registers there when compatible/
  authorized (server key). Direct connect remains the fallback. No newnw-run
  listing service unless the legacy one disappears (external-service risk).
- **Renderer stack: bgfx-lean via C bindings (user 2026-12-26).** Scope is
  classic-parity + additive lighting only (no raytracing/asset modernization
  before the graphics future fork). Firewalled fallback: C++ render core if
  Nim binding pain exceeds build cost.
- **Windows builds: GitHub Actions (user 2026-12-26).** Windows-hosted runner
  builds the client; Linux dev local.
- **Graphics modernization = future fork; core systems first.** Focus is the
  core systems upgrade for the prime target (engine limits gone, sim/content
  fidelity, MP/PW). Regenerated/improved art, raytracing and "look 2027" are
  parked as a future fork to scope after the core works; v1 visuals stay
  classic-parity + additive lighting/shadows (AV law).

## Relationship to prior work
- `../nwn/` — Nim, self-contained neverwinter.nim merge: GFF/ERF/KEY/2DA/TLK,
  NCS compile + disassemble. newnw's importers build on it. Built binary at
  `../nwn/bin/nwn`.
- `../prc9/` — proved which Aurora limits bite (255-class cap, client-bound
  sheet labels, ELC fights, session-scoped state, dead headless Get2DAString).
  newnw removes those at the root. prc9 is NOT migrated; it is the reference
  for what native classes must cover.
- `../prc/` — ~80 PRC8-merged modules: the fidelity test corpus.
- `../prc/PRC8/` — full source (3.0 GB SVN trunk): 2das, tlk, gfx, scripts.
- `../nwserver_re/` + `../ghidra/` — server binary RE groundwork; material for
  the protocol bridge (planned compatibility track, ROADMAP M3.5).
- **Hard rule (carried from prc9): nothing on .22 without explicit named
  per-action approval. All dev/testing on local docker (lan-124).**

## Architecture stance (settled)
- **Language: Nim**, reusing `../nwn/` as a dependency (vendor when wiring).
  Renderer/client stack decided at the client milestone (lean bgfx); not now.
- **Content pipeline, not a compat runtime** — for *data*: GFF→structs,
  2DA→data (no row caps), TLK→strings. Corpus is the regression set;
  re-import is cheap. Art/audio is the deliberate exception (next bullet).
- **AV direct import (user, 2026-10-08).** Art and all audio-visual content
  imports as near directly as the formats allow: renderer/mixer consume
  MDL/PLT/SEF/TGA/DDS/BMU/WAV natively; original files stay canonical —
  derived GPU/audio caches are disposable and rebuildable, never hand-edited;
  transcoding only at device boundaries and lossless; modern
  lighting/shadows/post are additive with a classic-parity reference mode.
- **SQL content DB (user, 2026-10-08).** Everything data-shaped lands in a
  modern SQL DB: SQLite for content (schema-versioned, migrations, queryable
  via `newnw import`); a separate server-state DB at runtime for
  players/vaults/campaign vars (SQLite first, Postgres option at PW scale).
  AV-law boundary: art/audio bytes stay canonical files; DB rows reference
  them; derived data (navmesh etc.) is disposable cache, rebuildable.
- **Scripts: NCS semantics executed, not rewritten.** The behavior of the 5k+
  PRC scripts and every module's scripts IS the content. Clean NCS executor
  first; import-time transpile to native IR is an option once fidelity is
  proven against the oracle. Never hand-port.
- **Classes / races / spells are data.** No 255 cap, no chassis hack, no ELC
  war — the entire class of problems prc9 exists to fight does not exist here.
- **Verification oracle = dual-run**: same module, headless, local docker
  nwnxee server vs newnw; diff event logs. Starts paying at M1. Spec:
  `formats/oracle-log.md`; pinned `nwnxee/unified:build8193.37.17`
  (digest 47bc9e7e…); `PRC8_Tester` smoke + deterministic 4-event diff
  verified 2026-12-26 (`tools/oracle/`).
- **Base game data: `data/base/`** (extracted 2026-10-08 from local
  nwnxee/unified:latest image: `data/nwn_base.key` + pkg0–19.bif, `lang/en`,
  `bin/linux-amd64` binaries). Verified readable via
  `../nwn/bin/nwn resman grep --root data/base -p classes` → resolves
  `classes.2da`. Census 2026-12-26 (`reports/asset-census.md`): 236 MB, 99,857
  resources, art present (mdl/tga/dds/wok/plt) but **0 audio, movies, SEF,
  VIS, MDB** — a consistent full EE data set is needed before V0, not M4.

## What falls away / what stays
- Falls away: class/level/2DA caps, area size limits, script VM speed and
  tooling, fixed-function renderer (real lighting/shadows/LOD — additive,
  with classic render mode kept as the parity reference), walkmesh limits,
  memory limits, netcode, save format.
- Stays until asset work (separable, later): 10 m tile grid, legacy poly
  counts, PLT tinting.

## Scheduled development (2026-12-28) — scripted sessions

Follows the cyber_game procedure: scripted headless sessions replace ZCode
automation. `Tools/session_chain.sh` decides with `Tools/session_due.sh` and
starts `Tools/session_run.sh <zai|ocgo>`; a **5-minute gap** (`SESSION_GAP_S=300`)
separates one segment's end from the next check/start.

- **Pools (Z.ai first):** `zai` = headless Claude Code via the `claude-glm`
  lane (currently GLM-5.4 through the zai proxy) when `Tools/zai_quota.sh`
  verdict is GO with ≥300 credits of room before the window wrap-up mark,
  outside peak (Mon–Fri 01:00–05:00 EST) and not within 30 min of it.
  `ocgo` = headless Claude Code on the OpenCode Go lane
  (`opencode-go/deepseek-v4.1-flash` from `~/.claude/settings.json`), run when
  Z.ai is closed/at peak, gated by Go's monthly/rolling/weekly usage meters
  (<99%, session allowance 0.6% of monthly, killed at 99%).
- **Budgets:** same knobs as cyber_game: repo pacing 1,700 credits per 5-hour
  window, Z.ai session budget 1,000 credits (wrap-up at 75% of window),
  context handoff ~100k; `Tools/segment_prompt.md` is the standing prompt
  (M2 next, tests/version/docs/commit/push per segment, no .22, no money).
- **Chain:** `Tools/session_chain.sh --check|--arm|--status`;
  `--arm` installs the hourly backstop `newnw-sessions.timer`
  (`Tools/newnw-sessions.{timer,service}` → `~/.config/systemd/user/`) and
  schedules the first check; transient `newnw-next-*.timer` timers chain the
  next check 5 min after a session ends. `Tools/session_stop.sh` stops the
  schedule (`--kill` ends a running session now).
- **State (gitignored `Saved/`):** `Saved/segment.state` (pool, seq,
  allowance, spend, carry, stall counters), `Saved/segment.lock` (atomic
  one-session lock + lease), `Saved/segment_runs.log`, transcripts under
  `Saved/session_logs/`. `Tools/segment_gate.sh` is the entry gate for a
  session; `Tools/session_usage.py` prices transcripts from the Z.ai plan and
  OpenCode Go rates.
- **Why not ZCode automation:** ZCode `CronCreate` cannot chain itself
  (prompt contract forbids creating/scheduling automations), and a fixed
  30-minute cadence ignores real completion and quota/peak state. These
  scripts are the project's own equivalent of cyber_game's
  `Tools/session_*.sh`.

## Milestones
Authoritative plan-of-record: **ROADMAP.md** (workshop draft v1, 2026-10-08).
Execution breakdown (work packages, acceptance checks, kickoff sessions):
**ACTION_PLAN.md** (2026-12-26).
Summary: M0 content root → two parallel tracks (runtime: M1 NCS VM + oracle,
M2 d20 sim, M3 server/MP; visuals: V0 asset viewer → V1 renderer → V2 UI) →
M4 integration → M5 production hardening. M3.5 protocol bridge = planned
legacy-compatibility track (newnw client ↔ legacy nwserver priority;
spike-gated, see ROADMAP). Continuous threads: PRC8-native completion,
oracle/corpus regression, native-surface growth. Fact baked in from the
2026-10-08 audit:
`../nwn` covers data formats only — MDL/WOK/PLT art-format parsers are
greenfield (V0 exists to kill that risk early).

## Risks (honest)
- **Scale**: long solo shape even well-positioned (xoreos is the
  cautionary tale). Mitigation: strangler milestones, each independently
  verifiable against the oracle.
- **NCS semantic fidelity**: ~1k builtins ARE the rules engine. Mitigation:
  dual-run oracle + corpus regression; grow natives on demand.
- **Look-and-feel is taste work**: renderer parity needs the user looking at
  builds from M4 on.
- **Legal line**: assets are owned copies; personal/server play fine; no
  asset redistribution. PRC8 license: `../prc/PRC8/LICENSE`.


## Handoff (2026-12-28, segment #15)

Oracle combat dual-run capture complete (0.24.0) — M2.9 follow-through, plus
GIT/template creature sheet loading and a damage-native semantics fix.
Delivered:
- `tests/fixtures/combat_probe/`: shared fixture sources and binaries —
  compiled NCS `nw_cp_main` (AssignCommand ActionAttack both ways for 8
  duelist pairs + kill pair; seeds `nwcp_hp` locals), `nw_cp_attacked`
  (`NWNCOMBAT attack <att> <self>`), `nw_cp_damaged` (`NWNCOMBAT hit <att>
  <self> <hpDelta> <GetTotalDamageDealt>`), `nw_cp_death` (GiveXP 150 +
  before/after), UTC `nw_cp_duelist` (Fighter 5, STR 20, short sword, 5000
  HP) / `nw_cp_target` (12 HP), UTI `nw_cp_sword` (base item 0), GIT
  `nw_cp.git` (16 duelists + `nwcp_ka`/`nwcp_kd`). Normal hit 6..11, crit
  12..22 (disjoint, crits observable from damage alone).
- `tools/oracle/combat_probe.sh` + `combat_probe_build.py` +
  `filter_events.py`: extract PRC8_Tester seed in temp, regenerate fixture
  GFF binaries, build minimal module (only `Mod_OnModLoad=nw_cp_main`; no
  haks/heartbeats; limbo001 area files), run pinned nwnxee (`ORACLE_SECS`
  default 100), normalize+filter → `tests/corpus/PRC8_Tester/
  oracle_combat_probe.jsonl` (baseline: 18 rounds, 291 attacks, 281 hits,
  1 kill, XP 150, 280 damage samples, 27 identifiable crits, roundDamage
  mean 146.8). Oracle observations: OnDamaged does not fire on the killing
  blow (death adds 1 hit, no damage sample); `GetTotalDamageDealt` ==
  per-hit HP delta.
- `tests/stats_tests.nim`: `oracleCombatStats` rebuilds oracle `CombatStats`
  (R = min attack count over endurance tags, partial timeout round dropped;
  `roundDamage` by attacker attack ordinal); `runCombatProbeWorld` loads the
  same fixture files with base-game rules, runs `nw_cp_main`, `advance(0)`
  flushes queued actions, advances R rounds; compares with
  `tests/corpus/PRC8_Tester/combat_annotations.jsonl` via
  `compareSummaries`. Asserts rounds/kills/xp exact, script log
  `GetTotalDamageDealt` == `CombatStats.damageSamples`, strict comparison
  fails without annotations. 2 new tests; 219/219 full suite.
- `src/newnw/space.nim`: `applyCreatureSheet` (shared by `loadAreaObjects`
  and `spawnCreatureTemplateAt`) populates Character abilities/alignment/
  feats/classes/size (`Rules.sizeCategoryForRace` from appearance.2da) and
  HP (`HitPoints/CurrentHitPoints`, fallback `HP/CurrentHP`), and equips
  `Equip_ItemList` `.uti` items by struct-id bit slot; creature GIT
  positions read `XPosition/YPosition/ZPosition` + X/YOrientation (fallback
  X/Y/Z Bearing); `loadAreaObjects` takes `rules`.
- `src/newnw/combat.nim` + `world.nim` + `natives.nim`: `CombatState.
  lastDamageTaken/lastDamageTotal` (transient, reset per damage call);
  natives 344/345 now return the triggering damage event (oracle OnDamaged
  semantics) rather than lifetime totals; combat test updated.
- Docs synced: `formats/oracle-log.md`, `formats/space.md`,
  `formats/combat.md`.

Verification: full `nim c -r tests/all.nim` green (219/219); oracle capture
reproduced via `tools/oracle/combat_probe.sh`; newnw fixture run verified
through tests.

Next up: M3 gate wall-clock runs (72 h soak in tmux/systemd + 2-client LAN
co-op; harness ready, tracked in TODO). Parallel open items unchanged: P0.6
legacy protocol spike, full-EE data refresh for V0, grow natives on demand
(#1151, #513, #197; scripts mod_events, hd_o0_heartbeat). Deferred from
M3.2 unchanged.
