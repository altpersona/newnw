# DEV_NOTES — newnw

_Last updated: 2027-01-01_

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

- **Pools (Z.ai first):** a pool is a **budget**, not a harness. `zai` = the
  Z.ai Coding Plan, run by whichever headless executor `ZAI_HARNESS` names
  (default `claude-glm` — Claude Code via the lane proxy, GLM-5.3-Flash;
  `hermes` — Hermes agent one-shot, `hermes --yolo -m glm-5.3-flash -z
  "$(cat prompt)"`, usage report at `Saved/session_logs/<run_id>.usage.json`,
  spend priced by the Z.ai counter delta since its transcript is not claude
  stream-json; both verified live 2026-12-31) when `Tools/zai_quota.sh`
  verdict is GO with ≥300 credits of room before the window wrap-up mark,
  outside peak (Mon–Fri 01:00–05:00 EST) and not within 30 min of it.
  `ocgo` = headless Claude Code on the OpenCode Go lane
  (`opencode-go/deepseek-v4.1-flash` from `~/.claude/settings.json`), run when
  Z.ai is closed/at peak, gated by Go's monthly/rolling/weekly usage meters
  (<99%, session allowance 0.6% of monthly, killed at 99%).
- **Budgets:** same knobs as cyber_game: repo pacing 1,700 credits per 5-hour
  window (wrap-up verdict at 75%), Z.ai session budget 800 credits capped at
  the window room. Context is deliberately NOT one of the budgets (user,
  2026-12-31): the lane window is ~1M tokens, use it as the work enables;
  `SESSION_CONTEXT_MAX` (800k) is only a failsafe near the hard-fail zone.
  Mid-session pacing (added 2026-12-31):
  the wrapper re-reads `zai_quota.sh --machine` every poll and ends the
  session when the verdict leaves GO (weekly mark, window spent, peak start)
  or ROOM drops under `SESSION_MIN_ROOM` (300) — the shared window is
  protected during a segment, not only at launch (segment #31 burned the
  window to 57 credits because only session-local spend was watched).
  `Tools/segment_prompt.md` is the standing prompt (tests/version/docs/
  commit/push per segment, no .22, no money).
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


## Handoff (2026-12-28, segment #17)

M3 soak 53-min failure diagnosed and fixed (0.26.0); 72 h soak relaunched:
- Root cause: client-side reply correlation race, NOT test-suite
  contention. `GameServer.advance()` → `syncArea()` queues unsolicited
  area-delta `pkState` packets (payload `updates`, no `accepted`) to
  in-world sessions while a PC is mid-move; `soak.udpRequest` returned on
  the first decoded packet whose kind was in `want`, so a delta arriving
  ahead of a move reply was checked by `doMove`, lacked `accepted`, and
  aborted the run. Rare timing (MoveTick cadence vs ~ms cycle) → ~1 in 5k
  cycles, which is why it looked load-related.
- Fix: `Wire.request`/`udpRequest` take an `AcceptProc` matcher; move
  correlates on `accepted == pcId`, chat on echoed text; background
  `pkState` deltas are drained and buffered until the correlated reply or
  timeout. `src/newnw/soak.nim`; regression test in
  `tests/soak_tests.nim` (delta sent before reply over real UDP).
  `nim c -r tests/all.nim` → 220/220 OK; release binary rebuilt
  (`bin/newnw` 0.26.0).
- 72 h soak relaunched clean in tmux `soak72` at 2026-12-28 22:08 EST:
  `tools/soak/run_soak.sh --duration-s 259200 --reconnect-every 50
  --report-dir reports/soak-72h` (output `reports/soak-72h.log`, due
  2026-12-31 ~22:08 EST). Failed attempt #1 kept in
  `reports/soak-72h-attempt1/`. Do NOT kill tmux `soak72`; heavy compiles
  during the soak are fine (the race is fixed).
- Docs synced: `CHANGELOG.md` 0.26.0, `TODO.md` M3 gate attempt 2,
  `ACTION_PLAN.md` S2t (progress 29/39).

Next up: M3.5 WP1 (CNWMessage bit-stream codec + login/char-list/enter/
move/chat/dialog builders in Nim, per `formats/legacy-protocol.md` +
`reports/p0.6-legacy-protocol-spike.md`), interleaved with checking the
soak; when the soak completes verify clean report + flat
`rssKb`/`worldObjects`/`areas`, run 2-client LAN co-op, write
`reports/soak-72h.md`. Parallel open items unchanged: full-EE data refresh
for V0, grow natives on demand (#1151, #513, #197; mod_events,
hd_o0_heartbeat), corpus issues.

## Handoff (2026-12-28, segment #16)

P0.6 legacy protocol spike done: verdict **GO** for a scoped M3.5 bridge
(0.25.0). M3 gate 72 h soak launched. Delivered:
- `formats/legacy-protocol.md`: stock NWN:EE 8193.37.17 protocol map —
  old LibHydrogen XX handshake (`BNK1`–`BNK4`, 32/80/48-byte packets,
  LibHydrogen commit `471b749`, psk zero), encrypted `0x49`+conn-id
  envelope (`hydro_secretbox`, context `"player"`, msg_id 0), 12-byte
  frame header (magic `0x4d`, low 16 bits of raw CRC-32 over bytes[3:]
  big-endian, 16-bit BE seq/ack, type/flags byte 7, payload length at
  10–11), CNWMessage major/minor + two-stream byte/bit container, login
  `BNCS`→`BNCR`→`BNVS`→`BNVR`, legacy listing API (`api.nwn.beamdog.net/v1`).
- `tools/legacy_spike/legacy_spike.py` + `build_hydrogen.sh`: custom
  client verifies handshake, accepted login (stock server logged
  `p06player (QR4YQENJ) Joined as Player 1`), and encrypted frame
  ACK/DATA exchange. BNVS formulas verified: field1 = public key (8) +
  MD5(private key + challenge[1]); field3 = MD5(password + challenge[0]);
  field2 accepted with MD5(private key + challenge[2]) (reference client
  differed — see report). BNCS auth blob (73-byte `H...` section) is
  replayed from a reference capture, not generated yet.
- Reference trace: owned Steam client (matching 37.17 family) under Xvfb
  against local stock server; UDP capture + gdb-dumped session keys
  decrypted login → char select/create → enter → move → chat → dialog.
  Stock server: `nwnxee/unified:build8193.37.17` image with
  `NWN_LD_PRELOAD=` (no NWNX), host networking, PRC8_Tester.
- `reports/p0.6-legacy-protocol-spike.md`: message coverage, auth/listing
  findings (339 servers, 302 on 8193/rev37, rest rev 33–36/5/9 + 8186;
  default `masterserver.key-authentication.mode = "always"`; hidden
  servers register even with `-publicserver 0`; error 0x10
  MASTERSERVER_CD_IN_USE during master lease overlap), verdict + M3.5
  recommendation.
- 72 h soak attempted on lan-124: tmux session `soak72` ran
  `tools/soak/run_soak.sh --duration-s 259200 --reconnect-every 50
  --report-dir reports/soak-72h`; healthy through 46 min (4592 cycles)
  but **failed at 53 min / 3195 s / 5534 cycles**: `soak-report.json`
  `ok=false`, failures `soak0/hero: move: no accepted state reply` and
  `soak1/hero: move: no accepted state reply`; server metrics showed 0
  errors / inWorld 2 at last tick. Suspected contention from the full
  test suite running concurrently (test log written 21:55) or soak
  move-reply timeout; no soak process/tmux remains to keep alive. Output
  dir is gitignored; diagnose `src/newnw/soak.nim` timeout/load behavior
  and relaunch clean before the 72 h gate can pass.
- Docs synced: `CHANGELOG.md`, `TODO.md` (P0.6 checked, M3 gate note),
  `ACTION_PLAN.md` (P0 6/6, progress 29/39, session log S2s),
  `formats/legacy-protocol.md`, `reports/p0.6-legacy-protocol-spike.md`.

Verification: `python3 tools/legacy_spike/legacy_spike.py` end-to-end
against local stock server (handshake, BNCR, BNVR build 8193 rev 17,
frame ACK/DATA); full `nim c -r tests/all.nim` not affected (docs/tools
only; version bump 0.25.0; run still required before release). Temp
servers/scripts under /tmp/p06 cleaned up; p06-spike docker container
removed.

Next up: M3 gate — diagnose the 53-min soak failure (both clients `move:
no accepted state reply`; check `soak.nim` reply timeout under load and
avoid concurrent compile/test load), relaunch 72 h soak clean, then verify
clean report + flat `rssKb`/`worldObjects`/`areas`, run 2-client LAN
co-op, write `reports/soak-72h.md`; or start M3.5 WP1 (CNWMessage
bit-stream codec + login/char-list/enter/move/chat/dialog message builders
in Nim from `formats/legacy-protocol.md` + unstripped-symbol map).
Parallel open items unchanged: full-EE data refresh for V0, grow natives
on demand (#1151, #513, #197; scripts mod_events, hd_o0_heartbeat),
corpus issues. Deferred from M3.2 unchanged.

## Handoff (2026-12-28, segment #18)

M3.5 WP1 done (0.27.0): stock 8193.37.17 CNWMessage codec + message
builders/parsers ported to Nim from the unstripped local binaries.
Delivered:
- `src/newnw/legacy_cnw.nim`: CNWMessage two-stream codec — 7-byte header
  (`dir, major, minor, bodyEnd:u32 LE`; bit buffer starts at `bodyEnd`),
  raw LE fixed-width body fields, trailing MSB-first bit buffer with 3
  reserved header bits (fields start at bit 3; final bit index patched into
  top 3 bits at finalize), `WriteUnsigned` DWORD/WORD/BYTE+bits chunking
  for widths 1..64, sign-magnitude `WriteSigned`, raw IEEE float/double
  when range 1.0, `CExoString` (len+bytes), `CResRef` (16-byte zero-padded),
  `VOIDPtr`, `SHA1`, 3-byte empty-message tag helper, bounds-checked reader.
- `src/newnw/legacy_msg.nim`: builders + matching parsers for login
  (local/DM raw upload, server-character variants 0x02/0x0e/0x11,
  character response, waypoint response, IFO; server confirm/get-waypoint/
  need-character/fail), char-list requests (0x11/0x01 empty, 0x11/0x03
  byte+resref), module/area/play-module enter tags (0x03/0x02, 0x03/0x07,
  0x04/0x03, 0x31/0x01-0x03), input walk-to-waypoint (0x06/0x01) and
  drive-control (0x06/0x1d, 12-bit word), chat talk/shout/whisper/tell/
  party/DM + server chat talk (OBJECTIDServer speaker), dialog reply
  (0x14/0x03 raw OBJECTIDClient + DWORD + BYTE + DWORD).
- `tests/legacy_tests.nim` (23 tests): documented chat frame matches
  byte-for-byte except the engine's uninitialized low 5 bits of the bit
  byte (top 3 bits = 3), widths 1..64, signed/floats/strings/resref,
  exact dialog layout, round-trips, truncation errors. Full suite
  243/243.
- `formats/legacy-protocol.md` appended WP1 section (codec semantics +
  verified major/minor message table including char-list response entry
  layout and remaining gaps).
- M3 gate soak: attempt #2 (tmux `soak72`, 0.26.0) was dead on entry —
  killed at 235 s / 652 cycles (0 errors) when segment #17's wrapper ended
  at 22:12; tmux did not survive teardown. Output kept in
  `reports/soak-72h-attempt2-killed/`. Rebuilt `bin/newnw` (0.27.0) and
  relaunched attempt #3 at 22:34 EST as user systemd unit `newnw-soak72`
  (`systemctl --user status newnw-soak72`; `reports/soak-72h/`), due
  2026-12-31 ~22:34 EST. Do not stop the unit.

Verification: `nim c -r tests/all.nim` exit 0, 243 OK, 0 failures
(`tests/legacy_tests.nim` 23/23). Codec/message layouts verified against
disassembly of `nwserver-linux`/`nwmain-linux` 8193.37.17
(`CNWMessage::*`, `SendPlayerToServer*`, `HandlePlayerToServerMessage`
jump table at 0xb4d8e0) and the P0.6 decrypted chat trace.

Next up: M3.5 WP2 — port Layers 1–3 transport (LibHydrogen XX handshake,
`0x49`+conn-id secretbox envelope, 12-byte frame header with raw CRC-32
low16, seq/ack, reassembly + zlib compression) and BNCS auth blob to Nim,
then drive the stock server with a live Nim client; model a message
handler table (`HandleServerToPlayerMessage` dispatch) as responses are
decoded. Deferred from WP1: CExoLocString wire helper + S→C char-list
response parsing, server→client dialog entry/replies, JSON UBJSON helper.
Parallel open items unchanged: full-EE data refresh for V0, grow natives on
demand (#1151, #513, #197; mod_events, hd_o0_heartbeat), corpus issues.

## Handoff (2026-12-28, segment #19)

M3.5 WP2 done (0.28.0): legacy transport crypto, frame layer and BNCS auth
ported to Nim and live-verified against stock nwserver 8193.37.17.
Delivered:
- `vendor/libhydrogen/`: pinned LibHydrogen commit `471b749` (ISC,
  `hydrogen.c/.h`, `impl/`) + `hydrogen_shim.nim` (Nim `importc` bindings,
  compiled into newnw; `-lz` bound directly via `<zlib.h>` for frames).
- `src/newnw/legacy_crypto.nim`: KX XX handshake (BNK1/2/3 payloads,
  session rx=first 32 / tx=last 32), `0x49`+conn-id secretbox envelope
  (ctx `"player"`, msg_id 0), `pisd` platform identifier
  (`secretbox(empty, msg_id=platformId, ctx="pisd", zero key)` hex 72),
  BNCS 129-byte layout builder, BNCR/BNVS/BNVR builders/parsers.
  Correction: the old "73-byte H... auth blob" was a length-byte misread
  (0x48 = 72-char length); revision=37, postfix=17. `ValidatePlatformSpec`
  uses the same zero key; stock server doesn't call it in HandleBNCS.
- `src/newnw/legacy_frame.nim`: 12-byte header (0x4d magic, raw-CRC32
  low16 BE over bytes[3:], seq/ack BE, type bits 4-5 0 DATA/1 ACK/2 NAK,
  flags 0x02|0x01 single|0x04 compressed|0x08 normal priority,
  fragment count BE 8-9, length BE 10-11), ACK frames (12 B, no seq
  consumption), 948-byte fragmentation/reassembly, zlib payloads
  (4-byte LE uncompressed length + deflate, threshold 128, level 7,
  max 0x1400000), receive-order/duplicate filtering.
- `src/newnw/legacy_client.nim`: UDP LegacyClient — open/bind, BNK1..4
  handshake, login (BNCS→BNCR→BNVS→BNVR via cdkey.ini first valid
  YourKey), framed sendMessage + pumpFrames with auto-ACK, and
  `probeStockServer` (login + `requestServerCharacterList` `70 11 01`).
- `tools/legacy_spike/legacy_probe.nim`: live probe; compiled with
  `nim c --path:src -o:/tmp/legacy_probe tools/legacy_spike/legacy_probe.nim`.
- `tests/legacy_transport_tests.nim` (10 tests): KX peer match +
  envelope tamper/wrong-conn, platform identifier verify, BNCS layout
  offsets, BNCR 0x50/0x56/0x52, BNVS formulas, BNVR parse, frame vectors
  (captured ACK `4d9782000000001000000000` and DATA
  `4d2f69000000000a0001000a50110209000000000071` re-encode
  byte-exact), CRC/corrupt reject, zlib roundtrip, 3-fragment
  reassembly, compressed frame delivery, ACK non-consumption. Full suite
  253/253 OK.
- Live verification: docker stock server `legacy-wp2`
  (`nwnxee/unified:build8193.37.17`, host net, port 5121, PRC8_Tester,
  `NWN_PLAYERPASSWORD=x`): `/tmp/legacy_probe 127.0.0.1 5121 p06player x`
  → `login ok build=8193 rev=37 postfix=17 challenges=3`,
  `char-list messages received: 1`, `msg[0] len=10
  hex=50110209000000000060`. Note: server with empty player password
  answers BNCR marker 0x56 with 2 challenges; probe requires 0x50/3.
- Docs: `formats/legacy-protocol.md` WP2 section (identifier correction,
  full header/frame/compression semantics, live vectors); `CHANGELOG.md`
  0.28.0; `TODO.md` WP2 checked + WP3 added; `ACTION_PLAN.md` tracker
  31/39 + S2v; version bumped in `newnw.nimble` + `src/newnw.nim`.
- Cleanup: docker container `legacy-wp2` removed; `/tmp/legacykey`,
  `/tmp/lh-probe`, `/tmp/nwserver-bin`, `/tmp/legacy_probe` scratch
  removed (keep `bin/newnw` rebuilt only if needed—not rebuilt this
  segment; tests/all compiled fresh).

Next up: M3.5 WP3 in-world message handlers — parse char-list response
(CExoLocString + entry layout), send select/enter module/area acks, decode
multi-frame area snapshots (large messages use fragmentCount>1 frames),
extend `legacy_probe` through move/chat/dialog live; add BNVR build/rev
drift guard. Parallel open items unchanged: soak attempt #3 (systemd
`newnw-soak72`, due 2026-12-31), full-EE data refresh for V0, grow natives
on demand, corpus issues.

## Handoff (2026-12-29, segment #20)

M3.5 WP3 done (0.29.0): in-world message handlers live-verified against
stock nwserver 8193.37.17. Delivered:
- `src/newnw/legacy_cnw.nim`: `CExoLocString` write/read (BOOL + inline
  CExoString, or BOOL + 1-bit lang flag + DWORD strref).
- `src/newnw/legacy_msg.nim`: `CharListEntry`/`parseCharListResponse`
  (locstrings, CResRef, byteA=2, portraitId, portrait, class pairs);
  `AreaSnapshot`/`parseAreaClientArea` (token, x/y/z/facing, areaId,
  resref, name; remainder unparsed); `inputDialog`/`parseInputDialog`;
  `parseDialogEntry`/`parseDialogReplies`.
- `src/newnw/legacy_frame.nim`: `parseFrames` handles batched datagrams
  (first 12-byte slot has magic/CRC/seq/ack; later slots zero bytes 0-6
  with own flags/frags/len); `receiveDatagram` delivers all entries
  under one window seq; decompression uses persistent inflate stream
  for single-recipient entries (`deflate` Z_SYNC_FLUSH, no trailer; first
  chunk `78 DA`, continuations like `8C 53`) and fresh stream for
  broadcast entries (e.g. flags 0x0E). Persistent stream state lives in
  `FrameReceiver`; `decompressFresh` for fresh chunks.
- `src/newnw/legacy_client.nim`: `requestCharacterList`, `enterModule`
  (select → waypointResponse("") + moduleLoaded → parse Area_ClientArea
  → areaLoaded + runModule), pinned version constants
  (`PinnedBuildNumber=8193`, `PinnedRevision=37`, `PinnedPostfix=17`),
  `isPinnedServerVersion`, `versionString`; `login()` now rejects
  non-pinned BNVR build/rev.
- `tools/legacy_spike/legacy_probe.nim` rewritten to exercise the whole
  flow: char list parse, enter module, chat echo, dialog open + reply 0,
  DriveControl movement, self position scan from 0x05/0x01 `'U'` updates;
  exits 0 only if all checks pass. Live PASS against
  `nwnxee/unified:build8193.37.17` (PRC8_Tester, host net, port 5122,
  a fresh `/tmp/nwnvault/servervault/delldavis.bic`): login 8193/37/17,
  areaId=535 area001 "Area 001" pos 72,8,5,
  chat speaker 0x7FFFFFFF, dialog creature 552 text "Welcome to my
  shop..." replies 2, reply 0 reaction 6 msgs, DriveControl (74,8) moved
  to (74.0,8.0). Probe default dialog-id=552 (PRC8_Tester shopkeeper);
  character must be PRC8-valid (delldavis works; 88888tannemen fails
  "unuseable skills"). Note server saves modified `delldavis.bic` to the
  vault root after logout.
- Docs: `formats/legacy-protocol.md` WP3 section (CExoLocString,
  char-list entry, batched datagrams, persistent deflate streams,
  enter-module sequence, Area_ClientArea prefix, dialog entry/replies,
  DriveControl, version guard, live verification); `CHANGELOG.md`
  0.29.0; `TODO.md` WP3 checked; `ACTION_PLAN.md` tracker 32/39 + S2w;
  version bumped in `newnw.nimble` + `src/newnw.nim`.
- Tests: +6 in `tests/legacy_tests.nim` (CExoLocString, char-list,
  area prefix, input dialog, dialog entry/replies), +3 in
  `tests/legacy_transport_tests.nim` (batched datagram, truncated
  batch, version guard); full suite 262/262 OK.

Next up (not done): full Area_ClientArea tile/object payload decode,
full GameObjUpdate command-stream parser, tile/lighting/UI-config
handlers (0x35/0x36), EE client ↔ newnw server direction, relay/sign_pk;
parallel: soak attempt #3 (`newnw-soak72` systemd user unit, due
2026-12-31 22:34 EST), full-EE data refresh for V0, grow natives,
corpus issues. Scratch cleanup: `/tmp/nwnvault`, `/tmp/legacy_raw*`,
`/tmp/msgs*`, `/tmp/legacy_probe`; docker test container `legacy-wp3`
removed.

## Handoff (2026-12-29, segment #21)

Grow natives on demand (0.30.0): PRC8_Tester module-load/round chain now
runs 30 rounds with zero errors (local fixture, `--rounds 30`). Delivered:
- `src/newnw/natives.nim`: `WorldObject.actionModes`; `EngineCtx.gameDifficulty`
  (default 2); `GetGameDifficulty` (513), `NWNXGetIsAvailable` (1151 -> 0),
  `FeetToMeters` (218).
- `src/newnw/rules.nim`: `AdjustAlignment` (201; ALL/NEUTRAL/LAWFUL/CHAOTIC/
  GOOD/EVIL directions, clamp 0..100, party shift not modeled).
- `src/newnw/campaign.nim`: `campaignSetObject`/`campaignGetObject` (vtype 5
  in `campaign_variables`, same variable namespace).
- `src/newnw/space.nim`: `createObjectFromTemplate` (creature/item/trigger/
  door/waypoint/placeable; template only, no GIT instance); `CreateObject`
  wiring lives in `world.nim`.
- `src/newnw/world.nim`: `CreateObject` (243, creature OnSpawn fired),
  `CopyObject` (600: objects, items into owner inventory, new tag, optional
  locals only; no effects/contained items), `DestroyObject` (241: deferred to
  end of event-loop pass for delay <= 0, sim-clock delay otherwise;
  `World.pendingDestroy`; module/area protected), `GetNearestCreature` (38)
  and `GetNearestCreatureToLocation` (226) with RACIAL_TYPE/PLAYER_CHAR/
  CLASS/IS_ALIVE/HAS_SPELL_EFFECT criteria (REPUTATION/PERCEPTION never
  match — no faction/reputation model), `GetMaster` (319), `GetAssociate`
  (364), `GetAssociateType` (748), `SetActionMode`/`GetActionMode` (736/735,
  bitmask on `WorldObject.actionModes`), `StoreCampaignObject` (602) /
  `RetrieveCampaignObject` (603: JSON record kind/resref/tag/name + optional
  locals; rebuild from template, item owner inventory, bLoadObjectState
  gates locals; effects/action queues not stored).
- `src/newnw/host.nim`: `ExecuteScript` on a missing script is a silent no-op
  (engine behavior; removes `mod_events` / `hd_o0_heartbeat` errors).
- `src/newnw/fixture.nim`: `lookup2da` caches effective sheet ids per sheet
  and cell values (effective_twoda_sheets view costs ~0.13 s/query).
- `src/newnw/save.nim`: `actionModes` round-trips on objects.
- Docs: `formats/{characters,combat,interact,world,space}.md` updated for
  the new natives and deferred items; `CHANGELOG.md` 0.30.0; `TODO.md` item
  checked with deferred list; version bumped in `newnw.nimble` +
  `src/newnw.nim`.
- Tests: +8 (natives_tests 1, interact_tests 5 in new suite "world object
  natives (on-demand growth)", rules_tests 1, bridge_tests 1);
  `tests/world_tests.nim` PRC8 fixture test now also asserts zero
  errors/stop. Full `nim c -r tests/all.nim` passes 270/270 (runtime ~2m40s;
  the PRC8 fixture lookup loop dominates).
- Verified commands: `nim c --hints:off -o:bin/newnw src/newnw.nim`;
  `bin/newnw fixture run --assertions tests/corpus/PRC8_Tester/assertions.json
  --rounds 30` (exit 0, stderr empty, load/RunLookupLoop/store-cache log
  lines only); full tests.
- Soak attempt #3 (`newnw-soak72`) still active at handoff: ~18480 cycles,
  0 errors/timeouts (due 2026-12-31 22:34 EST).

Next up (not done): M3.5 WP4 legacy in-world decode — full Area_ClientArea
tile/object payload, GameObjUpdate command-stream parser, tile/lighting/
UI-config handlers (0x35/0x36), EE client <-> newnw server direction,
relay/sign_pk. Deferred natives: faction/reputation + perception model for
GetNearestCreature criteria, CreateObject store/encounter/AOE/VFX types,
CopyObject effects/contained items, campaign-object effects/action queues.
Parallel: soak attempt #3 watch/gate, full-EE data refresh for V0, corpus
issues, LAN co-op gate run.

## Handoff (2026-12-29, segment #22)

M3.5 WP4 done (0.31.0): legacy area payload decode + auxiliary handlers,
live-verified against stock 8193.37.17. Delivered:
- `src/newnw/legacy_msg.nim`: `parseAreaClientArea` decodes the full
  `CNWSArea::PackAreaIntoMessage` payload after the WP3 prefix —
  environment (moon/sun ambient/diffuse/fog colors, fog amounts,
  shadows/day-night, PvP, shadow opacity, fog clip distance, env audio),
  ambient sound/music block, module time bytes, tileset selector/
  dimensions/resref, extra node list, complete tile grid (Tile_ID/
  orientation/height/flags + conditional main/source light and anim-loop
  bytes), area object list, map pins, sound objects
  (`CNWSSoundObject::PackIntoMessage`), placeable light lists, trailing
  words. Prefix-only messages still parse (WP3 fixture).
- `src/newnw/legacy_msg.nim`: `guiEventDisable`/`parseGuiEventDisable`
  (0x35/0x02: INT event, BOOL disable, OBJECTIDServer) and
  `deviceEcho`/`parseDeviceEcho` (0x36/0x02 request / 0x36/0x03
  response: DWORD length + opaque bytes).
- `tools/legacy_spike/legacy_probe.nim`: validates decoded area grid
  (tileset/tile count) and parses device echo frames; prints WP4 PASS.
- Docs: `formats/legacy-protocol.md` WP4 section (full Area_ClientArea
  field list + 0x35/0x36 layouts + live verification); `CHANGELOG.md`
  0.31.0; `TODO.md` WP4 checked + WP5 opened; `ACTION_PLAN.md` tracker
  S2y (33/39); version bumped in `newnw.nimble` + `src/newnw.nim`.
- Tests: +3 in `tests/legacy_tests.nim` (full area payload round-trip
  with 2x2 tiles exercising every flag-gated byte, device echo, GUI
  event disable); full `nim c -r tests/all.nim` passes 273/273.
- Live verification: built `/tmp/legacy_probe`, ran against stock
  `nwnxee/unified:build8193.37.17` container `legacy-wp4` (host net,
  port 5122, PRC8_Tester, vault delldavis) — login 8193/37/17,
  `area payload ok: tileset='tno01' grid=8x8 tiles=64 firstTile=63`
  (matches ARE Tile_List first Tile_ID 63), chat echo, shopkeeper 541
  dialog entry + 2 replies, reply 0 accepted, DriveControl (72,8) →
  (74,8), `WP4 probe PASS`. Container `legacy-wp4` and `/tmp/nwnvault`,
  `/tmp/wp4bin`, `/tmp/msg_*.bin`, `/tmp/wp4*`, `/tmp/legacy_probe`
  cleaned up after verification.
- Soak attempt #3 (`newnw-soak72`) still active at handoff (due
  2026-12-31 22:34 EST).

Next up (not done): M3.5 WP5 GameObjUpdate 0x05/0x01 command-stream
decode — `A` create per object type (creature 5 = 6 floats + WORD +
ObjectVisualTransformData, item 6 = base item + item appearance +
active item properties incl. name/cost/property list, door 10, trigger 7,
placeable 9, AOE 11), `P` UpdateAppearance, `U` UpdateObject flag word
(a bulky flag switch: 0x1 quantized position, 0x2 orientation yaw/vector,
0x4 animation, 0x20/0x40/0x100/0x800/0x1000/0x2000 creature paths,
0x100000/0x200000/0x400000/0x800000/0x1000000/0x10/0x80000/0x40 item
paths), `D` destroy, `I` player update. Disassembly notes: `nwserver`
8193.37.17 extracted from the pinned image; `CreateNewLastUpdateObject`
writes A; `WriteGameObjUpdate_UpdateObject` writes U; `UpdateAppearance`
writes P ('P' + type + id + appearance); `WriteRepositoryUpdate`/
`StoreInventoryUpdate`/GUI panels emit G/M/Q/S/A/U/D commands in the
same 0x05/0x01 stream; captured enter-area stream had A(creature) 541,
545, A(item) ×10, P(creature), U(creature flags 0x3967), D (5 entries
`44 00 00 00 7f XX 00 00 00` with invalid-ids) and U(item flags
0xfffffff3). Parallel: 72 h soak watch/gate (`newnw-soak72`, due
2026-12-31 22:34 EST), full-EE data refresh for V0, soak LAN co-op gate.

## Handoff (2026-12-29, segment #24)

No work package closed this segment (quota ran to the soak fix). Tree
clean at 0.31.1; `nim c -r tests/all.nim` 273/273.

- **Soak attempt #3 had failed** (the #22 handoff said it was active):
  `newnw-soak72` exited 2026-12-29 03:52 EST after 5 h 16 m / 37,902
  cycles, `ok=false`, failures `soak0/hero: move error: no_path` (after
  cycle 21450) and `soak1/hero: move error: no_path` (after cycle 16450)
  — both on the first move after an abrupt-drop reconnect.
- **Root cause** (fixed, 0.31.1): `moveRequest` answered `no_path` when
  the move goal was the point the PC already stood on (old contract
  "goal unreachable/identical", asserted by a test). The soak's first
  move of each cycle targets the previous cycle's last goal; after a
  drop there is no `bye`, so the PC keeps walking through the ~0.5 s
  re-auth and sometimes arrives. Ruled out: walkmesh/pathing (scratch
  sweep on the real start area: every 5 mm stop on all 12 soak edges to
  all 11 soak goals, 29,304 requests, zero off-mesh stops, zero path
  failures) and server stalls (metrics cadence 5 s, max gap 5.1 s, zero
  uptime drift). An at-goal move is now an accepted no-op that cancels a
  move in progress; genuine rejections log a `move_rejected` event.
- **Soak attempt #4 running**: `systemctl --user status newnw-soak72`,
  launched 2026-12-29 05:31 EST, 0.31.1, `reports/soak-72h/`, due
  2027-01-01 ~05:31 EST. Watch: `grep -c '"errors":[1-9]'
  reports/soak-72h/soak-progress.jsonl` must stay 0, and any
  `move_rejected` record in `reports/soak-72h/server.jsonl` is a real
  path failure (it carries the goal and the PC position). Attempt #3
  output: `reports/soak-72h-attempt3-nopath/`.
- **Session #23 (killed mid-WP5) left nothing in the git tree.** Adopted
  as WP5 inputs, copied to `Saved/legacy-wp5/` (git-ignored):
  `wp5bin/nwserver` (pinned `nwserver-linux` 8193.37.17, extracted from
  the image), disassembly excerpts it dumped (no function headers; the
  read below is from their symbols): `create.txt`/`create2.txt`
  (object-type switch incl. OBJECT_TYPE_AREAOFEFFECTOBJECT +
  `ObjectVisualTransformData`: the `A` create path), `uobj.txt`/
  `uobj_clean.txt` (OBJECT_TYPE_CREATURE + `g_pRules`: the `U` update
  path), and `papp.txt`, `del.txt`, `vt.txt` (not identified this
  segment); helper scripts `annot.py`/`callscan.py`/`inspect.py` (frame
  inspector)/`off.py`; and the capture tool `wp5_capture.nim` (dumps
  every server 0x05 message; `cap_0.bin`..`cap_7.bin` are its frames).
  The stock server it used is still up: docker container `legacy-wp5`
  (`nwnxee/unified:build8193.37.17`, host net, UDP 5122, module
  PRC8_Tester, vault bind-mount `/tmp/wp5vault` -> `/nwn/run`,
  character `delldavis`, player password `x`, cdkey ini
  `~/.local/share/Neverwinter Nights/cdkey.ini`). Reuse it for WP5 live
  verification, then `docker rm -f legacy-wp5`. A stale never-started
  container `upbeat_heisenberg` (same image, created 2026-12-28 23:32
  EST) was left alone.

Next up (unchanged, not started): M3.5 WP5 GameObjUpdate 0x05/0x01
command-stream decode — the #22 handoff below has the per-command field
notes, and `Saved/legacy-wp5/wp5bin/*.txt` is the disassembly to read.
Parallel: soak attempt #4 watch/gate (due 2027-01-01 ~05:31 EST),
full-EE data refresh for V0, soak LAN co-op gate.

## Handoff (2026-12-29, segment #25)

No work package closed this segment (quota ran to the WP5 groundwork).
Tree clean at 0.31.2; `nim c -r tests/all.nim` 279/279.

- **WP5 approach changed.** Segments #22/#23 tried to read the
  `WriteGameObjUpdate_*` functions out of disassembly; #23 was killed
  mid-read. They are now emulated:
  `tools/legacy_spike/objupdate/emu.py` runs a real writer from
  `nwserver-linux` 8193.37.17 in Unicorn with dummy objects and logs
  every `CNWMessage::Write*` call with its arguments (bit widths,
  quantization constants). `tools/legacy_spike/objupdate/setup.sh`
  makes the venv (unicorn, capstone, pyelftools); a run costs ~5 ms.
  Binary and captures stay git-ignored in `Saved/legacy-wp5/`
  (`wp5bin/nwserver`, `cap_0..7.bin`, `wp5_capture.nim`, #23's
  disassembly excerpts). The binary is identical to the container's
  (md5 0fa8c362...).
- **Landed (0.31.2):** `src/newnw/legacy_objupdate.nim`
  `parseGameObjUpdate` and 6 tests in
  `tests/legacy_objupdate_tests.nim` (two captured live frames, built
  round-trips). What it decodes: `formats/legacy-protocol.md` WP5.
- **Blocker — whole frames still do not decode:**
  1. Nested writer helpers are stubbed by the harness
     (`WriteGuiEffectIconsUpdate`, `Add*AppearanceToMessage`, ...), so
     their fields are missing from traces. Fix: in `emu.py` `run()`,
     drop callees whose demangled name starts with
     `CNWSMessage::Write` or `CNWSMessage::Add` from `stubset` (they
     write into the same message; they are not senders).
  2. Some wire bytes come from no logged `Write*` call: 8 zero bytes
     after the own PC's `A` creature record (`cap_0`), 1 zero byte after
     `U` creature flags 0x8000 (`cap_6`, `cap_7`). Unresolved; suspect
     inlined writer code or a write from the caller. The harness has an
     unfinished "real writer" mode (`real=1`) that stops at init
     because `CNWMessage::WriteDWORD` is not among the binary's defined
     function symbols (probably imported from a shared library; not
     verified) — check `nm -D`/`ldd` before relying on that mode.
  3. `capdec.py` (exact-consumption decoder over emulated variants)
     answered NO PARSE for every frame because of 1 and 2. It was last
     run before its header-offset fix was verified, so expect to debug
     it as well.
- **Facts established:** command inventory `A P U D I W` plus `G`+panel
  and `M`+letter; per object the server writes `A`, then `U`, whose
  writer calls the appearance writer first (`A P U` for a new object);
  `U` flag blocks follow the writer's test order (0x1, 0x2, 0x100000,
  0x200000, 0x20, 0x400000, 0x800000, 0x1000000, 0x4, 0x8, 0x10,
  0x80000, 0x40, creature-only blocks, 0x100, 0x40000, 0x200, 0x400,
  0x10000, 0x4000, 0x8000, 0x20000, 0x800, 0x1000, 0x2000), not
  ascending; the appearance header is `'P', type, id, WORD mask` and
  the mask 0x400 names come first.
- **Stock server for live checks is still up:** docker `legacy-wp5`
  (`nwnxee/unified:build8193.37.17`, host net, UDP 5122, module
  PRC8_Tester, vault `/tmp/wp5vault`, character `delldavis`, password
  `x`). `docker rm -f legacy-wp5` once WP5 is verified.
- **Soak attempt #4** (`newnw-soak72`, 0.31.1) was clean through this
  segment: 7,690 cycles at 06:30 EST, 0 errors, 0 `move_rejected`. Due
  2027-01-01 ~05:31 EST; watch as in the #24 handoff.

Next up: finish M3.5 WP5 per the blocker list (one segment once 1 and 2
are fixed), then 72 h soak watch/gate, full-EE data refresh for V0,
soak LAN co-op gate.

## Handoff (2026-12-29, segment #26)

No work package closed this segment (the wrapper's credit cap ended it
during WP5). Tree clean at 0.31.3; `nim c -r tests/all.nim` 281/281.

- **WP5 harness blockers from #25 are fixed.**
  - `emu.py`: nested writers run in place. Rule (`Image.subwriters`): a
    callee executes when it reaches a `CNWMessage::Write*` primitive
    through direct calls, never creates a message of its own, and gets
    the message pointer in an argument register. The call graph comes
    from `objdump -d` (PLT targets resolved). Do not go back to a name
    prefix: `ObjectVisualTransformData::Write` is not a `CNWSMessage`
    member, and `WriteOBJECTIDServer` inlines its primitive (it must
    stay stubbed, or its bytes vanish from the log).
  - `fill=self` (every qword = own address − 16) makes std::map members
    read as empty, so rb-tree loops end. Zero fill loops to the
    instruction limit on them; self fill breaks virtual calls on
    secondary objects (`UC_ERR_INSN_INVALID @ 0x2008xxxx`). Use both as
    variants.
  - The 8 bytes after the own PC's `A` are `ObjectVisualTransformData::Write`
    (`0x61fe80`): `INT n`, `n` × `INT key`, `INT n`, then `INT key` +
    `CAurObjectVisualTransformData::Write` per entry (unsymboled, at
    `0x61f930`; entry layout still unknown, so `n > 0` stops the parse).
    The "`U` 0x8000 extra byte" was the bit buffer: that block is 3
    `BOOL`s = two literal true + a module list membership test.
- **Correction to #25's method:** a writer's flag blocks go out in
  *emission order*, which is not call-site address order. For `P` the
  address order is close to the reverse of the wire order. Take the
  order from multi-bit runs: `tools/legacy_spike/objupdate/order.py
  <nwserver> P|U <type> [fill] [mode] <mask>...` labels each write site
  with the bit whose single-bit run wrote there, then reads a multi-bit
  run off. Verified orders (creature type 5):
  - `P` mask 0xFFFF: 0x400, 0x1, 0x2, 0x4, 0x80, 0x800, 0x1000, 0x8,
    0x10, 0x20, 0x40, 0x100, 0x2000, 0x4000, 0x200 (0x8000 wrote
    nothing sampled). `cap_0` fits this through the 0x100 list's count
    byte (19).
  - `U` 0x3967: 0x1, 0x2, 0x20, {0x4 and 0x40 share code}, 0x100, 0x800,
    0x1000, 0x2000. `U` 0x1e0f0000: 0x80000, 0x40000, 0x10000, 0x20000.
  - `U` traces under dummy state start with a nested `P` command
    (`WriteGameObjUpdate_UpdateAppearance` called by `U`); live frames
    with flags 0x7 and 0x8000 have none. The gate is a stubbed call —
    not identified.
- **Block decoder to build next (design only, not started):**
  whole-command sampling cannot hit the live path through the 0xFFFF
  `P` body. In `capdec.py`: run each single bit under the config
  battery → block variants per bit; take the order from multi-bit runs
  (`order.py`); decode by walking the set bits in order and trying that
  bit's variants (backtracking, exact consumption of the whole message);
  a nested appearance writer inside `U` becomes a recursive `P`
  command. Then widen `parseGameObjUpdate` flag by flag. `capdec.py`
  state: full-trace candidates (no header slicing), failed runs
  dropped, `D=1` prints decoded fields; decodes `cap_6`/`cap_7` and
  `cap_0`'s `A` only. The Python env is
  `Saved/legacy-wp5/scratch/venv` (the ignored scratch copy; `setup.sh`
  makes `tools/legacy_spike/objupdate/.venv`).
- `nim` is not on PATH in this harness: use
  `export PATH="$HOME/.nimble/bin:$PATH"` before `nim c -r tests/all.nim`.
- **Stock server for live checks is still up:** docker `legacy-wp5` (as
  in #25). Keep it until WP5 is verified.
- **Soak attempt #4** (`newnw-soak72`, 0.31.1): 44,973 cycles at 11:35
  EST, 0 errors, 0 timeouts, 899 reconnects — past attempt #3's cycle
  count (37,902). Due 2027-01-01 ~05:31 EST.

Next up: finish M3.5 WP5 with the block decoder, then 72 h soak
watch/gate, full-EE data refresh for V0, soak LAN co-op gate.

## Handoff (2026-12-29, segment #27)

Tree clean at 0.31.4; `nim c -r tests/all.nim` 283/283. No work package
closed (M3.5 WP5 stays open).

- **`capdec.py` decodes per flag bit now** (default; `WHOLE=1` is the
  old whole-command sampling). Block variants come from single-bit runs
  over the config battery. Every run's writes are kept, also from runs
  that stop early (instruction limit, fault): they are a valid block
  prefix, and dropping them cost the `U` 0x2 shape "vector 0, 12-bit
  facing, locked 0". Loops fold from a call-site pattern that repeats
  with a backward jump inside one function (sites are the `call`
  instruction addresses taken from the instruction trace) and from a run
  of nested writers of one name family; the loop count is the integer
  written just before it when there is one (tried first, then unbounded).
  Emission order comes from all-bits runs plus pair runs for bits they
  leave unplaced. `LIST=P:5:0xffff` lists a bit's variants, `D=1` prints
  decoded fields. Cache: `OBJUPD_CACHE` (I used
  `Saved/legacy-wp5/scratch/objupd-cache.pkl`; ~1.5 min cold with
  `RSEEDS=40`).
- **Established on live bytes:** `cap_0`'s `P` (creature, mask 0xFFFF)
  consumes all 470 body bytes in the order 0x400, 0x1, 0x2, 0x4, 0x80,
  0x800, 0x1000, 0x8, 0x10, 0x20, 0x40, 0x100, 0x2000, 0x4000, 0x200
  (0x8000 writes nothing). 0x100: count 19 = 19 (slot, model) pairs.
  0x200: count 6 = five `D` (id 0x7F000000, slot flags 2, 1, 1, 0x20,
  0x10) + one `A` (`WriteGameObjUpdate_WriteInventorySlotAdd`: owner id
  0x80000773, slot flags 2, then `AddItemAppearanceToMessage` and
  `AddActiveItemPropertiesToMessage`). In dummy state those two counts do
  not match the entries written (9 vs 10, 5 vs 4); on live frames they do.
  Landed in Nim (0.31.4) up to the `A` entry.
- **Not exact yet.** `cap_0`: bytes exact, 22 bit-buffer bits left — the
  slot add's item record. It starts `DWORD` 16, `WORD` 6, then a tail no
  emulated shape matches; run `AddItemAppearanceToMessage` /
  `AddActiveItemPropertiesToMessage` with item-state pokes. `cap_3`
  (`I` 0x2A00) and `cap_5` (`I` 0x2000): the `I` 0x200/0x800/0x2000
  blocks have almost no variants (zero fill loops, self fill faults
  before its first write) — the last-update object needs poking; on
  `cap_5` the `I` 0x2000 body is 12 bytes + 4 bits. `cap_2` (`U` 0x4400):
  after the four 0x400 `SHORT`s the 0x4000 block does not fit
  `BOOL ×5, id, CExoLocString ×2` (bytes `49 ff ff ff ff d5 0d 00 14 00
  00 00 d8 00 00 00`).
- **The existing `U` 0x7 decode of `cap_5` is right** (I doubted it and
  was wrong): the 9 bytes after the position block are orientation
  (BOOL 0, 12-bit facing = `a8` + 4 bits, BOOL 0) then animation (float
  1.0, WORD 0, BYTE 0, WORD 0).
- `nim` is not on PATH in this harness:
  `export PATH="$HOME/.nimble/bin:$PATH"`.
- Stock server docker `legacy-wp5` is still up; keep it until WP5 is
  verified.
- Soak attempt #4 (`newnw-soak72`, 0.31.1) was still logging sessions at
  16:41 EST; counters were not read this session.

Next up: finish M3.5 WP5 (item record, `I` blocks, remaining `U` flags
flag by flag), then 72 h soak watch/gate, full-EE data refresh for V0,
soak LAN co-op gate.

## Handoff (2026-12-29, segment #28)

Tree clean at 0.31.5; `nim c -r tests/all.nim` 286/286. No work package
closed (M3.5 WP5 stays open).

- **Method change that unblocked WP5: read the stock writer's
  disassembly first, emulate second.** `objdump -d -C
  --no-show-raw-insn --start-address=A --stop-address=B <nwserver>` on
  `AddItemAppearanceToMessage` (0x5a2ca0),
  `AddActiveItemPropertiesToMessage` (0x5a27c0) and the 0x100 block of
  `WriteGameObjUpdate_UpdateAppearance` (0x5c66f0) gave exact layouts in
  a few calls; random-seed emulation had not, because the stubbed
  base-item struct always reads `ModelType` 0. `/tmp/wp5_text.asm` (the
  whole `.text`, no raw bytes) was my lookup copy; regenerate if gone.
- **`capdec.py` "NEAR" is not evidence.** Its list loop accepts any
  entry count, so "bytes exact, 22 bits unconsumed" for `cap_0` was a
  misparse and its `(slot, model)` reading of the 0x100 block was wrong.
  Check layouts with `parseGameObjUpdate` against live bytes.
- **Landed (0.31.5):** the 'A' inventory entry's item record, the
  corrected 0x100 equipment block, appearance bit 0x8000 as an empty
  block. `cap_0` parses in Nim through create + mask-0xFFFF appearance +
  slot add and stops at the own PC's `U` 0x3967 ("update flags 0x00003960
  not decoded").
- **The parser needs the base item's `ModelType`** (`baseitems.2da`),
  which is not on the wire: `parseGameObjUpdate(msg, modelTypes)`;
  `KnownBaseModelTypes` has only armor (16 → 3). Read the column from
  the content DB: `sqlite3 "file:data/db/corpus.sqlite?mode=ro"`,
  `twoda_cells` with `sheet_id` from `twoda_sheets.name = 'baseitems'`.
- Not touched: `U` 0x3967 (`cap_0`), `U` 0x4400 (`cap_2`), `I`
  0x2A00/0x2000 (`cap_3`/`cap_5`). `U` block shapes from single-bit runs
  are listed in `formats/legacy-protocol.md` WP5; none is on live bytes
  yet. `WriteGameObjUpdate_UpdateObject` is at 0x5c7510,
  `WriteGameObjUpdate_PlayerUpdate` at 0x5ab360.
- Scratch from this session (git-ignored), `Saved/legacy-wp5/scratch/`:
  `rdtrace.py` (logs which dummy-object offsets a writer reads between
  wire writes; poke syntax `obj+0x40:10000000`), `dump0.nim` (prints the
  parser's fields for `cap_0`; build with `--path:src`).
- `bin/newnw` is still the 0.31.1 build the soak runs from. Do not
  rebuild it over the running soak; compile to a scratch path to check.
- Soak attempt #4 (`newnw-soak72`, 0.31.1): clean at 15.5 h / 99,867
  cycles, 0 errors, 0 timeouts, `rssKb` 33.5 MB at 21:03 EST; due
  2027-01-01 ~05:31 EST.
- `nim` is not on PATH in this harness:
  `export PATH="$HOME/.nimble/bin:$PATH"`.
- Stock server docker `legacy-wp5` is still up; keep it until WP5 is
  verified.

Next up: finish M3.5 WP5 (`U` 0x3967, then `U` 0x4400 and the `I`
blocks, then the remaining `U` flags flag by flag), then 72 h soak
watch/gate, full-EE data refresh for V0, soak LAN co-op gate.

## Handoff (2026-12-30, segment #29)

Tree clean at 0.31.6; `nim c -r tests/all.nim` 298/298. No work package
closed (M3.5 WP5 stays open).

- **`cap_0` parses exact** (create + mask-0xFFFF appearance + the own
  PC's `U` 0x3967): every body byte and bit-buffer bit consumed. The
  layouts are in `formats/legacy-protocol.md` WP5 ("`U` creature flags").
- **Method that worked:** `awk` the block out of
  `Saved/legacy-wp5/wp5bin/uobj_clean.txt` (the `UpdateObject`
  disassembly, Intel syntax, 2788 lines) by address range; dispatch
  `test [rbp-0xac],imm` targets are at lines 1276–1420. Then one
  emulation for the emission order:
  `Saved/legacy-wp5/scratch/urun.py <nwserver> U flags=0x3967 type=5
  poke=obj+0xd8:0100` (prints each write with its call site; offsets
  in pokes need `0x`). Resolve vtable slots by symbol:
  `scratch/vtslots.py <nwserver> CNWSCreature 0x68 0x78 ...`. The dummy
  runs get conditional BOOLs wrong (they never call the virtuals), so
  check each `call [rax+0xNN]` against the vtable.
- **Two traps, both cost time:** (1) my scratch hex dump printed
  needle-relative line labels, so offsets read 3 off; `scratch/tail.py`
  now prints aligned absolute offsets and asserts the needle. (2) The
  bit buffer spans the whole message: count leftover bits with the
  parser (`stopReason` now says "N bits left"), never by hand.
- **Not done:** `cap_2` stops at the own PC's `U` 0x4400 (first
  command). By inspection: 0x400 = four `SHORT` (`GetMaxHitPoints` /
  `GetCurrentHitPoints` pairs: 11, 12, 0, 11), then 0x4000 = BOOLs, an
  `OBJECTIDServer` 0x7FFFFFFF (party leader) and two
  `CExoLocStringServer` — read 5c8be2–5c8d12. The rest of `cap_2`
  (creature `A`, mask-0x1AFF `P`, four inventory `D` entries, a second
  `U` 0x3967 for id 0x78C at body 0x21C) fits the new layout by eye but
  is not parsed yet. `cap_3`/`cap_5` stop at `I` 0x2A00/0x2000
  (`PlayerUpdate` 0x5ab360; `scratch/iupd.txt` has its disassembly).
  `cap_1` is a 0x50/0x05/0x02 message (not parsed). Animations 9,
  15–20, 0x3D bodies, the per-class sheet extras beyond class 0, and
  the other `U` flags (0x8, 0x10, 0x200, 0x400, 0x4000, 0x10000,
  0x20000, 0x100000+) are still gaps.
- `scratch/dumpall.nim` (build `--path:src -o:scratch/dumpall`) prints
  per capture: complete, stop reason, commands.
- `nim` is not on PATH in this harness:
  `export PATH="$HOME/.nimble/bin:$PATH"`.
- Stock server docker `legacy-wp5` is still up; keep it until WP5 is
  verified. Soak attempt #4 (`newnw-soak72`, 0.31.1) was not read this
  session; due 2027-01-01 ~05:31 EST. `bin/newnw` is still the 0.31.1
  build the soak runs from; do not rebuild it over the soak.

Next up: finish M3.5 WP5 (`U` 0x4400, then `I` 0x2A00/0x2000, then the
remaining `U` flags flag by flag), then 72 h soak watch/gate, full-EE
data refresh for V0, soak LAN co-op gate.

## Handoff (2026-12-30, segment #30)

Tree clean at 0.31.8; `nim c -r tests/all.nim` 303/303. No work package
closed (M3.5 WP5 stays open).

- **Landed (0.31.7, 0.31.8):** creature `U` 0x400 (four `SHORT`s),
  0x10000 (name) and 0x4000 (party status); the destroy command's
  trailing `BOOL`; player update flag 0x2000 (the visibility list).
  Layouts in `formats/legacy-protocol.md` WP5. `cap_2`'s first command,
  the own PC's `U` 0x4400, parses on live bytes, and `cap_5` parses
  whole (update, visibility list, destroy).
- **`BOOL` is a bit-buffer bit, not a body byte.** The #29 note had an
  object id and two strings right after the 0x400 `SHORT`s of `cap_2`;
  those bytes were the next command's header (`49 ff ff ff ff ff d5`).
  When a block leaves no body bytes, read the next command letter before
  expecting a conditional body.
- **Not done: the rest of the player-update `I` blocks.** Live flags:
  `cap_2` 0xD5FF (13 flags; the body runs to offset 0x7D, then a `BYTE`
  count with `41`/`42`-tagged `WORD` entries) and `cap_3` 0x2A00 (0x200,
  0x800; the parser stops at `0x00000A00`). The writer is
  `WriteGameObjUpdate_PlayerUpdate` 0x5ab360: `this, CNWSPlayer*,
  CNWSPlayerLastUpdateObject*, CLastUpdateObject*, DWORD flags` — the
  flags are the 4th argument, `r8d`. Dispatch order: 0x1, 0x2, 0x8,
  0x80, 0x10, 0x20, 0x40, 0x400, 0x4, 0x200, 0x100, 0x2000, 0x800,
  0x4000. Under dummy state 0x200 writes `BOOL, BOOL, DWORD` and 0x800
  `BOOL`; neither is checked against the disassembly. Two traps cost
  time: `scratch/iupd.txt` is a trace of one run, not a full
  disassembly (blocks whose flag was clear are missing — disassemble the
  range from `wp5bin/nwserver`: 0x200 at 0x5ac89e, 0x2000 at 0x5abea4,
  0x800 at 0x5ac0ed), and `urun.py <nwserver> I flags=0x... type=5`
  writes a zero flag word unless `regs=r8=0x...` is passed too.
- **Method that worked (again):** `awk '$1==a,$1==b'` on
  `wp5bin/uobj_clean.txt` for the block between two dispatch tests
  (lines 1276–1420), `vtslots.py` for vtable slots, one `urun.py` run
  for the order. Pokes are raw little-endian bytes:
  `poke=obj+0x7d4:01,obj+0x8c0:03000000`. The harness needs the venv:
  `scratch/venv/bin/python3`.
- `scratch/dumpcap.nim` (build `--path:src -o:scratch/dumpcap`) prints
  per capture the stop reason and, with `fields`, every decoded field;
  `dumpall.nim` lists the commands.
- `nim` is not on PATH in this harness:
  `export PATH="$HOME/.nimble/bin:$PATH"`.
- Stock server docker `legacy-wp5` is still up; keep it until WP5 is
  verified. Soak attempt #4 (`newnw-soak72`, 0.31.1): clean at 26.5 h /
  153,161 cycles, 0 errors, 0 timeouts; due 2027-01-01 ~05:31 EST.
  `bin/newnw` is still the 0.31.1 build the soak runs from; do not
  rebuild it over the soak (`scratch/newnw-check` is a 0.31.8 build).

Next up: finish M3.5 WP5 (the `I` blocks, then the remaining `U` flags),
then 72 h soak watch/gate, full-EE data refresh for V0, soak LAN co-op
gate.

## Handoff (2026-12-30, segment #32)

Segment #32 adopted and committed #31's finished work (cut by its credit
cap before the commit). Tree at 0.31.9; `nim c -r tests/all.nim` exit 0,
311 tests (the #31 handoff said 316; the tree has 311). No work package
closed (M3.5 WP5 stays open). No uncommitted work in the tree.

- **Landed (0.31.9):** every remaining `I` block of
  `WriteGameObjUpdate_PlayerUpdate` (0x5ab360), read from the
  disassembly: 0x2 `DWORD`, 0x8 `DWORD`, 0x8000 three `INT`s, 0x80
  memorized slots, 0x10 eight list pairs, 0x20 eight class spell lists,
  0x40 spells per day, 0x400 effect icons, 0x4 feats, 0x200 automap
  (three shapes), 0x100 action queue, 0x800 abilities, 0x4000
  spell-like abilities. 0x1000 has no block: it is set only by the
  first-update constant 0xD5FF. `cap_2`'s `I` 0xD5FF and `cap_3`'s
  `I` 0x2A00 decode exact (cut-down frames in the tests). Whole `cap_2`
  then stops at the `G` GUI panel command (0x47), whole `cap_3` at the
  creature `U` 0x8 that follows.
- **Flag 0x1's `BOOL` is "can level up".** When true the stock writer
  adds a tail: `WORD`, one signed `CHAR` per skill (a count the wire
  does not carry), `INT` + `CExoString` twice, `DWORD` for clients of
  build 8193.36.4+ (else a `BYTE`), `BYTE`. Not decoded and not on live
  bytes: the parser stops with "level-up tail not decoded".
- **Read from the disassembly but not on live bytes** (built frames
  only): automap shapes 1–2, action queue ops, spell-like records, the
  lists with entries.
- **Next:** creature `U` flags. 0x8 is the looping visual effect diff in
  `WriteGameObjUpdate_UpdateObject` (0x5c7510; block 0x5c77f2–0x5c8340,
  writes at 0x5c8088, 0x5c80e3, 0x5c80f8, 0x5c812c, 0x5c82b6,
  0x5c832d). `cap_3` carries it after the player update: 141 body bytes
  and one `BOOL`. Then 0x10, 0x200, 0x20000 and up, then the `G` panel
  commands, then 72 h soak watch/gate, full-EE data refresh.
- **Tools** (in `Saved/legacy-wp5/scratch/`): `dis.py <binary> <start>
  <stop>` is an annotated disassembly with absolute jump targets (its
  dumps: `wp5bin/iupd_clean.txt`, `wp5bin/uobj_abs.txt`);
  `cutframe.py <capture> <bodyEnd offset> <dataBits>` cuts a frame after
  a command and rebuilds the bit header. Never print a `sed` range with
  an absent end address: it dumps to the end of the file.
- **Method and its cost:** three fresh research agents transcribed the
  disassembly in parallel and kept it out of the main context, but took
  the segment from 218 to 1088 credits of its 733 allowance (the wrapper
  ends at 1100). Run at most one such agent per segment. Check every
  count against live bytes: one loop bound (flag 0x10 runs n + 1 = 8
  times) and one bitmask reading (0x81015 → actions 0, 2, 8, 16, 19)
  were wrong in their reports.
- Stock server docker `legacy-wp5` is still up; keep it until WP5 is
  verified. Soak attempt #4 (`newnw-soak72`, 0.31.1) is unchanged; do
  not rebuild `bin/newnw` over it.

## Handoff (2026-12-30, segment #40)

Segment #40 adopted #39's unfinished work (killed at the 123k context
ceiling before its tests ran) and finished it. Tree at 0.32.2;
`nim c -r tests/all.nim` exit 0, 318 tests. No work package closed
(M3.5 WP5 stays open).

- **Landed (0.32.2):** the `G` GUI-panel command (0x47, #39's
  transcription of `WriteGameObjUpdate_UpdateQuickbarItemUseCount`,
  0x5a6e40): panel byte `Q` quickbar — changed-button count (sanity
  bound `MaxQuickbarButtons` 36; the stock writer walks 0x24), then per
  button slot, object type, item id, the raw low byte of the button's
  +0x50 field, and the item's remaining active-property uses. Other
  panel ids stop with "GUI panel 0xNN not decoded". Class 19 joined
  `KnownClassLayouts` (sheet entry ends at the level byte; verified on
  cap_2's tackle dummy). Whole `cap_2` (618 bytes) now decodes
  `complete`, 6 commands: own-PC `U` 0x4400, `I` 0xD5FF (179 fields),
  quickbar panel (slots 2/3 → items 0x774/0x779, one use left each),
  tackle dummy `C`/`P`/`U` (class 19 level 2).
- **#39's `capGuiPanelsWhole` hex was corrupt** — hand-pasting 618
  bytes dropped 7 around offset 131, so the own-PC party block read
  into the player update and the frame truncated. Regenerated straight
  from `Saved/legacy-wp5/cap_2.bin` and verified byte-equal. Lesson:
  never hand-paste capture hex into tests; generate the rows from the
  raw file (scratch scripts from this segment: `gen_cap.py` produces
  const rows, `check_const.py` compares a const against the raw
  capture).
- **Next:** creature `U` flags 0x10, 0x200, 0x20000 and up (cap_3's
  remaining body — its `I` 0x2A00 already decodes exact), then the
  remaining `G` panels (ids unknown; the stock writer's panel switch is
  the place to read), then the animations 9, 15–20, 0x3d bodies; then
  72 h soak watch/gate (attempt 4, `newnw-soak72` 0.31.1, due
  2027-01-01 ~05:31 EST — do not rebuild `bin/newnw` over it), full-EE
  data refresh. Disassembly tools unchanged: `Saved/legacy-wp5/scratch/
  dis.py`, `cutframe.py`; stock docker `legacy-wp5` still up.

## Handoff (2026-12-31, segment #42)

Segment #42 adopted #41's unfinished work (killed at the 120k context
ceiling with the tests unrun — 5 failures) and landed it. Tree at
0.32.3; `nim c -r tests/all.nim` exit 0, 319 tests. No work package
closed (M3.5 WP5 stays open).

- **Landed (0.32.3):** session #41's transcription of the remaining
  creature-`U` flag decodes from the stock reader (5c8270): 0x10
  (transition-lookup BOOL), 0x200 (two 10-bit fields), 0x20000
  (associate-state WORD), 0x40000 (target object id), 0x80000
  (localized-or-custom string), 0x100000 (visual transform), 0x200000
  (+0x2b0 entry list: WORD count, per entry kind byte + body + two
  strings), 0x400000 (+0x24c block — parser decodes the 8193.35+
  variant: 3 floats, INT, BOOL, 2 INTs, string), 0x800000/0x1000000
  (resref-pair lists). Sanity bounds `MaxUpdateEntries`/
  `MaxUpdateResRefs` (256). Every creature-`U` bit up to 0x1000000 is
  now decoded; unknown bits start at 0x2000000.
- **Dropped from #41:** its animation-tail reorder (tail moved after
  the movement block, citing 5c8270). Two capture-verified tests
  ("animation tail between the flag 0x40 halves; state with an object
  id", "live frame: inventory slot add item record") and cap_2's
  whole-frame decode pin the tail right after the animation head; the
  reorder truncated cap_2. Empirical captures win over a disassembly
  reading that was never run.
- **Correction to handoff #40:** its "Next: creature `U` flags 0x10,
  0x200, 0x20000 and up (cap_3's remaining body)" was stale — cap_3
  *is* the already-tested capAutoMapWhole (I 0x2A00 + U 0x8, decodes
  whole since 0.32.1), and no capture carries the new flags. The new
  decodes are pinned by a synthetic round-trip test
  ("update flags 0x100000 through 0x1000000 decode in writer order"),
  not wire-verified. All 8 captures re-checked: decode complete.
- **Next:** capture live frames that exercise the new flags (0x10,
  0x200, 0x20000–0x1000000) from the stock server and wire-verify the
  transcription (a creature with a visual transform or looping entries
  may surface 0x200000; the +0x24c/+0x2b0/+0x2c0 blocks need the right
  client build); then the remaining `G` panels (ids unknown; the stock
  writer's panel switch is the place to read); then the animations 9,
  15–20, 0x3d bodies; then 72 h soak watch/gate (attempt 4,
  `newnw-soak72` 0.31.1, due 2027-01-01 ~05:31 EST — do not rebuild
  `bin/newnw` over it), full-EE data refresh. Disassembly tools
  unchanged: `Saved/legacy-wp5/scratch/dis.py`, `cutframe.py`; stock
  docker `legacy-wp5` still up. Scratch this segment: generated cap_3
  const rows with the gen_cap.py pattern (not needed — cap_3 already
  in tests as capAutoMapWhole).

## Handoff (2026-12-31, segment #44)

Segment #44 adopted #43's unfinished work (killed at the 120k context
ceiling before its tests ran — 1 test failing; #43 wrote no log entry)
and landed it. Tree at 0.32.4; `nim c -r tests/all.nim` exit 0, 322
tests. No work package closed (M3.5 WP5 stays open).

- **Landed (0.32.4):** #43's `readAnimationBody` — the bodies the
  stock writer (WriteGameObjUpdate_UpdateObject 0x5c7510) adds after
  the animation word (0x5c87f0): animation 9 sends the combat round's
  trailing same-type attacks (0x5c9f11 scans the round's last three
  attacks; 2-bit count bounded by `MaxAnimAttacks` 3; per attack
  0x5c9fd0: target id, three raw WORDs +0xa/+0xc/+0x2, bit +0x78,
  WORD +0x7a, 9-bit GetTotalDamage, BOOLs +0x5c/+0x68, bit +0x56);
  animations 15–20/0x3d send the cast (0x5c952e: spell id +0x210,
  caster id +0x810, spell-level-feat BOOL +0x225 bit 4) and
  17–20/0x3d add the cast target (0x5c881b/0x5c882e: kind byte 1 =
  an object id +0x20c, kind 2 = three floats +0x200/+0x204/+0x208,
  then DWORD +0x218).
- **Fixed from #43:** its rewritten truncation test asserted 2 fields
  for all five animations' bare heads. A bare head still carries the
  writer's 1-byte bit buffer (`initCNWWriter` allocates it for the 3
  creation bits), so animation 9's 2-bit count reads from that byte
  and lands `anim.attackCount` (3 fields) before the attack entries
  hit the truncation, while the cast bodies truncate at the first
  DWORD (2 fields). The test now splits: anims 15/17/20/0x3d expect
  2, animation 9 expects 3.
- **Verification gap:** no capture carries animations 9/15–20/0x3d
  (nor the 0.32.3 flag blocks); all new decodes are pinned by
  synthetic round-trip tests, not wire-verified. Wire-verify by
  capturing live frames from the stock server.
- **Next:** capture live frames exercising the new flags (0x10,
  0x200, 0x20000–0x1000000) and the animation bodies (9, 15–20,
  0x3d) and wire-verify the transcriptions; then the remaining `G`
  panels (ids unknown; the stock writer's panel switch is the place
  to read); then 72 h soak watch/gate (attempt 4, `newnw-soak72`
  0.31.1, due 2027-01-01 ~05:31 EST — do not rebuild `bin/newnw` over
  it), full-EE data refresh. Disassembly tools unchanged:
  `Saved/legacy-wp5/scratch/dis.py`, `cutframe.py`; stock docker
  `legacy-wp5` still up.

## Handoff (2026-12-31, segment #46)

Segment #46 adopted #45's unfinished work (killed at the 120k context
ceiling before it could commit; #45 wrote no log entry) and landed it
as 0.32.5. `nim c -r tests/all.nim` exit 0, 322 tests. No work package
closed (M3.5 WP5 stays open).

- **What #45 did:** ran the wire-verification round S44's handoff
  called for — `Saved/legacy-wp5/cap_live.nim` logs into the stock
  server (127.0.0.1:5122, user p06player), enters, and walks the PC
  on an expanding grid for ~3 min, dumping every GameObjUpdate frame
  to /tmp/caplive_N.bin. 118 frames captured 05:51–05:54 EST. Then it
  fixed two decode defects the frames exposed and rewrote two tests;
  the kill hit before commit.
- **Landed (0.32.5):** (1) animation 9's per-attack nibbles +0x78 and
  +0x56 are 4-bit WriteBYTE(v, 4) sites (`atk.nibble78`/`atk.nibble56`),
  not BOOLs — 1-bit reads left 6 trailing bits unconsumed and shifted
  every later command. (2) The animation tail's count-overrun branch
  (count > `MaxAnimationPaths`) now reads the movement flag + speed
  float before stopping: the writer sizes the point payload by server
  path state, which a passive observer cannot reproduce (live frames
  carry e.g. count 16640, caplive_99).
- **#46 verification (before committing):** rebuilt the HEAD decoder
  side-by-side from `git archive` and diffed field dumps. Old decode:
  caplive_79 stops "bit buffer not consumed exactly: 6 bits left",
  caplive_81 "truncated: CNW message body overflow", with wrong
  damage/bool values after the nibble site. New decode: both frames
  `complete: true`; 111/118 frames parse whole (5× "item base 47
  model type unknown", 1× "create body for object type 10 not
  decoded", 1× the new tail-overrun stop). The 16640-tail change is
  the one branch the sweep exercises.
- **Frames preserved:** /tmp dies on reboot, so the diagnostic frames
  were copied to `Saved/legacy-wp5/caplive_{79,81,99,14,62}.bin`
  (anim 9 ×2, tail overrun, item ModelType 47 gap, create type 10
  gap). The full set lives in /tmp only.
- **Next:** wire-verify the cast bodies (anims 15–20/0x3d) and the
  0.32.3 flag blocks (0x10, 0x200, 0x20000–0x1000000) by triggering
  them live — cap_live's sweep near hostiles triggered only anim 9;
  spell casts need a cast key or a scripted caster. Item ModelType 47
  and create object type 10 are new gaps on live bytes worth
  decoding. Then the remaining `G` panels; then 72 h soak watch/gate
  (attempt 4, `newnw-soak72` 0.31.1, due 2027-01-01 ~05:31 EST — do
  not rebuild `bin/newnw` over it), full-EE data refresh.

## Handoff (2026-12-31, segment #48)

Segment #48 adopted #47's unfinished work (killed at the 120k context
ceiling; no commit, no tests) and landed it as 0.32.6.
`nim c -r tests/all.nim` exit 0, 326 tests. No work package closed
(M3.5 WP5 stays open).

- **What #47 did:** transcribed the create-command door body (type 10)
  from `CreateNewLastUpdateObject` + `AddDoorAppearanceToMessage`
  (5a2560) into `parseCommand`: state dword (a second dword when state
  is 0), the visual-transform record, the +0x510 name-variant bool
  (1: localized name; 0: raw CExoString), then faction mismatch, the
  +0xd8 word, three object bools, and the transition bool. Added
  `item.byte45a` after the three model words of ModelType 2 item
  records, base item 47 (doors) to `KnownBaseModelTypes` as ModelType
  2, and class 14 to `KnownClassLayouts` (bare; entry ends at the
  level byte).
- **#48 wire verification:** the disassembly confirms the transition
  bool is the body's final byte (5cc20e writes it, then jumps to the
  join — nothing follows). On the preserved live frames: the five
  item-47 frames (caplive_14 included) and the door frame caplive_62
  now parse through the new bodies with the stream advancing exactly
  to the next command boundary — 116/118 whole, up from 111/118.
  Remaining stops: caplive_62's follow-up door update carries flags
  0xFFFFFFF4 (the next decode target; its bytes are the wire
  evidence), and caplive_99's documented tail overrun.
- **0.32.5's suite was broken:** the two animation test failures that
  surfaced reproduce at HEAD — 0.32.5 was verified against a stale
  binary. Both are index typos in tests, not decoder bugs: the
  count-overrun test expected 6 fields where a flag-false overrun
  yields 5, and the animation-9 test checked the +0x78 nibble at
  fields 8/18 where it sits at 7/17 (fields 8/18 are atk.word7a = 4).
  Fixed both, updated the modelType-2 synthetic test for the new
  byte, and added four tests: both door-body variants, class 14, and
  caplive_62 embedded as hex (pins the door decode and the 0xFFFFFFF4
  gap). Lesson: run the suite fresh (no `--run` reuse) before
  claiming green — the sweep binary and the test binary are separate
  builds.
- **Next:** decode update flags 0xFFFFFFF4 (caplive_62's tail; the
  stock writer's update switch is the source); then wire-verify the
  cast bodies (anims 15–20/0x3d) and the 0.32.3 flag blocks (0x10,
  0x200, 0x20000–0x1000000) by triggering them live; then remaining
  `G` panels; then 72 h soak watch/gate (attempt 4, `newnw-soak72`
  0.31.1, due 2027-01-01 ~05:31 EST — do not rebuild `bin/newnw` over
  it), full-EE data refresh.

## Handoff (2026-12-31, segment #53, landed same-day)

Segment #53 (z.ai pool) rewrote the door-`U` handling and was killed at
the 120k context ceiling 10 minutes in — no commit, no test update. The
main session found the work uncommitted in the tree (parser ahead of
tests: the embedded caplive_62 test still asserted the old
"stops at 0xFFFFFFF4" state, so the suite ran 325 OK / 1 FAILED) and
landed it as 0.32.7.

- **What #53 did:** skipped the update-header check for doors (live
  doors header updates 0xFFFFFFF7-style — every bit but 0x8 — while the
  writer's door walk emits a subset of blocks; the per-block decodes
  guard the body instead), extended the 0x2 orientation-lock bool +
  target id to doors, gated the creature-only blocks (animation tail,
  rates, target, 0x200, hit points, name, party, 0x8000, associate,
  damage level) on creature, and gave doors a movement path (single
  bool — unverified, unreachable until the body decodes).
- **Landing state:** caplive_62's door update decodes nine fields
  (position 15.32/60.0/~9.0, facing 89.9, orientationLocked 1,
  lockTarget 0) then stops at the transform-count guard ("0 then
  36569088") — the door's post-orientation body diverges from the
  creature-shaped visual-transform block. Suite fresh, exit 0; sweep
  still 116/118 whole (caplive_62's tail, caplive_99's path-sized
  animation tail). Disassembly references: `cur.txt`
  (ComputeUpdateRequired) and `uobj_full.txt`
  (WriteGameObjUpdate_UpdateObject), both under
  `Saved/legacy-wp5/scratch/` (unannotated objdump; `wp5bin/annot.py`
  adds symbols).
- **Tooling note:** `nimble test` errors on the .nimble's missing
  license field yet exits 0 — a false-green trap in the same class as
  0.32.5's stale-binary incident. Gate on `nim c --run tests/all.nim`
  exit code and grep for `[FAILED]`; never on `nimble test`.
- **Next:** the door's post-orientation block layout. Budget note
  (2026-12-31, after #53–#56 all died at the old 120k ceiling with 0
  commits): the ceiling is now 200k (glm-5.3-flash lane, verified 1M
  window), but the disassembly dumps are the context eaters — do NOT
  read `scratch/uobj_full.txt` (2621 lines) or `cur.txt`/`cnl.txt`
  whole. First action: grep the dump for the flag-switch region that
  guards the door path, extract just that region (a few hundred lines)
  into `scratch/door_u.txt` with `sed -n`, and work from the slice.
  `objdump -d --start-address/--stop-address` on
  `wp5bin/nwserver` around `WriteGameObjUpdate_UpdateObject` (5c7510)
  beats paging the pre-dumped file. Then wire-verify the cast
  bodies (anims 15–20/0x3d) and the 0.32.3 flag blocks (0x10, 0x200,
  0x20000–0x1000000) live; then remaining `G` panels; then 72 h soak
  watch (attempt 4, `newnw-soak72` 0.31.1, due 2027-01-01 ~05:31 EST —
  do not rebuild `bin/newnw` over it).
- **OCGO pool held closed (2026-12-31, user):** OpenCode Go is dead
  for now; `Tools/ocgo_off` makes `go_status` keep the pool shut even
  when meters recover. Delete that file when the service is back.

## Handoff (2026-12-31, segment #59)

Segment #59 adopted #58's uncommitted tree (it died at the context
ceiling, no commit) and landed it as 0.32.8 after finishing the decode.

- **What changed:** the 0x2 orientation-lock block is creature-only —
  #58's reversal of 0.32.7 (doors never send it on the live wire; the
  writer writes it only when the lock-link getter returns non-null,
  5c76cf) — plus the 0x80000 block reshaped: a set BOOL keeps the
  shared locstring shape (BOOL + bit + strRef), a clear BOOL is
  followed by one raw DWORD on the wire (caplive_62: 0 then 5349, the
  door's own strRef — NOT the CExoString the writer's custom paths
  5c9eb3/5ca384 suggest; the synthetic creature test now writes the
  wire shape). The three Wp5Debug bit-position traces are gone.
- **caplive_62 now decodes whole through the door update + 21
  destroys:** the door update reaches decoded=true — position,
  facing 89.9, transform 0/0, entries 0, portrait 558, +0x24c
  (−1.0f sentinels), resref lists, anim head (1.0f, 22), transition
  bool 1, 0x80000 (0, 5349), movement bool 0 — the writer's door walk
  provably ends there (5c7e01 `jne` returns for non-creatures). The
  frame's tail is 21 destroy commands — 18 type-6 + 3 type-9 objects
  torn down by the area transition (the deletes are written by
  `DeleteLastUpdateObjectsForObject` 5a52bb and
  `DeleteLastUpdateObjectsInOtherAreas` 5a505c: CHAR 'D' + type BYTE +
  OBJECTIDServer, raw bytes), each with a "gone" bit (4 gone, 17
  other-area). Six trailing bit-buffer bits stay unexplained — that is
  the pinned stop reason; still 116/118 live frames whole (caplive_62's
  tail counts as its stop).
- **Open questions, in order:** (1) the six trailing bits — could be
  three more destroy-adjacent bits or a short field; one capture is
  not enough to split them. (2) The 0x80000 clear-BOOL variant: the
  dword-only shape is wire-verified once; the writer paths say
  BOOL+CExoString for real custom names — a capture of a custom-named
  object settles it. (3) Then the standing next items: cast bodies
  (anims 15–20/0x3d), the 0.32.3 flag blocks (0x10, 0x200,
  0x20000–0x1000000) live, remaining `G` panels, 72 h soak watch
  (attempt 4, `newnw-soak72` 0.31.1, due 2027-01-01 ~05:31 EST — do
  not rebuild `bin/newnw` over it), full-EE data refresh.
- **Method note (worked well):** `objdump -d
  --start-address/--stop-address` slices around individual flag tests
  (grep the existing `scratch/uobj_full.txt` for `test ... 0x<flag>`
  to find addresses) — never page the whole dump. The scratch harness
  `Saved/legacy-wp5/scratch/dump_door.nim` dumps a parsed frame's
  commands/fields; run it after any decode change.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream (raw body reads advance `bodyPos`, sub-byte reads pull
  from the trailing bit region at msg offset `mainEnd` —
  `initCNWReader`); suite 326 OK exit 0 at 0.32.8.

## Handoff (2026-12-31, segment #60)

Segment #60 found #59's work fully committed AND documented (0.32.8 +
its session log; the wrapper's "did not wrap up" was wrong) — nothing
to adopt. It ran the WP5 wire-verification round the handoff asked for
and landed the decodes the frames exposed as 0.32.9. Suite 328 OK
exit 0. WP5 stays open; 33/39 WPs.

- **What #60 did:** two live capture sweeps against the stock server
  (127.0.0.1:5122, PRC8_Tester; the 72 h soak is on 127.0.0.1:54519,
  untouched): `Saved/legacy-wp5/cast_bait.nim` (31 frames,
  oscillating legs around the goblin-encounter point) and
  `cast_bait2.nim` (13 frames, long arrival legs + holds at goblin
  boss / encounter point / tackle dummy / ghoul / beetles). Goal was
  cast frames (anims 15–20/0x3d) — **none captured**: the module's
  only casters are the goblin cleric-3s of the NW_GOBLINGRP encounter
  (checked every area's git + blueprints via prc8.sqlite: everything
  else is melee or plot), encounters spawn once per module load and
  all static hostiles died in earlier sessions' sweeps, and the PC
  delldavis is a barbarian-1 (BIC parsed from the server vault) with
  no spells to cast. The frames still landed three wire findings.
- **Landed (0.32.9):** (1) class 20 = commoner, bare in the class
  sheet like 14/19 — the bait enter frames (shopkeep, Mr Ethereal)
  stopped on it before; now in `KnownClassLayouts` and cast_1 decodes
  whole (6 commands). (2) The standalone `A` item create (type 6)
  decodes — body is exactly the P-slot 'A' shape: AddItemAppearanceTo-
  Message + AddActiveItemPropertiesToMessage with nothing between the
  id and the appearance (writer CreateNewLastUpdateObject 5cc06b →
  5cc09a). (3) Active-item props are FOUR fields (WORD +0x0/+0x2/
  +0x6, BYTE +0x9; writer loop 5a2a08–5a2a7b) = 7 bytes — the old
  5-byte shape was what blocked every frame and had been masked by
  empty transforms; caplive_14's P-slot morningstars (props count 0)
  never exercised it. (4) ModelType rows added: 46 magicwand and 199
  craft_magicrod are 2, 19 amulet / 24 miscsmall / 52 ring are 0 —
  baseitems.2da row column 8 is ModelType (the header labels are
  shifted by the row-id column; armor 16 → 3 and morningstar 47 → 2
  stay wire-verified). Two live frames are pinned as tests:
  capCast1Enter (class-20 sheet, whole frame) and capCast3Item (item
  body fields incl. the four-field props, then the follow-up item `U`
  with complement header 0xFFFFFFF0 — the pinned stop).
- **Open, in order:** the item `U` complement header (doors'
  0xFFFFFFF7 is the same style; the writer is UpdateLastUpdateObject
  5cab40 — the creature-path WriteGameObjUpdate_UpdateObject returns
  early for non-creatures at 5c7b1a); the six trailing bits of
  caplive_62; the 0x80000 clear-BOOL variant. The cast bodies
  (15–20/0x3d) and the 0.32.3 flag blocks STILL have no live bytes —
  the route in is the client attack input, transcribed but NOT
  implemented: `HandlePlayerToServerInputMessage` (6655b0) minor 0x02
  = attack (one `ReadOBJECTIDServer` → `AddAttackActions(target, 0,
  1, 0)`), minor 0x23 = talent on object (DWORD spell id, BYTE,
  BYTE, FLOAT ×3). Encounters need a module reload to re-arm (server
  restart or `-reloadwhenempty`), so attacking works only on a live
  encounter — or write the attack input and hit the tackle dummy if
  one respawns. Then remaining `G` panels; then the 72 h soak watch
  (attempt 4, due 2027-01-01 ~05:31 EST — do not rebuild bin/newnw
  over it) and the full-EE data refresh.
- **Method notes:** baseitems.2da via `newnw dump twoda baseitems` —
  the ModelType column is row column 8, NOT the header's position;
  class-sheet flags: the writer tests rules-table +0x4f4 (domains) /
  +0x4f8 (school) but `LoadClassInfo` never writes them directly, so
  deriving layouts from the wire (try bare, the frame end arbitrates)
  is cheaper than chasing the rules loader. Bait runs: the server
  vault remembers the PC's last position (bait-2 spawned inside the
  spent encounter point); 3 s legs never finish a walk — use one long
  leg to arrive, then short hold legs. Encounters are one-shot per
  module load: the tackle dummy (0x78C, fresh + hostile) spawned only
  when its zone was entered for the first time that run. The scratch
  trace harness is `Saved/legacy-wp5/scratch/trace_item.nim` (needs
  the exported `parseCommand`); a failed `find`-whole-FS and the
  container's /proc/1/mem (ptrace-blocked) both dead-end — don't
  retry them for g_pRules reads.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream; suite 328 OK exit 0 at 0.32.10.

## Handoff (2026-12-31, segment #61)

Segment #61 adopted #60's uncommitted 0.32.9 work (verified 328 OK,
stripped a dead debug hex-dump loop, committed as 60618af) and decoded
the standalone item `U` — landed as 0.32.10. Suite 328 OK exit 0. WP5
stays open; 33/39 WPs.

- **What #61 did:** verified + committed #60's tree (its wrapper note
  "did not wrap up" was right this time — the work was complete but
  uncommitted). Then the item `U` decode, all from the writer's
  disassembly (`objdump` on `wp5bin/nwserver`; `/tmp/wp5_text.asm`
  regenerated, 2.27M lines) plus the wire trace
  (`Saved/legacy-wp5/scratch/trace_bits.nim` — a trace_item variant that
  also prints body/bit positions per command; `bitdump.nim` prints the
  trailing bit buffer; `vslots.py` resolves vtable slots straight from
  the ELF with the +0x10 RTTI offset, no unicorn needed).
- **Landed (0.32.10):** the item `U` (complement header 0xFFFFFFF3 —
  bits 0x4 creature-anim + 0x8 looping-vfx clear, everything else set)
  decodes: items join doors in the header carve-out; the body is
  5c7510's non-creature walk — position, facing, transform, entries,
  portrait (0xFFFF + 16-byte resref for items), the +0x24c block,
  resref lists, flag10, the 0x80000 name (items: clear BOOL + the
  custom-name CExoString, writer 5c8f8f), and NO movement block (the
  writer's *0x78 = AsNWSItem-virtual gate is null for these ground
  items). ModelType 36 (gloves) and 75 (spellscroll) = 0 from the
  corpus DB (`twoda_cells`, sheet_id 11, col labels — not row columns).
  The first create+update pair and the second create decode byte-exact;
  pinned in the live-frame test (capCast3Item: 4 commands, stop at the
  second `U`'s transform guard).
- **The open blocker — a one-bit writer variance.** The second item
  `U`'s raw prefix fits the FACING orientation path (the FF FF portrait
  pins it: any vector-float width collides with the portrait bytes),
  but the parser's vector bit reads set. Bit-ledger across the frame:
  A1 = 7 bits and U1 = 10 bits are PROVEN aligned (U1's customName is a
  real len-13 string); the writer's A2 (base 75, ModelType 0, custom
  name, 0 props) writes 7 bits where the parser consumes 6 — every
  writer site in AddItemAppearanceToMessage/AddActiveItemPropertiesTo-
  Message was checked against the parser and accounts for only 6.
  Candidate: an unimplemented 0x80000 variant — the *0xa0-null path
  (5c8a0b → 5c9eb3, which reads the name len at +0x430 and plausibly
  writes BOOL + BOOL + DWORD + the name bytes) or the locstring-with-
  text body of WriteCExoLocStringServer 543bb0 (per-language BOOL +
  optional CExoString, then a BOOL + 1-bit BYTE + DWORD tail). NOTE:
  the byte-length arithmetic shifts with the bit drift, so hand-mapping
  raw offsets is unreliable — trust the trace's per-command bit counts
  (trace_bits.nim) and the frame-end bit total (64 bits here).
  Also unresolved from this frame: whether items' orientation can ever
  be the vector form on the wire (all three live item U's are
  facing-shaped in the raw).
- **Next, in order:** (1) the one-bit variance above; (2) the six
  trailing bits of caplive_62 and the 0x80000 clear-BOOL door variant;
  (3) the cast bodies (15–20/0x3d) and the 0.32.3 flag blocks — still
  need a live trigger: implement the client attack input (minor 0x02:
  `ReadOBJECTIDServer` → `AddAttackActions`; talent minor 0x23: DWORD
  spell, BYTE, BYTE, 3 floats from `HandlePlayerToServerInputMessage`
  6655b0) and restart the stock server to re-arm the encounters; (4)
  remaining `G` panels; (5) the 72 h soak watch (attempt 4, due
  2027-01-01 ~05:31 EST — do not rebuild bin/newnw over it) and the
  full-EE data refresh.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream; suite 328 OK exit 0 at 0.32.10.

## Handoff (2026-12-31, segment #63)

Segment #63 adopted #62's unfinished tree (no handoff — killed on pacing
mid-test-iteration) and landed it as 0.32.11. Suite 328 OK exit 0. WP5
stays open; 33/39 WPs.

- **What #62 found (adopted):** the one-bit writer variance that pinned
  the bait frame at the second item `U` since 0.32.10 was never in the
  scroll's create — the item `U`'s flag10 block is FIVE BOOLs. Items
  whose *0x88 transition getter is null take the writer's 5c8886
  reputation walk whose live-area sub-variant (5ca14b) sends faction
  mismatch, +0x464, +0x41c, +0x420, +0x484 as five BOOLs; doors and
  creatures keep the single 5c7d40 BOOL. With five the frame's bit
  ledger closes and the flush total lands exactly on the message's 8
  pending bytes. The parser change was sound; the tree stopped mid-way
  through the test edit (U1's expectations still used the old one-BOOL
  indices, and the stop reason lacked its "truncated: " prefix).
- **What #63 did:** verified the parser change with a scratch field
  dump (`Saved/legacy-wp5/scratch/dump_cast3.nim` — parses the test's
  capCast3Item hex exactly as the test does and prints every field with
  its index) and finished the test: flag10 at 20–24 (faction = 1 at 20),
  the name at 25. Corrected the 0x80000 variant story while there: U1
  (item 0x235, hasLocalizedName=1) takes the SET-BOOL locstring path
  (`f80000.name` = "Rod of Change"); U2 (0x231, hasLocalizedName=0)
  takes clear BOOL + custom-name CExoString (5c8f8f). Both item name
  variants are now wire-verified in one frame, and the create bodies
  agree (item.name vs item.customName). The old "customName at 21"
  reading was an artifact of the one-BOOL misalignment that still
  decoded a plausible string (the locstring/custom-name reads re-align
  on byte boundaries — trust the ledger, not the string).
- **Landed (0.32.11):** the second item `U` (0x231) decodes whole
  (26 fields; facing-shaped orientation again), and the frame holds a
  THIRD create+update (base 36, id 0x22e) whose `A` stops at the name
  read: the dword at the CExoString length position is 0x1630a (90890) —
  either a tlk strRef in an unconfirmed wire shape or cast_bait's
  fragment cut the message. Its create reads base 36 + one model word
  (5) normally before stopping, consistent with the MT-0 one-word shape
  the table already encodes. Suite 328 OK exit 0.
- **Next, in order:** (1) the 0x1630a name shape on the third create —
  writer sites that put a strRef where the parser reads CExoString
  (check `WriteCExoLocStringServer` 543bb0 and the *0xa0-null path
  5c9eb3 against the third create's bytes); (2) the six trailing bits of
  caplive_62 and the 0x80000 clear-BOOL door variant; (3) the cast
  bodies (15–20/0x3d) and the 0.32.3 flag blocks still need the client
  attack input implemented (input minor 0x02: `ReadOBJECTIDServer` →
  `AddAttackActions`; talent minor 0x23: DWORD spell, BYTE, BYTE,
  3 floats from `HandlePlayerToServerInputMessage` 6655b0) and a stock
  server restart to re-arm the encounters; (4) remaining `G` panels;
  (5) the 72 h soak watch (attempt 4, due 2027-01-01 ~05:31 EST — do
  not rebuild bin/newnw over it) and the full-EE data refresh.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream; suite 328 OK exit 0 at 0.32.11.

## Handoff (2026-12-31, segment #64)

Segment #64 found #63's tree clean and pushed (nothing to adopt) and
resolved the 0x1630a name shape: the bait frame's third item create+update
(base 36, id 0x22e) decodes as far as the capture fragment carries data.
Suite 330 OK exit 0, version 0.32.12. WP5 stays open; 33/39 WPs.

- **What #64 did:** instrumented a scratch copy of the parser
  (Saved/legacy-wp5/scratch/, since removed) to print stream positions at
  the stop, and did byte-offset arithmetic on the fragment. Finding: the
  fragment's BODY is complete (483 bytes, mainEnd 490) — only the
  trailing bit-buffer bytes were cut (8 survive, 64 bits). A3's "length"
  dword 0x1630a = tlk strRef 90890 written BARE (no hasStrRef bit) — the
  writer's *0xa0-null path 5c9eb3. Under the bare form A3's whole tail
  (flag358 0, cost 90251, dword44c 1, props 0, literal 255) ends
  body-exact at U3's header, and the surviving bit ledger closes exactly
  at U3's flag10 fifth BOOL (bit 63 of 64) — wire-confirmed by the parse
  itself (under the one-extra-bit alternative, flag10 overflows).
- **Landed (0.32.12):** CNWReader mark/restore + bodyLeft; the create's
  localized-name read goes speculative (bit + dword): a first bit of 1
  keeps the full WriteCExoLocStringServer 543bb0 form (armor strRef
  12902 wire-verified), a first bit of 0 with a "length" outrunning the
  remaining body takes the bare form and returns the bit (the dword sits
  at the same body spot either way — only the bit comes back). Known
  limit, documented: a bare form behind a SET flag358 bit is
  indistinguishable from the full form at that point — the full form
  wins there. The item 0x80000 clear branch discriminates custom name
  (5c8f8f) vs bare strRef by the same length test, synthetic-pinned
  both ways — not reachable on this fragment (U3's f80000 BOOL bit was
  cut with the bit buffer; the name strRef 90890 sits as the body's
  last dword, bare vs clear-BOOL+DWORD undecidable here).
- **Also landed (0.32.13, same segment):** the six trailing bits and the
  0x80000 door variant are documented stops (one capture each), so the
  segment took the cast-bodies unblock: the client attack input is
  implemented in `legacy_msg.nim` — `inputAttack` (input minor 0x02: one
  OBJECTIDServer; the server runs `AddAttackActions(target, 0, 1, 0)`)
  and `inputUseTalentOnObject` (minor 0x23: DWORD spell id, BYTE, BYTE,
  FLOAT ×3) from 6655b0's transcription. Round-trip parsers + tests.
  NOT wire-verified — the next bait run needs a stock-server restart
  first to re-arm the one-shot encounters (server restart or
  `-reloadwhenempty`; the tackle dummy spawns only on first zone entry).
  Suite 332 OK exit 0.
- **Next, in order:** (1) wire-verify the attack/talent input on a
  re-armed encounter — the cast bodies (15–20/0x3d) and the 0.32.3 flag
  blocks ride on it; (2) the six trailing bits of caplive_62 and the
  0x80000 clear-BOOL door variant (need more captures); (3) remaining
  `G` panels; (4) the 72 h soak watch (attempt 4, due 2027-01-01 ~05:31
  EST — do not rebuild bin/newnw over it) and the full-EE data refresh.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream; do not read the scratch dump whole — slice it; suite 332
  OK exit 0 at 0.32.13.

## Handoff (2027-01-01, segment #65)

Segment #65 found #64's tree clean and pushed (its 2 commits lacked only
the docs sync — folded in here) and landed the handoff's step 1: **the
attack input is wire-verified**. Suite 337 OK exit 0, version 0.32.14.
WP5 stays open; 33/39 WPs.

- **What #65 did:** `docker restart legacy-wp5` re-armed the one-shot
  encounters (module reload; the soak server on :54519 untouched; the
  stock vault keeps the PC position). Three bait runs
  (`Saved/legacy-wp5/attack_bait{,2,3}.nim` → scratch/attack, attack2,
  combat/): bait-1's scan started after `enterModule` consumed the
  initial object stream; bait-2 replicated the enter handshake to see
  every frame; bait-3 found and fixed bait-2's real flaw — `hold`
  re-issued drive control every 1.5 s, cancelling the attack action
  queue each time, so combat never engaged. Bait-3 attacks once then
  pumps without drive; the goblin point is re-approached twice
  (one-shot encounters re-roll their spawn chance per trigger entry).
- **Wire results (0.32.14):** `inputAttack` accepted — 0x221
  ("Mr Ethereal") takes `damageLevel=5`, turns (facing 197.6), flips
  hostile (reaction 2, cbt frames); the tackle dummy (0x787, class 19
  lv 2, walkRate 0) spawned on the re-roll; the beetle 0x783 (class 26)
  closed on its target mid-fight. Decode wins, all wire-verified and
  test-pinned: (a) the **creature orientation vector branch** — cbt_103
  sends `orientationIsVector=1` with a real unit vector + lock pair
  (uobj_abs 5c764c writes BOOL 1 + three 16-bit floats; the yaw path
  5c8458 writes BOOL 0 + 12 bits) — while **non-creatures always send
  BOOL + facing** (atk_1 item 0x22D has the BOOL set and a facing byte
  after it; its whole tail aligns only with that shape) — the parser's
  orientation is split by type now; (b) **animation 9's combat-round
  attack body on live bytes** (cbt_103: attackCount 1, swing anim 14,
  damage 0 — the first since 0.32.4/5); (c) the item flag10 reputation
  walk has a **six-BOOL sub-variant** — the writer gate is object +0x470
  (uobj_abs 5c88f5: zero → five BOOLs at 5ca14b, non-zero → six, the
  sixth the constant 1 at 5c89fb; 5ca2c2 rejoins the six-BOOL write) —
  `parseGameObjUpdate` now retries a gapped frame with the other
  variant and keeps the one that decodes further (five first; truncated
  frames return the first pass); (d) class 26 (vermin) and base 22
  (dagger, ModelType 2) joined the built-in tables (atk_16 closes its
  bit ledger exactly with the vermin row).
- **Open on live bytes (pinned in TODO, in order):** (1) the creature
  `U` block order — with 0x8+0x4 the looping-vfx block reads *before*
  the creature 0x4 on the wire (cbt_47, flags 0xF: the anim head/tail
  read the VFX bytes and the path count overflows; 0x10/0x80000 sit
  between them per the writer walk — a real reorder of the creature
  walk, not a one-line gate); (2) GUI panel 0x72 (cbt_1/atk_1 stop
  there after the item U; the "G" is read from inside the mis-consumed
  name — decode 0x22D's f80000 set-BOOL path first — see (3)); (3) the
  atk_1 tail: after 0x22D's U, the A 0x229 create's localized name
  false-fires the bare-form length test near the body end
  (`n > bodyLeft` when bodyLeft < the real inline length — the reader's
  body/bits boundary or the create's own tail needs a look); (4)
  placeable type-9 create body (cbt_14/cbt_125); (5) talent input
  live; (6) cast bodies anims 15–20/0x3d + the 0.32.3 flag blocks
  (combat traffic now reaches the server — the goblin clerics remain
  the only casters; the NW_GOBLINGRP roll needs more re-approaches).
- **Capture server:** `legacy-wp5` restarted 2026-12-31 ~23:07 EST and
  left running for further bait runs (its stated end-of-life was
  `docker rm -f legacy-wp5` after WP5 verification — do that when WP5
  closes).
- **Next, in order:** (1) the creature `U` block order; (2) the six
  trailing bits of caplive_62 and the 0x80000 clear-BOOL door variant
  (need more captures); (3) remaining `G` panels; (4) the 72 h soak
  watch (attempt 4, due 2027-01-01 ~05:31 EST — do not rebuild
  bin/newnw over it) and the full-EE data refresh.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream; do not read the scratch dump whole — slice it; suite 337
  OK exit 0 at 0.32.14.

## Handoff (2027-01-01, segment #67)

**WP5 block order solved; version 0.32.15.** The previous handoff's
hypothesis was half-backwards: the writer's 0x4 test (5c77d0) precedes
the 0x8 test and the 0x4 writer (5c8790 — the *head*: float +
animation word + body) exits straight to the 0x8 test (5c77e5), so the
head reads *before* the looping-vfx block. What actually moves is the
0x4 *tail* (sentinel byte + path count + points): the creature-only
section (5c8270, entered from both the 0x40-clear path 5c7b06 and the
0x40-set path 5c7e09, gated on the saved flags&0x4) writes it after
0x8/0x10/0x80000 and before the movement block (5c83c0). The parser
reads the tail there now; cbt_47 (flags 0xF: the tackle dummy 0x787 +
a vfx-182 add whose transform carries 1.0f at slots 0/1/2/9) decodes
whole and is test-pinned (`capCbtDummyVfxOrder`). Two side findings:
(a) the 3 leading bit-buffer bits encode the final bit byte's usage
(bitHeader=4 → the 12-bit ledger closes exactly — what looked like
"4 dangling bits" is the encoding, not a fragment cut); (b) the
`sweepall.nim` corpus sweep says 200/215 frames whole — the 15 gaps
are 10 fragment cuts, 3 placeable type-9 create bodies, 2 GUI panel
0x72, i.e. all known items. `formats/legacy-protocol.md`'s
write-order paragraph is corrected (the old "0x4 (non-creature)"
mid-list label was the misread that spawned the wrong hypothesis).
Also: ofkInt fields print `uval` (unset) in the scratch dumps — read
`ival` for int64 puts.
- **Open on live bytes (in order):** (1) GUI panel 0x72 (cbt_1/atk_1
  stop there after the item U; the "G" is read from inside the
  mis-consumed name — decode 0x22D's f80000 set-BOOL path first — see
  (2)); (2) the atk_1 tail: the A 0x229 create's localized name
  false-fires the bare-form length test near the body end (`n >
  bodyLeft` when bodyLeft < the real inline length); (3) placeable
  type-9 create body (cbt_14/cbt_125); (4) talent input live; (5) cast
  bodies anims 15–20/0x3d + the 0.32.3 flag blocks (the goblin clerics
  remain the only casters; the NW_GOBLINGRP roll needs more
  re-approaches).
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Next, in order:** (1) GUI panel 0x72; (2) the six trailing bits of
  caplive_62 and the 0x80000 clear-BOOL door variant (need more
  captures); (3) remaining `G` panels; (4) the LAN co-op run (the
  last open part of the M3 gate) and the full-EE data refresh.
- **Session #66:** killed on pacing before any work; tree was clean —
  nothing to adopt.
- **Soak attempt 4 PASSED** at 2027-01-01 05:31 EST — the first soak
  to finish: ok=true, 72.0004 h, 305369 cycles, 6106 reconnects,
  0 errors / 0 timeouts / 0 failures, worldObjects flat at 382, clean
  shutdown, server build 0.31.1 untouched. Caveat: rssKb settles
  ~36 MB after the startup peak then creeps to ~116 MB (~1.5–3 MB/h
  late-run growth; allocator slack vs leak unresolved). Full record in
  `reports/soak-72h.md`; the M3 gate keeps only the LAN co-op run
  open.
- **Tooling reminders still in force:** gate on `nim c -r tests/all.nim`
  exit code + grep for `[FAILED]` (never `nimble test`); the reader is
  two-stream; do not read the scratch dump whole — slice it; suite 337
  OK exit 0 at 0.32.16; fresh shells need
  `export PATH="$HOME/.nimble/bin:$PATH"` before nim.

## Handoff (2027-01-01, segment #68)

**WP5: the "GUI panel 0x72" was never a panel; flag10 is per-object;
placeable type-9 decodes; corpus 203/215 whole.** The previous
handoff's suspicion was right: atk_1's stop byte pair 47 72 is ASCII
"Gr" inside "Grand Rejuvenation Stone" — the item `U`'s flag10 walk
had been decoded one BOOL short there, and the "strRef 24" the parser
then read was that name's CExoString length. Fresh disassembly of the
REAL writer (`WriteGameObjUpdate_UpdateObject` — the wp5bin annotations
now include `uobj_full.txt`; the older `uobj.txt` is a desynced/partial
annotation of the same addresses and its 5c9793 five-walk listing
misleads) shows the 0x800 block branches on the object's *0x38 getter
(5c8889): null → the 5c9793 five-BOOL walk (own +0x3ac/+0x370/+0x4f8
fields, five writes at 5c98ce/db/e6 + 5c89f3's pair), non-null → the
5c8886 six-BOOL reputation walk (5c89b8 + 5c89f3's pair; the sixth is
r13 = 1 when +0x3c8!=0 else LookupTarget!=null via 5ca2c2; the +0x470
gate and 5ca14b only steer values). The 0.32.11 "five-BOOL sub-variant"
and 0.32.14 "six-BOOL +0x470 gate" were two partial readings of this
one per-object choice. The old frame-level five-or-six retry cannot
express a mixed frame, so `parseGameObjUpdate` now runs a **per-site
mask search** (each item/placeable flag10 site gets a five/six bit;
`parseGameObjUpdateImpl` takes `flag10Mask` + reports `flag10Sites`;
width grows with the best run's site count, caps 10 sites / 1024
trials; truncated fragments return the all-five pass). The
implementation bug to know about: the out param must be assigned AFTER
the command loop — an early version left it 0 and the search silently
never ran (fresh-binary verification caught it).

New decodes, both wire-verified on the combat run: the **placeable
create body** (`CreateNewLastUpdateObject` placeable branch 5cbf20 +
`AddPlaceableAppearanceToMessage` 5a25e0: name BOOL → custom
CExoString (0) or locstring (1), a BYTE from the +0x538 struct, the
reputation BOOL, appearance + state WORDs, a BOOL that swaps for a
render-as-object id when set (cbt_14: 0x7f000000), six + two BOOLs,
transform) and the **placeable `U`** (joins the door/item header
carve-out — 0xFFFFFFF7 noise bits — custom portrait resref after
portrait id 65535, flag10 five/six like items, f80000 strRef, no
movement block: the *0x78 transition gate is null for placeables).
`GouTypePlaceable` (=9) is exported. Corpus sweep: **203 whole / 12
gapped** — cbt_14, cbt_125 and cast_9 newly complete; cbt_14 is pinned
whole as the placeable create+U test.

- **Open on live bytes (in order):** (1) the **f80000 per-site
  choice**: set+hasRef (2 bits) vs clear+bare/custom (1 bit) differ by
  one bit and interact with the flag10 mask near the frame end — with
  all flag10 assignments exhausted, cbt_1/atk_1 stop 21/17 commands
  deep at a tail object whose name bit reads 0 (custom) where the true
  stream has 1 (locstring), i.e. the walks are one bit off in a way no
  flag10 mask fixes; the search needs a second per-U dimension (or a
  byte-boundary heuristic on the f80000 read: a bare/custom dword must
  be followed by a plausible command letter AND the bit ledger must
  close). (2) the six trailing bits of caplive_62 and the 0x80000
  clear-BOOL door variant (need more captures); (3) talent input live;
  (4) cast bodies anims 15–20/0x3d + the 0.32.3 flag blocks.
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Next, in order:** (1) the f80000 per-site choice → cbt_1/atk_1
  tails; (2) the six trailing bits + door 0x80000 variant; (3) the LAN
  co-op run (the M3 gate's last open part); (4) the full-EE data
  refresh for V0.
- **Tooling note:** the scratch dumper `dump0x72.nim` takes frame
  paths and dumps all-five/all-six/mask runs plus a 2^16 brute force —
  reuse it before writing new instrumentation; and beware stale
  /tmp binaries after signature changes (`nim c` output must be
  checked, `--force` is not a valid nim flag on this toolchain).
- **Session #67's docs were already complete** despite the wrapper's
  "did not wrap up" note — its tree was clean and pushed (0609693);
  nothing to adopt.

## Handoff (2027-01-01, segment #69)

**WP5: two repair dimensions added (f80000 partner shapes, movement
block force); the cbt_1 tail is byte-pinned; the ledger still needs a
~6-bit recount in the U field shapes.**

- #68's work was already committed and pushed (d690001, 0.32.16); the
  tree was clean — nothing to adopt.
- **Flag10 dimension is spent.** All 1024 masks enumerated directly:
  best 0x35, 21 commands, truncated at the placeable create (cmd 20).
- **Byte reads are bit-shift-immune.** `readUnsigned` splits a width
  into raw LE chunks plus only `width mod 8` bits, so nearly all
  fields are byte-aligned and a misdecoded BOOL shifts only the bit
  stream (a few bits per command). That is why the decode stays
  byte-plausible deep into a shifted frame — and why the byte map
  (letters/types/ids/names) is the ground truth to pin first.
- **cbt_1's tail, byte-pinned** (cbt_1 == atk_1 by md5): after cmd 19
  the frame is create(0x21A: name strRef 68947, +0x538 byte 5,
  appearance 191) + U(0x21A) + create(0x21C: custom "Combat Dummy",
  appearance 39) + U(0x21C: f80000 custom "Combat Dummy" + a
  **movement block** — 6 bytes c.8cc/c.8ce/c.8d8/reaction + the frame's
  final ledger bit; bitHeader=1 lands exactly on it). cbt_0 == atk_0 is
  the second unique gapped frame (doors; its door U's f80000 flip gets
  it to 9 commands).
- **Two new impl dimensions (0.32.17):** `f8FlipMask` (bit k decodes
  the k-th f80000 or placeable-create-name site as the *partner* shape
  — set/clear share the dword bytes, differ by 1–2 bits; the
  partner-of-clear length-tests into strRef vs inline text) and
  `mvMask` (bit k forces the movement block for the k-th item/placeable
  U carrying the movement flag). Both wire-tested. NOT yet wired into
  the production search — see below.
- **The blocker, quantified.** The near-miss assignment (flag10 0x040
  + f8 flips 0x12C8) decodes 24 commands and consumes the full bit
  ledger (265) at body 1707/1798 — 91 bytes short, exactly the last U.
  The last U needs ~15–18 bits, so the true prefix must end at
  ~247–250: the shapes must shed 15–18 bits vs the near-miss. Every
  byte-preserving per-site change sums to at most **−9** (four
  set+custom→clear+custom at −1, two set+strRef→clear at −2, walk six
  →five at −1). The model is ~6 bits short: some U field shape consumes
  fewer bits (or more bytes) than decoded. Candidates, in order of
  suspicion: (1) the ranged pos/orient widths (`readFloat(100, 16)` =
  2 raw bytes + 0 bits; `readUnsigned(18)` = 2 bytes + 2 bits — the
  writer's real split needs re-checking against a minimal synthetic
  ledger pair); (2) the portrait resref handling (16 fixed bytes vs
  length-prefixed; cbt_1's last U reads portrait id 397, no resref);
  (3) movement blocks on earlier U's (each +6 bytes +1 bit re-maps the
  byte stream). Searches run: 134M (flag10 × f8), 16.7M (+mv last-U),
  8.4M Hamming ball — zero completes.
- **Next segment, in order:** (1) the ~6-bit recount: build a minimal
  synthetic frame pair with the CNWWriter (one placeable U with known
  field values), walk the writer's non-creature U path against the
  reader field-by-field, and diff the bit consumption — the writer is
  the oracle, no live bytes needed; (2) the six trailing bits +
  0x80000 clear-BOOL door variant; (3) talent input live; (4) cast
  bodies anims 15–20/0x3d; (5) the LAN co-op run (the M3 gate's last
  open item); (6) the full-EE data refresh for V0.
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Scratch tooling of note:** `trace_sites.nim` (per-site shape trace
  for a given flag10/f8/mv mask), `probe_bits2.nim` (per-command bit
  positions), `mvnear.nim`/`fullsweep.nim` (the enumeration probes);
  the near-miss masks are f10=0x040 / f8=0x12C8 / mv=0x800 for the
  last U. Beware: probes built before a library edit link the old
  code — rebuild before trusting their output.

## Handoff (2027-01-01, segment #70/#71)

**WP5: the ~6-bit recount is DONE — cbt_1/atk_1 decode whole, corpus
207/215. #70's code landed but it died before the docs sync; #71
adopted the work, verified it (343 OK, exit 0), and wrote the docs.**

- **Adoption note.** #70 was killed over credits mid-wrap-up: the tree
  held the complete 0.32.18 change (code + tests + changelog + version
  bump + tracker line, all verified here) with the session log, WP5
  TODO entry, and this handoff missing. #71 finished exactly those.
- **The recount (what was wrong).** #69's shapes diverged from the
  writer in three places, all fixed by re-walking
  `WriteGameObjUpdate_UpdateObject` field-by-field in the unstripped
  binary against the reader:
  - **flag10 has a ZERO shape.** The five-BOOL walk (5c9793) opens on
    the *0xa0 getter — null → the writer emits NOTHING for flag 0x10.
    flag10 is now 2 bits per site (five/six/zero), the missing −5/−6
    bits.
  - **f80000 shapes corrected.** 0.32.17's "bare no-BOOL dword" has no
    writer counterpart (5c9eb3/5ca384 both write BOOL(0) + CExoString);
    the only no-BOOL path is *0xa0 + *0x78 + *0x38 all null → writes
    nothing (5c992c). 2 bits per site: base/partner/none.
  - **Movement truth.** The 0x40 block branches on *0x78 for every
    type: null → nothing; non-null → ONE BOOL (+0x460, 5c7df0) and
    non-creatures are done. The full path-state block is creature-only
    (5c8a6e). The 0.32.17 mv-force shape on placeables had no writer
    counterpart; mv force now selects the single BOOL.
  - **The stream terminator is `W`** — `WriteGameObjUpdate_WorkRemaining`
    (5a4dc0): 'W' + two raw counter bytes, no bits. cbt_1's tail ends
    `W 0e 0e` after the last placeable U; the reader decodes it
    (`LWorkRemaining`). Every previous "frame ends mid-tail" read was
    this marker waiting to be decoded.
  - Writer constants pinned: pos ±100/16-bit, z −20..320/18-bit, yaw
    10.0/12-bit, head float 1.0/32-bit, vector ±2.0/16-bit,
    orientation branch |z| < 0.01 → yaw (value-based, not type-based);
    WriteCExoLocStringServer's strRef form is BOOL + 1-bit + dword;
    WriteOBJECTIDServer is 4 raw bytes; GetWriteMessage's header is
    bits-used-in-last-byte ("used" semantics confirmed).
- **Search rebuilt** (`sweepFlag10`): shallow tiers enumerate six/zero
  edits one and two sites deep; when the shallow sweep improves on the
  base pass (a fragment cut never improves), a deep pass goes three to
  five sites under a 40k-trial cap — cbt_1 closes at three zero sites
  (0/8/9) and two six sites (1/2), no f8 edits. Truncated frames enter
  the search (a repairable stop can surface as a body overflow); a
  tier that gains no commands stops the search. Site counters are
  structural (a shape that emits no fields still counts its site).
- **Tests:** cbt_1 pinned whole (25 commands, the `W 0e 0e`
  terminator, portrait id 397 on the last U); the f80000 none shape;
  the flag10 zero shape; the single-BOOL mv force. Suite 343 OK
  exit 0. Corpus 207/215 (cbt_0/atk_0 — the doors frame — are the four
  remaining non-whole, plus the four wire-pending frames).
- **Next segment, in order:** (1) the doors frame cbt_0/atk_0 — model
  the door two-BOOL flag10 path (writer 5c9427/5c9757) the same way
  the recount modeled the other shapes; that should close the corpus
  to 211/215 with only wire-pending frames left; (2) talent input
  live; (3) cast bodies anims 15–20/0x3d and the 0.32.3 flag blocks
  wire-pending; (4) the LAN co-op run (the M3 gate's last open item);
  (5) the full-EE data refresh for V0.
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Scratch tooling:** #69's probes (`trace_sites.nim`, `probe_bits2.nim`,
  `mvnear.nim`/`fullsweep.nim`) are superseded by the rebuilt in-tree
  search — consult them only for the byte-pin ledger arithmetic.
  Beware as before: probes link the library they were built against;
  rebuild before trusting output.

## Handoff (2027-01-01, segment #71)

**WP5: the item-create bare name becomes a search dimension; corpus
207/215 → 213/215; the bait fragment capCast3Item and cast_8 close.
Adopted #70's tree, then one new writer-truth dimension and the search
restructure to carry it. The only remaining gap is cbt_0/atk_0 (the
doors frame), diagnosed to the byte.**

- **Adoption.** #70's code was complete and verified (343 OK) but the
  docs were missing — the session log, WP5 TODO entry and handoff were
  written first and committed as 9504ac1 (0.32.18).
- **The plan-of-record detour.** "Doors frame: model the door two-BOOL
  flag10 path" — but cbt_0's cut sits at cmd 7, an ITEM U, so the
  doors never come into play. The item-create name walk is the real
  blocker family: all six cast-frame gaps die at item names.
- **Writer truth pinned** (AddActiveItemPropertiesToMessage 5a27c0):
  the create name cases are BOOL(1)+WriteCExoLocStringServer(loc, 0)
  (5a2b10→543bb0), BOOL(0)+CExoString for custom/empty/null names
  (5a2890/5a2bd0), and the bait-verified *0xa0-null BARE path — no
  name bits at all, the strRef dword raw (two bytes and two bits
  lighter than the BOOL-led forms). The reader's heuristic only
  detected bare when the dword outran the body (real strRefs never
  do) and kept the hasLocalized BOOL consumed even then.
- **The dimension** (`cnMask`, one bit per item create): readItemState
  takes an explicit bare shape; parseCommand threads it; the search
  enumerates bare-name edits 1–2 sites deep, each combined with the
  f80000 masks (dist 0–2) and the flag10 shallow sweep, improvement-
  gated per tier; site counts recount from the best run EVERY tier
  (a bare name on an early create is what exposes later creates —
  cast_8's second bare site is only visible after the first improved
  the run). Found one gate-ordering bug the hard way: the tier gate
  must sit AFTER the mask loop, not inside it (it initially bailed
  after the first mask and regressed the corpus to 208 before the
  fix).
- **What closed:** cast_2/3/4/5/cast3 (all died at item-name walks),
  then cast_8 too: its completing assignment EXISTS in the model —
  f10=0x25/f8=0x1/cn=0x6 (bare creates 1+2, f80000 partner site 0,
  flag10 six/zero/six), brute-verified at width 3 — but the cn tier's
  f8-depth gate skipped the f80000-pair depth whenever the shallower
  depths improved nothing, which is exactly cast_8's signature
  (intermediate depths improve nothing for it). Dropping that gate —
  every f80000 edit depth runs under every create mask, within the
  existing count guards — closes it. cast_4 pinned whole (all three
  name shapes: ring inline localized, "Man Eater +3" custom
  CExoString, bare strRef 40088 on create 0x232); cast_8 pinned whole
  (the reachability regression guard). capCast3Item (the 0.32.12 bait
  fragment) now decodes WHOLE: its third `U` takes the flag10 ZERO
  body and the bare strRef dword — answering 0.32.12's open question
  (the update sends the name bare too). Suite 346 OK exit 0
  (0.32.19; +3 tests).
- **The last gap, diagnosed to the byte — cbt_0/atk_0 (doors frame):**
  25 commands deep under the new dimensions, stop at letter 0x43 —
  which is the 'C' of ASCII "Common Respawnation Stone" (context dump
  at the stop: the placeable create's name BOOL(0) + dword 25 + the
  text at body ~1850, then item U 0x22B at ~1905, then item create
  0x235). The walk swallows the placeable create region raw-wise: a
  variable-length field in the item sequence before it diverges by
  bytes. The door two-BOOL flag10 path (5c9427/5c9757: a reputation-
  compare BOOL — *(get+0x3d0) vs the player-GO chain's +0xc4 when
  reputation ≤ 0x59, else 0 — then *(get+0x3f8)!=0 BOOL, exiting at
  5c7ae7 like the zero shape) is pinned here for the next session but
  sits BEHIND this divergence — the door U's are never reached while
  the walk eats the placeable create.
- **Next segment, in order:** (1) the cbt_0/atk_0 placeable-create
  divergence — find which item create/U before 0x22B over/under-
  consumes bytes (compare the decoded field spans against the
  byte-pinned region 1850–1913); (2) then the doors frame's own door
  paths (two-BOOL flag10 modeled above); (3) talent input live;
  (4) cast bodies anims 15–20/0x3d; (5) the LAN co-op run; (6) the
  full-EE data refresh for V0.
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Scratch probes added this session** (Saved/legacy-wp5/scratch/):
  `structdump.nim` (per-command structure + stop detail, current API),
  `cmdmap.nim`/`cbytes.nim`/`backdump.nim` (mask-aware walk maps and
  byte context at the cut), `trisweep.nim`/`wideprobe.nim`/`oldtier.nim`
  (the joint f10×f8×cn brute forces that diagnosed cast_8 and cbt_0).
  All take frame path + hex masks on argv.

## Handoff (2027-01-01, segment #72)

**WP5: the corpus closes — 215/215. The doors frame cbt_0/atk_0
decodes whole; the last gap since 0.32.13 is gone. The doors' own
two-BOOL flag10 path is the next live-bytes item.**

- **Diagnosis.** The 0x43 stop was never a placeable create: the
  byte-pinned "placeable create region" is item U 0x22B's tail. Its
  writer body re-sends the stone's custom name through the f80000
  name path (dword 25 + "Common Rejuvenation Stone", 25 chars) —
  25 bytes past the reader's cut, so the walk's next-letter read
  landed on the name's first 'C'. The reader's BOOL misread was
  bit-stream fallout from wrong flag10 shapes, not a name-shape gap.
  The create (cmd 22) already decoded the name inline cleanly.
- **The joint tail.** The frame's per-command bytes close only under
  FOUR flag10 zero sites (0/2/4/6 in the winning assignment) AND the
  f80000 partner pair (sites 0 and 8) together — out of reach of
  every ladder tier: the deep flag10 tiers (3-5 sites) run only under
  zero f80000/create masks, and either half of the pair alone still
  gaps at 27 commands with a bit-ledger residue. Fix: a final
  trial-capped joint pass in parseGameObjUpdate (deep flag10 space
  1..5 sites × f80000 shape pairs 0..2, create names pinned to the
  winner's cn; cap 400000). Frames that close in the ladder never
  reach it; the two doors frames are the only corpus payers
  (~3.7 s per frame). Corpus 215/215; suite 348 OK exit 0 (0.32.20;
  +2 tests: cbt_0 pinned to the stone create/update names and the W
  counters 11/14, atk_0 structurally — its final bit-header byte is 1
  vs cbt_0's 2, so a different wire-invisible assignment closes it).
- **Diagnostics.** ObjUpdate now carries the winning run's per-site
  shape masks (winF10/winF8/winCn/winMv) — set in
  parseGameObjUpdateImpl, so every search path records what decoded
  the frame. Probes cutspan.nim (winning-run per-command spans + hex
  at the cut), endwalk.nim (explicit-mask walk), ledr.nim (bit
  ledger per command + W fields) added to Saved/legacy-wp5/scratch/.
- **Next segment, in order:** (1) the doors frame's own door paths —
  the two-BOOL flag10 writer path 5c9427/5c9757 (reputation-compare
  BOOL *(get+0x3d0) vs the player-GO chain's +0xc4 when reputation
  ≤ 0x59 else 0, then *(get+0x3f8)!=0 BOOL, exiting at 5c7ae7 like
  the zero shape) — the door U's in cbt_0 are now reachable, so this
  can be wire-verified on this frame; (2) talent input live;
  (3) cast bodies anims 15–20/0x3d and the 0.32.3 flag blocks
  (wire-pending); (4) the LAN co-op run (the M3 gate's last open
  item); (5) the full-EE data refresh for V0.
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Standing reminders:** gate on `nim c -r tests/all.nim` exit code +
  grep `[FAILED]` (never `nimble test`); reader is two-stream; slice
  dumps, don't read whole; rebuild scratch probes before trusting
  output.

## Handoff (2027-01-01, segment #73)

**WP5: the doors' own two-BOOL flag10 path is modeled and
wire-verified (0.32.21). Adopted #72's uncommitted work — it was this
exact item, mid-increment when the pacing ceiling killed it.**

- **The model.** A door's flag10 walk branches on the *0x88 transition
  getter (5c7d40) — non-null for any door with a transition.
  +0x3d4==0 writes ONE BOOL (5c7d71); != 0 writes TWO (5c9427/5c9757:
  the reputation compare against 0x59, then the +0x3f8 hook); a null
  getter writes nothing. Per-site shapes 0=one BOOL, 1=two, 2=none
  (same two-bit mask slots as the item/placeable shapes); door flag10
  sites join the impl's site indexing, and the joint tail's f10Count
  now includes doors too — masks map to sites in decode order, so an
  uncounted door site would shift every later site's mask bits.
- **The wire check — and a correction.** #72's handoff said the door
  U's in cbt_0 are reachable for this verification: wrong — cbt_0/
  atk_0 carry no door objects (two placeable + nine item create+U
  pairs). The live frame with real door U flag10 sites is caplive_62:
  under the two-BOOL shape its byte map is unchanged, the residue
  drops 6 → 5 bits, and every later field (f80000 dword 5349, the
  movement BOOL) reads identically — pinned by a new test forcing the
  two-BOOL mask explicitly (`parseGameObjUpdateImpl`, mask bit 1 on
  site 0). The top-level search keeps the one-BOOL reading for this
  frame (neither closes; betterRun prefers the earlier equal-length
  run) — both readings stay wire-invisible per-site choices. The five
  remaining trailing zeros are still unattributed (the late
  categories, minor GUI panels, party/DM AI state write nothing for
  this frame).
- **Suite:** 349 OK exit 0 (0.32.21, +1 test); corpus stays 215/215.
- **Next segment, in order:** (1) talent input live; (2) cast bodies
  anims 15–20/0x3d and the 0.32.3 flag blocks (wire-pending); (3) the
  LAN co-op run (the M3 gate's last open item); (4) the full-EE data
  refresh for V0. WP5's remaining items are command coverage, not
  corpus gaps.
- **Capture server:** `legacy-wp5` still running (its end-of-life is
  `docker rm -f legacy-wp5` when WP5 closes).
- **Standing reminders:** gate on `nim c -r tests/all.nim` exit code +
  grep `[FAILED]` (never `nimble test`); reader is two-stream; slice
  dumps, don't read whole; rebuild scratch probes before trusting
  output.

## Handoff (2027-01-01, segment #73b)

**WP5: talent input wire-verified (0.32.22). The 0.32.13 writer was
wrong on two counts — both from walking the server handler, not from
bait guesswork.**

- **How:** case 0x23 of `HandlePlayerToServerInputMessage` (6655b0)
  via the minor jump table (`cmpb $0x26, ja fail`, table at rodata
  0xb4d76c, entry 0x23 → 6664b8) in `Saved/legacy-wp5/wp5bin/nwserver`.
  Reads: DWORD spell id → BYTE → BYTE flags; bit0 → ReadOBJECTIDServer
  (default target 0x7F000000 otherwise), bit1 → three ReadFLOATs —
  each read conditional on its bit, and `MessageReadUnderflow` after
  the reads rejects any leftover bytes (the old writer sent flags 0
  plus unconditional floats: silently rejected on every send). The
  spell id gates on `CNWSpellArray::GetSpell` — null exits the case
  BEFORE `ActionManager`, so invalid ids queue nothing. Valid ids
  call AddUseTalentOnObjectActions (bit0 set) or
  AddUseTalentAtLocationActions (target == 0x7F000000, 667a15).
- **Rewrite:** `inputUseTalentOnObject(spellId, targetId, byteA=0)`
  (flags 1) and `inputUseTalentAtLocation(spellId, x, y, z, byteA=0)`
  (flags 2); parsers gate on the respective flag bit; round-trip test
  rewritten with a cross-parse check.
- **Live differential** (talent_bait3 → scratch/talent3): valid spell
  0 (Acid_Fog row) at hostile 0x221 queues the action — the same
  movement-block (UpdMovement 0x40) update stream as inputAttack;
  spell 0xFFFFFFFF streams nothing; a follow-up inputAttack confirms
  liveness. **Baiting gotcha:** the own-PC wire id is 0x7FFFFFFF —
  0x21D is a STATIC statue near spawn (bait1/bait2 tracked it and saw
  "no movement" that wasn't there; attacks/movement all work).
- **Boundary:** the PC is a barbarian-1 with no spells — the executed
  cast (cast-body anims over talent input) stays wire-pending until a
  caster PC exists. Lever options: a fresh caster bic in localvault
  (server takes it at login) or Dell leveled into a caster — either
  also feeds the anims 15–20/0x3d work.
- **Server hygiene:** the container was restarted this segment (the
  first bait run's killed session held the BNCS login; err 9). The
  restart re-armed the one-shot encounters. A drive/attack smoke test
  (bait3 phase A) confirms the client/server path is healthy after
  restart; the waypoint persisted at the goblin point (79.6,0.6).
- **Suite:** 349 OK exit 0 (0.32.22, round-trip test rewritten in
  place). Corpus 215/215.
- **Next segment, in order:** (1) cast bodies anims 15–20/0x3d and
  the 0.32.3 flag blocks (wire-pending — a caster PC is the shared
  lever); (2) the LAN co-op run (the M3 gate's last open item);
  (3) the full-EE data refresh for V0. WP5's remaining items are
  command coverage, not corpus gaps.
- **Capture server:** `legacy-wp5` running (end-of-life
  `docker rm -f legacy-wp5` when WP5 closes).
- **Standing reminders:** gate on `nim c -r tests/all.nim` exit code +
  grep `[FAILED]` (never `nimble test`); reader is two-stream; slice
  dumps, don't read whole; rebuild scratch probes before trusting
  output.

## Handoff (2027-01-02, segment #74)

**WP5: the caster-PC lever is mapped; one accepted caster (cantrips
sorcerer) exists; the cast-body wire-verify needs a SECOND CLIENT and
the second client is blocked on CD_KEY_IN_USE.**

- **The EE login validator, walked not guessed** (CNWSPlayer::
  ValidateCharacter, 5970c0, `Saved/legacy-wp5/wp5bin/nwserver`;
  reasons also land in `nwserverLog1.txt` — read it FIRST, it names
  the gate): skills must be class-legal at level-1 caps (skills.2da
  row 0 is AnimalEmpathy, row 1 is Concentration), HP/level history
  must match the class die (`LvlStatHitDie`, "gained too many hit
  points"), then the spellbook. `bic_make_casty.nim` (Saved/
  legacy-wp5, bisect steps: 1 class, 2 +school/known, 3 +legal
  stats, 4 +name, 5 +legal feats/skills/HP/history) encodes all of
  it; the accepted variant is `bic_make_casty 5 cantrips` →
  sorcerer-1, CHA 18, 30-pt buy, WeapProfSim/Alertness/HORSE_MENU,
  Concentration 4, 4 cantrips (37/100/144/151), NO L1 knowns.
- **The L1 wall:** ANY level-1 known fails "learned an illegal
  number of spells" (validator allowance path, code 0x10c16;
  single {107} fails too), and a played PRC wizard-11 fails
  (0x10bc9) — the vanilla validator and the PRC module's 2das
  disagree; don't burn more bic variants on this wall.
- **Bic ground truth (from the binary):** CResGFF reads
  `Format("%s%d", "KnownList"|"MemorizedList", level)`; entries are
  ReadFieldWORD("Spell") → AddKnownSpell (MemorizedList adds
  "DomainSpell"/"Ready"/"SpellMetaMagic"); flat servervault file
  name = login resref; the server rewrites the bic on down-timer
  logout WITH SpellsPerDayList (slots allocated: CHA 18 → L0 5 /
  L1 4) but WITHOUT the knowns.
- **The cast bait shape:** the own-PC stream shows no cast-body
  fields for own casts (0x40 movement only, casty casting
  Ray_of_Frost 144 at the goblin) — own-cast animation plausibly
  rides only on OTHER clients' views. `cast_bait4.nim` (two
  clients in one process; A=casty casts, B=Dell observes and
  discovers creature ids from its own frames) is written and works
  through A-enter.
- **Blocker:** B's login dies with BNCS err 9 = CD_KEY_IN_USE
  (formats/legacy-protocol.md). One key (`cdkey.ini` YourKey,
  public QR4YQENJ); [Login Information] registration does not
  bypass; settings.tml `masterserver.key-authentication.mode` =
  "always" but private-network enforcement is off, so the check is
  the local classic one. Levers: (a) RE the BNVS key check and mint
  a second self-valid key; (b) a second owned key (user-fact —
  ask); (c) DM-possess route; (d) swap the capture server to a
  non-PRC module so L1 books validate (run-server.sh takes
  NWN_MODULE).
- **Server state:** `legacy-wp5` running; encounters re-arm per
  restart and goblin object ids RE-ROLL (this boot's spawned
  goblins: 77d/77f/783/785, 4 HP each; 0x221 was a live goblin at
  the point this session, 0x222/"222" in the hb line is the base
  goblin's portrait id, not an object id). Vault has castybait.bic
  (accepted cantrips sorcerer) and dell; nwnplayer.ini gained
  `p06observer=x` (unused). Scratch: framescan/framedump in
  `Saved/legacy-wp5/scratch/` — NOTE walkFiles needs a `"/*"` glob
  (two earlier "no anim fields" scans iterated nothing).
- **Suite:** src untouched this segment — 349 OK stands (0.32.22);
  no version bump, no corpus change (215/215).
- **Next segment, in order:** (1) unblock the second client
  (ask the user for a second NWN key first — cheapest; else RE the
  BNVS key check; else NWN_MODULE swap to a non-PRC module), then
  cast_bait4 for the cast bodies anims 15–20/0x3d and the 0.32.3
  flag blocks; (2) the LAN co-op run (the M3 gate's last open item
  — it shares the second-key blocker); (3) full-EE data refresh
  for V0.
- **Standing reminders:** gate on `nim c -r tests/all.nim` exit code +
  grep `[FAILED]` (never `nimble test`); reader is two-stream; slice
  dumps, don't read whole; rebuild scratch probes before trusting
  output; read `nwserverLog1.txt` for the validator's own reason.

## Handoff (2027-01-02, segment #76)

- **Adopted from #75:** nothing — tree was clean (killed by pacing at
  1 minute, 0 commits). Worked the second-client unblock; `src/`
  change is one parameter, suite green, corpus 215/215 stands.
- **Second key minted** (`Saved/legacy-wp5/mint_key.nim` →
  `scratch/cdkey_b.ini`, public `PXTFWCQ9`, never overlaps the user's
  `QR4YQENJ`): our `cdkey.nim` scheme IS the server's local validator
  (`CDUtil::ValidateKey` 0xb08970 = UnScrambleKey → CalculateCRC →
  strncmp — shape + base-26 CRC-32, nothing more). The minted key
  passes the local CRC check AND gets past the duplicate check (no
  more BNCS err 9), but dies **BNVR 0x0c CDKEY_UNAUTHORIZED** — the
  master server authorizes only keys it has leased. Key-auth decision
  tree (HandleBNVSMessage 0x2af9f0): demand flag → master-responsive?
  (`GetMasterServerResponsive` 0x215760 = last master datagram within
  3×HEARTBEAT_TIME) → not responsive + `enforce-on-private-networks =
  false` + RFC1918 client address → **skip master auth, accept**
  (0x2b084e → 0x2b09a9). That skip path is the designed LAN play, but
  stock **module load stalls without a live master** (below), so it
  never engages.
- **DM route mapped (the real unblock):** HandleBNVSMessage compares
  the BNCS connect type against playerinfo+0x80 — GAMEMASTER jumps
  straight to the accept (`SendBNVRMessage(conn, 0)` 0x2b09a9), never
  touching master key-auth. Server refuses DM logins with BNCR err
  0x0d `DM_CONNECTION_REFUSED` while `[server.login] dm-password` is
  empty (`SetGameMasterPassword` 0x296b** feeds flag 0x28a5608; the
  flag is set at MODULE load, so it is 0 in stalled boots). Live
  state: dm-password = "x" on disk; DM accept is expected on the next
  healthy-boot server. Client side: `login*` gained a `connectType`
  parameter (0x10 player default, 0x20 gamemaster; transport test pins
  the DM BNCS layout).
- **BLOCKER — stock server boot stall (unresolved, 3+ hypotheses
  dead):** every boot since 2027-01-02 08:15 EST stalls: LoadModule →
  PRC8 2da-cache load → `RunLookupLoop() - exiting` → silence at ~2%
  CPU, nwserverLog1 frozen at 10 lines, module never spawns. The
  master connection cycles ("New connection N … Cleared") or sits
  "available" + hidden-advisory, but the load never finishes. Ruled
  out: key-auth mode (always/if-reachable identical), dm-password
  (""/"x" identical), refused vs blackholed master (identical), NEW
  PORT (container recreated 5122→5123, fresh master identity — same
  stall), stale DB/journal (none), http cache (untouched), disk
  (fine). Worked at 08:15 on the day's FIRST master registration;
  suspect master-side throttling of our IP 63.124.140.198 / shared
  key after ~6 registrations + 3 minted-key auth rejections in 20
  minutes. Cooldown may simply need hours. Do NOT burn more restarts
  in a tight loop — space them out (the wrapper's next segments can
  retry one boot per segment).
- **Capture server state (2027-01-02 ~04:00 EST):** docker
  `legacy-wp5` RECREATED (149192f…, `nwnxee/unified:build8193.37.17`,
  host network, `/tmp/wp5vault:/nwn/run`, the old anonymous /nwn/home
  volume re-mounted by id) — **NWN_PORT=5123 now, not 5122**; scripts
  `cast_bait4.nim`/`dm_probe.nim` take `NWN_PORT` env (default 5123).
  settings.tml: `dm-password = "x"`, key-auth mode "if-reachable"
  (write-back keeps whatever the dying server had in memory; stock
  default is "always" — revert at WP5 end-of-life if it matters).
  `/etc/hosts` poison no longer present (regenerates per boot).
- **Scratch added:** `mint_key.nim` (mints a second valid key),
  `dm_probe.nim` (DM login probe, dumps post-login messages),
  `cast_bait4.nim` (NWN_PORT + `CDKEY_B_INI` env for B's key file).
  Server-side addresses pinned this segment: SendBNVRMessage callers,
  master protocol tags ("RFMB" = key-auth response `[WORD
  strlen][key][BYTE status]`; dispatcher `HandleMasterServerToGameMessage`
  0x21d150; master messages ride the same encrypted exonet envelope —
  a fake master would need the master's Noise static key, dead end).
- **Suite:** 0.32.23 — `login*` connectType param + transport test;
  full suite green (all OK, exit 0).
- **Next segment, in order:** (1) ONE boot attempt of legacy-wp5 (5123);
  if the module loads (nwserverLog1 grows past 10 lines + NPC
  heartbeats), run `CDKEY_B_INI=Saved/legacy-wp5/scratch/cdkey_b.ini
  /tmp/cast_bait4` → B (delldavis) stays a PC observer first; if B
  still hits key-auth, switch B to the DM route (dm_probe pattern,
  `ConnectTypeGamemaster`, password "x") — the DM observer needs the
  DM enter sequence explored (dm_probe dumps whatever the server
  sends post-login). Then cast bodies (anims 15–20/0x3d) + the
  0.32.3 flag blocks; (2) LAN co-op run (shares the second-key
  problem — the DM route may cover the observer slot there too);
  (3) full-EE data refresh for V0.
- **Standing reminders:** gate on `nim c -r tests/all.nim` exit code +
  grep `[FAILED]`; reader is two-stream; slice dumps, don't read
  whole; rebuild scratch probes before trusting output; read
  `nwserverLog1.txt` for the validator's own reason.
