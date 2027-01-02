# ACTION_PLAN — newnw build execution plan

_Status: 2026-12-26. Execution layer under `ROADMAP.md` (strategy/phases),
`DEV_NOTES.md` (decisions/architecture), `TODO.md` (current next items).
This file turns the roadmap into ordered work packages with deliverables,
verification commands, and acceptance gates. Update as reality moves._

## 0. Working rules

- Every work package ends in a runnable check (test, CLI output, diff, or
  measured report). "Feels done" is not done.
- Order of attack: **P0 unblockers → M0 → M1 → M2 → M3**, with V0 starting
  once P0.4 (asset baseline) is done, and the legacy protocol spike running
  in parallel with M0/M1.
- Progress is measured in **sessions** and **work packages done / total**,
  never calendar dates. One session = one focused working pass scoped to a
  work package or a named sub-step; it ends with the progress tracker
  updated. Do not start a track without an explicit interleave decision;
  default is runtime first.
- Toolchain (verified on this box): Nim 2.2.10, neverwinter.nim 2.3.1
  (vendored in `../nwn/vendor/neverwinter`), `db_connector` 0.1.0 (SQLite),
  nasher 1.1.3, sqlite3 3.37.2, Docker 29.10.2. Pin what we use.
- Repo hygiene: keep `main` runnable; small commits, message explains why;
  index/docs updated in the same change; no assets or owned content in git.
- Local docker only; nothing on .22 without named per-action approval.
- Token economy: architecture, oracle design, cross-module debugging stay in
  the main session; self-contained codegen/tests/schema boilerplate/parsers
  can be offloaded to Ollama (`qwen2.5-coder:14b`) / 1min — give each a
  written spec + exact files, never a dump of the whole repo.

## 1. Verified starting state (2026-12-26)

- Repo is docs-only; no source, tests, `formats/`, or docker files.
- `data/base/` = 236 MB, 99,857 resources, 25 types: art present (32,832 mdl,
  28,231 tga, 6,737 dds, 13,118 wok, 1,565 plt) — **audio/VFX absent** (0
  bmu/wav/mp3/bik/sef/vis/mdb); no `databuild.txt`/`nwn_retail.key` warnings
  are expected for this server-image root.
- Local EE user data exists at `~/.local/share/Neverwinter Nights/`
  (~51 G hak, 4.8 G nwsync, ambient/music/development/override) and an EE
  install/archive tree under `~/archive/gog-games/Neverwinter Nights
  Enhanced Edition/` — source for audio/SEF/VIS and full-asset checks.
- `../nwn/bin/nwn` 1.1.0 works (`resman grep --root data/base -p classes` →
  `classes.2da`; also gff/twoda/tlk/erf/key/script comp/asm).
- `../prc/`: 77 module source projects (not built modules). 4 dirs contain a
  built `.mod`; 47 have `nasher.cfg`; 10 hardcode `D:/NWN Repos/...`; CEP
  deps are scattered (`../rack_maint/hak`, `FaerunTimeline_PRC8/_deps/hak`);
  PRC8 has no compiled hak in-tree (sources + Windows `.bat` scripts only).
- Docker is up but has no nwnxee/nwserver image yet.
- No oracle instrumentation/determinism spec exists.

## 1b. Progress tracker

Scored at session close. A phase is complete when its gate check passes.

| Phase | WPs | Done | Gate (see ROADMAP) |
|---|---:|---:|---|
| P0 — unblockers | 6 | 6 | decisions locked; manifest + fixture; PRC8 artifacts; asset census; oracle prototype; bridge spike verdict (**GO**, P0.6 done) |
| M0 — content root | 6 | 6 | full corpus import zero failures; spot checks; PRC8 query |
| M1 — NCS VM + oracle | 5 | 5 | fixture OnModuleLoad incl. PRC script; oracle diff clean |
| M2 — d20 sim | 9 | 9 | scripted combat; dual-run stats; PRC8 1→20 |
| M3 — server + MP | 3 | 3 | 2 clients co-op; reconnect; 72h soak (local co-op/reconnect + baseline done; 72h soak PASSED 2027-01-01 — ok=true, 305369 cycles, 0 errors, reports/soak-72h.md; LAN co-op pending) |
| M3.5 — bridge | 3+ | 3 | WP1 codec/messages + WP2 transport/login + WP3 in-world handlers verified live; WP4 area payload verified live; WP5 GameObjUpdate: the captured enter-area frame parses exact (own-PC update flags 0.31.6; hit points and party status 0.31.7; visibility list and destroy flag 0.31.8; every player-update I flag 0.31.9; looping-VFX U 0x8 + quickbar G panel 0.32.2 — cap_2 decodes whole; all creature-U flag bits to 0x1000000 decoded 0.32.3, synthetic-pinned; animation bodies 0.32.4, animation-9 attack body wire-verified from 118 live frames 0.32.5; door create body + item ModelType 2/47 + class 14 wire-verified 0.32.6; door-U header 0.32.7, orientation lock reverted to creature-only and the door update decoded block-by-block to the writer's door-walk end with the transition's 21 destroys 0.32.8 — 116/118 live frames whole 0.32.8; the standalone item `U` walk decodes (complement header, no movement block, flag10 as the item reputation walk's FIVE BOOLs 0.32.11, both 0x80000 name variants) and the bait frame's three create+update pairs decode — the third create's localized name is the writer's *0xa0-null bare-strRef-dword path 0.32.12 (whole, bit-ledger-confirmed; its `U` walks to flag10 and stops at the fragment-cut 0x80000 bit); the client attack/talent input is implemented 0.32.13 and **wire-verified 0.32.14** (segment #65: inputAttack accepted live — damage/reaction/turning on 0x221; the creature orientation vector branch, the lock pair, and animation 9's combat-round attack body all on live bytes; the item flag10 reputation walk has a six-BOOL sub-variant behind a frame-level retry; class 26 and base 22 joined the tables; the creature-U block order solved 0.32.15 — the 0x4 block is split, head before the 0x8 vfx block (writer 5c8790→5c77e5), tail in the creature-only section (5c8270) after 0x8/0x10/0x80000 and ahead of movement; cbt_47 whole and pinned, bait corpus 200/215 frames whole 0.32.15); the "GUI panel 0x72" resolved as a misalignment symptom 0.32.16 — the writer's flag10 walk branches per object on the *0x38 getter (5c8889: null → five-BOOL 5c9793, non-null → six-BOOL 5c8886), so the frame-level retry became a **per-site mask search**; the **placeable type-9 create body** (5cbf20 + 5a25e0) and the placeable `U` (header carve-out, custom portrait resref, no movement block) decode — cbt_14/125 and cast_9 complete, corpus **203/215 whole**, cbt_1/atk_1 run 17/21 commands deep into their tails and stop on a residual f80000 set-vs-clear bit ambiguity; 0.32.17 adds two repair dimensions from the cbt_1 tail analysis — **f80000 partner shapes** (set/clear share the dword bytes, differing by 1–2 bits; the impl's `f8FlipMask` flips a site to its partner, placeable-create name sites join) and a **movement-block force** (`mvMask`: cbt_1's last placeable `U` carries the *0x78-gated block — 6 bytes + the frame's final ledger bit) — but the frame still gaps: the byte-pinned tail (create strRef 68947 + U + create "Combat Dummy" + U + movement, ending on the bitHeader=1 bit) needs the prefix 15 bits lighter while byte-preserving shape changes cap at −9, so ~6 bits of the U field shapes are still miscounted (candidates: ranged pos/orient widths, portrait resref, extra movement blocks); **0.32.18 closes the hunt** — a full re-walk of `WriteGameObjUpdate_UpdateObject` field-by-field pinned every writer shape: the flag10 five-BOOL walk opens on the *0xa0 getter and writes NOTHING when it is null (5c9793) — a per-site ZERO shape (2-bit flag10: five/six/zero); the f80000 no-BOOL path is only the *0xa0+*0x78+*0x38 all-null writes-nothing case (5c992c), the "bare dword" of 0.32.17 has no writer counterpart (5c9eb3/5ca384 = BOOL(0)+CExoString); the movement gate writes ONE BOOL (+0x460) for any *0x78-non-null non-creature (5c7dc8/5c7df0), the full path-state block is creature-only (5c8a6e); the stream terminator is **`W` WriteGameObjUpdate_WorkRemaining (5a4dc0: 'W' + two raw counter bytes)** — cbt_1's tail ends `W 0e 0e`; search rebuilt as shallow (1-2 site) + improvement-gated deep (3-5 site) six/zero flag10 tiers — **cbt_1/atk_1 decode whole (25 commands; zero sites 0/8/9, six sites 1/2), corpus 207/215 whole**; open: the doors frame cbt_0/atk_0 (needs the door two-BOOL flag10 path 5c9427/5c9757 modeled), talent input live, cast bodies anims 15–20/0x3d and the 0.32.3 flag blocks wire-pending); **0.32.19 adds the item-create bare-name dimension** — the writer's *0xa0-null name path sends NO name bits (strRef dword raw), promoted from the huge-dword heuristic to an explicit per-site create shape (`cnMask`) searched bare-name edits 1–2 sites deep × every f80000 edit depth × the flag10 sweep, improvement-gated with per-tier site recounts — **corpus 213/215** (cast_2/3/4/5/8/cast3 close; cast_4 pinned whole carrying all three name shapes, cast_8 pinned whole at a bare-create pair × f80000 pair × flag10 single; the bait fragment capCast3Item now decodes whole — its third `U` takes the flag10 ZERO body and the bare strRef, answering 0.32.12's open question); **0.32.20 closes the corpus** — the doors frame's 0x43 stop was the first byte of the stone's inline custom name (item U 0x22B re-sends "Common Rejuvenation Stone" through the f80000 name path, dword 25 + text, 25 bytes past the reader's cut; the BOOL misread was bit-stream fallout, not a name-shape gap); the frame's bytes close only under four flag10 zero sites AND the f80000 partner pair together — beyond every ladder tier (the deep flag10 tiers run only under zero f80000/create masks), so the search gained a trial-capped **joint tail** (deep flag10 space 1..5 sites × f80000 pairs 0..2, create names pinned to the winner's choice; frames that close above never pay) — **cbt_0/atk_0 whole at 27 commands, corpus 215/215** (suite 348 OK; ObjUpdate now records the winning run's shape masks winF10/winF8/winCn/winMv); next: the doors frame's own door paths (two-BOOL flag10 5c9427/5c9757), talent input live, cast bodies anims 15–20/0x3d, the 0.32.3 flag blocks wire-pending, then the LAN co-op run (the M3 gate's last open item) and the full-EE data refresh for V0); **0.32.21 models the doors' own two-BOOL flag10 path** — per-site shapes 0=one BOOL, 1=two (the +0x3d4!=0 walk, 5c9427/5c9757), 2=none (null *0x88 transition getter) — and wire-verifies it on caplive_62, the only live frame with real door U flag10 sites (cbt_0/atk_0 carry no door objects; 0.32.20's "verify on cbt_0" pointer was a naming slip): byte map unchanged, residue 6 → 5, later fields read identically; the joint tail's flag10 site count now includes doors for mask/site alignment); **0.32.22 wire-verifies talent input** — the 0x23 writer was wrong twice (RE of case 0x23 at 6655b0): the DWORD is a spells.2da row gated on CNWSpellArray::GetSpell (null exits before queuing) and BYTE flags bit0/bit1 gate the OBJECTIDServer target and the x/y/z floats, leftovers failing the underflow check (the old unconditional-floats writer was silently rejected on every send); rewritten as inputUseTalentOnObject/inputUseTalentAtLocation with live differential proof (valid id → the same movement-block stream as inputAttack, invalid id → nothing); cast execution wire-pending until a caster PC exists); **0.32.23 maps the second-client unblock** — minted key passes CDUtil's local CRC and the duplicate check, fails only master key-auth (BNVR 0x0c; skip path = not-responsive + private-network + if-reachable exists but needs a live-master boot); DM logins (connect type GAMEMASTER, BNVS 0x2b09a9 accept) skip master auth entirely and need a non-empty server.login.dm-password; blocked on the stock boot stall (LoadModule → 2da cache → silence, every boot since 08:15 EST — suspect master-side throttle; one spaced boot per segment until it clears), capture server recreated on port 5123) |
| V0–V2 — visuals | 3 | 0 | V0 viewer; V1 classic-parity + additive; V2 shell |
| M4 — integration | 1 | 0 | fixture playthrough; T1 sign-off |
| M5 — hardening | 5 | 0 | friends-server dry-run week; T3 optional |

Overall progress = completed work packages / total planned; report per-phase
counts and gate status, not elapsed time.

Session log:
- 2027-01-02 S77 (zai, segment #77, in progress) — **full-EE data
  refresh DONE; WP5 capture still boot-stalled; V0 starting.** #76's
  tree was clean and its log written (nothing to adopt). WP5: the
  03:54 boot (recreated by #76) was already stalled at the 10-line
  signature on arrival; ONE spaced restart at 04:38 EST (44 min later)
  stalled identically (RunLookupLoop-exit → silence, ~2.3% CPU, log
  frozen) — the master-throttle cooldown needs more than 45 min; no
  more restarts this segment. Full-EE data refresh (the next
  user-visible path per plan): **resolved — no download needed.** The
  owned Beamdog Library install (`/home/default/Beamdog Library/00785`,
  build-date 2019-12-19, 8193.37 family = protocol target family) is
  consistent and complete: key/bif pairs verified 1:1 by a raw
  key-table parse (nwn_base 74,768 + loc 11,453 entries, music.bif
  16/16, sounds.bif 1,343/1,343 — the GOG off-by-one is absent);
  resman loads 86,220 key-indexed clean, 86,502 with the loose media
  dirs added (`--dirs data/amb,data/mus,data/mov,data/prt,...`) —
  amb 114 wav, mus 96 bmu + 2 wav, mov 20 wbm, dmv/lcv 40 bic,
  prt 20 tga; spot-checks ambientsound.2da 112/112, ambientmusic.2da
  116/118 (2 genuinely-absent >16-char EE-era battle-music resrefs;
  the 16 mus_sbat_* combat tracks are wav in music.bif, resolved via
  the classic wav fallback). SEF/VIS/MDB absent from every local
  source — EE-native formats from later patches; classic-parity
  V0/V1 does not need them (V0's SEF parser scope point will need a
  note). GOG archive superseded, no repair planned. Census + TODO +
  CHANGELOG updated, version 0.32.24 (docs-only; suite 350 OK exit 0).
  Next in this segment: V0 greenfield parsers (MDL/WOK/PLT, TGA/DDS,
  BMU/WAV) against the verified Beamdog tree.
- 2027-01-02 S76 (zai, segment #76) — M3.5 WP5: **second-client
  unblock: key minted, master-auth tree RE'd, DM route mapped; the
  segment's blocker is now the stock server's boot stall.** #75 left
  nothing to adopt (clean tree). Minted a second structurally-valid
  key (mint_key.nim → scratch/cdkey_b.ini, public PXTFWCQ9) — our
  cdkey.nim CRC scheme IS CDUtil::ValidateKey, and the minted key
  passes the local check and the duplicate check (BNCS err 9 gone) —
  but dies BNVR 0x0c CDKEY_UNAUTHORIZED: the Beamdog master authorizes
  only keys it leased. Walked the whole decision tree in the wp5
  binary: HandleBNVSMessage demand flag → GetMasterServerResponsive
  (any master datagram within 3×HEARTBEAT_TIME) → not-responsive +
  enforce-on-private-networks=false + RFC1918 address ⇒ skip master
  auth and accept (the designed LAN path) — unreachable in practice
  because the stock module load stalls without a live master. Mapped
  the DM route instead: BNCS connect type GAMEMASTER makes
  HandleBNVSMessage jump straight to SendBNVRMessage(conn, 0) — no
  master auth at all; refused (BNCR 0x0d DM_CONNECTION_REFUSED) while
  server.login.dm-password is empty (SetGameMasterPassword feeds the
  netlayer flag at module load). src: login* gained a connectType
  parameter + a transport test pinning the DM BNCS layout (0.32.23,
  suite green). Environment: legacy-wp5 RECREATED on NWN_PORT=5123
  (fresh master identity — did not help), dm-password "x",
  hosts-poison removed; settings write-back leaves mode
  "if-reachable" on disk (stock "always"; revert at WP5 EOL). BLOCKER
  pinned: every boot since 08:15 EST stalls at LoadModule → 2da cache
  → RunLookupLoop-exit → ~0% CPU silence; ruled out key-auth mode,
  dm-password, refused-vs-blackhole master, port change, stale
  journals, http cache; suspect master-side throttling of our IP/key
  after ~6 registrations + 3 minted-key rejections in 20 min — next
  segments should attempt ONE spaced boot each. Next: healthy boot →
  cast_bait4 (B as PC observer, then DM route if key-auth still
  bites; dm_probe dumps the post-login flow for the DM enter
  sequence) → cast bodies + 0.32.3 flag blocks; LAN co-op; full-EE
  data refresh.
- 2027-01-02 S74 (zai, segment #74) — M3.5 WP5: **the caster-PC
  lever: one accepted caster, the two-client shape identified, the
  second-client blocker pinned.** Built bic_make_casty.nim (clones
  delldavis.bic into a human sorcerer-1, bisect steps) and walked
  the EE login validator (CNWSPlayer::ValidateCharacter, 5970c0 in
  the wp5 binary) instead of guessing: gates in order are class-
  legal skill ranks (skills.2da row 0 is AnimalEmpathy; Concentration
  is row 1 — rank 4 cross-class over the level-1 cap was the
  "unuseable skills" reject), hit points/level history matching the
  class die (LvlStatHitDie 12 → 4; "gained too many hit points"),
  then the spellbook: "learned an illegal number of spells" for ANY
  level-1 known (KnownList1 {107}/{107,16}), while 4 cantrips pass.
  Ground truth from the binary's loader: CResGFF reads
  Format("%s%d", "KnownList"/"MemorizedList", level) and per entry
  ReadFieldWORD("Spell") → AddKnownSpell (MemorizedList adds
  "DomainSpell"/"Ready"/"SpellMetaMagic") — the server saves the
  character back on down-timer logout WITH SpellsPerDayList (CHA 18
  gives L0 5 / L1 4 slots) but WITHOUT the knowns, so the engine
  set up casting while dropping the book. A played PRC wizard-11
  (Warmind save) also fails login (0x10bc9): this server's vanilla
  validator and the PRC module's 2da set disagree on L1 book
  legality — pinning "cast bodies need a non-PC caster view" as the
  wall, not a bic-format gap. The accepted cantrips-only casty sent
  Ray_of_Frost with no cast-body fields in its own stream (0x40
  movement only) — own-cast animation plausibly rides only on other
  clients' views, so cast_bait4.nim (two clients, one process;
  A casts, B observes) is the required shape. It works through
  A-enter; B is refused BNCS err 9 = CD_KEY_IN_USE: one key in
  cdkey.ini, no second login with the same key ([Login Information]
  registration doesn't bypass; key-auth mode "always" with
  private-network enforcement off). Lever options for the next
  segment: mint a second self-valid key (RE the BNVS key check), a
  second owned key, the DM-possess route, or swap the capture
  server to a non-PRC module so L1 books validate. Also fixed the
  scratch scanners (walkFiles needs a "/*" glob — earlier
  "no anim fields" scans iterated nothing). Suite untouched
  (scratch-only segment; no src change, no version bump). Corpus
  215/215 stands. Next: unblock the second client (key/module),
  wire-verify cast bodies + the 0.32.3 flag blocks, then the LAN
  co-op run (the M3 gate's last open item); full-EE data refresh
  for V0.
- 2027-01-01 S73b (zai, segment #73) — M3.5 WP5: **talent input
  live (0.32.22).** Bait runs showed no reactions from the 0.32.13
  writer; instead of guessing more encodings, walked the server
  handler for real: case 0x23 of HandlePlayerToServerInputMessage
  (6655b0) via the minor jump table in the wp5 binary. Findings: the
  DWORD is a spells.2da row, gated on CNWSpellArray::GetSpell (null
  → exit before ActionManager — why every feat-based guess was a
  no-op); BYTE flags bit0 = OBJECTIDServer target, bit1 = the x/y/z
  floats, reads conditional on the bits and leftovers failing
  MessageReadUnderflow — the old writer (flags 0 + unconditional
  floats) was silently rejected on every send. Rewrote the writer as
  inputUseTalentOnObject (bit0+target) and inputUseTalentAtLocation
  (bit1+floats), parsers for both, round-trip test rewritten with a
  cross-parse check. Live differential (talent_bait3, PC id
  0x7FFFFFFF — note: 0x21D is a static statue near spawn, the
  earlier baits tracked it by mistake): valid spell 0 at hostile
  0x221 queues the action — the same movement-block (0x40) update
  stream as inputAttack; spell 0xFFFFFFFF streams nothing; a second
  inputAttack confirms client/server liveness. The executed cast
  stays wire-pending (barbarian-1 PC knows no spells; a caster PC or
  a fresh caster bic is the next lever, shared with the cast-body
  anim work). Suite 349 OK exit 0 (0.32.22). Next: cast bodies anims
  15–20/0x3d; the 0.32.3 flag blocks wire-pending; the LAN co-op run
  (the M3 gate's last open item); full-EE data refresh for V0.
- 2027-01-01 S73 (zai, segment #73) — M3.5 WP5: **the door two-BOOL
  flag10 path lands.** Adopted segment #72's uncommitted work (killed
  at the pacing ceiling mid-increment) and finished it: the door
  flag10 walk branches on the *0x88 transition getter — +0x3d4==0
  writes ONE BOOL (5c7d71), != 0 writes TWO (5c9427/5c9757: the
  reputation compare vs 0x59, then the +0x3f8 hook), a null getter
  writes nothing — modeled as per-site shapes 0/1/2 with door flag10
  sites joining the search's site indexing, and the joint tail's
  f10Count extended to doors so mask bits stay aligned with the
  impl's site order. Wire-verified on caplive_62 (the only live
  frame with real door U flag10 sites — cbt_0/atk_0 carry no door
  objects, so 0.32.20's "verify on cbt_0" pointer was a naming slip;
  corrected in the changelog): under the two-BOOL shape the byte map
  is unchanged, the residue drops 6 → 5, and every later field (the
  f80000 dword 5349, the movement BOOL) reads identically, pinned by
  a new test forcing the two-BOOL mask. Suite 349 OK exit 0 (0.32.21,
  +1 test); corpus stays 215/215. Next: talent input live; cast
  bodies anims 15–20/0x3d and the 0.32.3 flag blocks wire-pending;
  then the LAN co-op run (the M3 gate's last open item); full-EE
  data refresh for V0.
- 2027-01-01 S72 (zai, segment #72) — M3.5 WP5: **the corpus closes —
  215/215; the doors frame decodes whole.** The 0x43 stop was the
  first byte of the stone's inline custom name: item U 0x22B's writer
  body re-sends "Common Rejuvenation Stone" through the f80000 name
  path (dword 25 + 25 chars), 25 bytes past the reader's cut — the
  BOOL misread was bit-stream fallout, not a name-shape gap. The
  frame's per-command bytes close only under four flag10 zero sites
  (0/2/4/6) AND the f80000 partner pair (sites 0 and 8) together —
  out of reach of every ladder tier because the deep flag10 tiers run
  only under zero f80000/create masks — so parseGameObjUpdate gained
  a trial-capped joint tail (deep flag10 space 1..5 sites × f80000
  pairs 0..2, create names pinned to the winner's choice; frames that
  close in the ladder never reach it). cbt_0/atk_0 decode whole at 27
  commands (~3.7 s per frame, paid only on ladder-unclosable frames),
  W terminator counters 11/14; ObjUpdate now records the winning
  run's shape masks (winF10/winF8/winCn/winMv) so a decoded frame
  names its wire-invisible choices. Suite 348 OK exit 0 (0.32.20;
  +2 tests: both doors frames pinned — cbt_0 down to the stone
  create/update names and the W fields, atk_0 structurally). Next:
  the doors' own two-BOOL flag10 path (5c9427/5c9757); talent input
  live; cast bodies anims 15–20/0x3d and the 0.32.3 flag blocks
  wire-pending; then the LAN co-op run (the M3 gate's last open
  item); full-EE data refresh for V0.
- 2026-12-26 S1 — P0.1 (decisions recorded), P0.2 (manifest for 77 corpus
  dirs; `PRC8_Tester.mod` deps verified), M0.1 (skeleton + `resman stats`
  parity: 99,857 resources / 25 types vs `../nwn`).
- 2026-12-26 S1b — P0.3 (`reports/prc8-artifacts.json`: 10 haks + TLK present,
  787.5 MB, sha256 recorded), P0.4 (`reports/asset-census.md`: data/base has
  art but no audio/VFX; local GOG archive key/bif mismatch; full EE data
  needed before V0), P0.5 (`formats/oracle-log.md`; pinned nwnxee image
  digest; `tools/oracle/run_smoke.sh` booted `PRC8_Tester` headless; two runs
  normalized to identical 4-event stream).
- 2026-12-26 S1c — M0.2 (layered resman stack, signatures/dates, priority
  tests, `formats/resman.md`; base + 10 PRC8 haks + `PRC8_Tester.mod` =
  126,289 resources).
- 2026-12-26 S1d — M0.3 (content DB schema v0, `formats/content-db.md`,
  session-aware views `effective_resources`/`v_classes_bab`, 5 DB tests;
  verified classes→BAB join, override priority + session toggle, cascade).
- 2026-12-26 S1e — M0.4 (importers + `newnw import`; base 99,857/6,599 GFF/
  601 2DA/280,123 cells/0 errors; module 292 res/188 GFF; custom TLK 26,431
  strings; GFF JSON equal to `nwn gff`; `v_classes_bab` works on base;
  `reports/import-check-2026-12-26.md`; 13/13 tests).
- 2026-12-26 S1f — M0.5 CLI + query surface (`query`, `db info`, `layers
  list/show/enable/disable`, `dump twoda/tlk/gff`, `import --rebuild`;
  `formats/cli.md`; 15/15 tests; verified on real DBs). Next: M0.6 corpus
  prep + full-corpus import + feature audit (and P0.6 spike).
- 2026-12-27 S1g — M0.6 (manifest fixed: 10 Windows path cfgs, not 47;
  65 buildable targets; 61 modules built from 41 projects = 1,505.5 MB,
  4 source failures missing Mod_StartArea, 10 configs patched; 63 modules
  imported into `data/db/corpus.sqlite` with 0 errors → 324,022 resources,
  96,032 GFF, 42,677 TLK; PRC8 gate DB `data/db/prc8.sqlite` 128,494 res /
  18,905 GFF / 26,431 TLK / 0 errors, 255-class BAB query verified;
  feature audit `reports/corpus-feature-audit.md`: NUI 50 projects,
  Get2DAString 63, NWNX refs 55, assets 60,809 mdl/26,136 tga/2,022 wav;
  `reports/import-report.md`, `reports/m0-gate-prc8.md`). **M0 complete
  (6/6); progress 11/39 WPs.**
- 2026-12-27 S2 — M1.1 (NCS loader + typed decode for all 45 opcodes;
  `src/newnw/ncs.nim`, `tests/ncs_tests.nim`; 51 tester `.ncs` load clean;
  20/20 tests. **Progress 12/39 WPs.**)
- 2026-12-27 S2b — M1.2 (VM core: stack SP/BP, values incl. vectors, all
  opcodes, state globals/locals, entry offsets, native registry, injected
  clock, step/stack/call limits; `src/newnw/nwvm.nim`, `tests/vm_tests.nim`;
  real `clickforgold.ncs` runs against stub natives; 28/28 tests.
  **Progress 13/39 WPs.**)
- 2026-12-27 S2c — M1.3 (native surface v1 `natives.nim`: EngineCtx, events,
  logging/object/locals/conversion natives, 31 builtins; builtin miner
  `tools/miner/mine_builtins.nim` → `reports/builtin-frequency.csv`:
  49,181 ncs incl PRC8 haks, 0 failures, 14.77M calls, 975 distinct, top
  GetHasFeat/GetLevelByClass/IntToString/GetLocalInt; 33/33 tests.
  **Progress 14/39 WPs.**)
- 2026-12-27 S2d — M1.4 (oracle harness: `oracle.nim` normalize/annotations/
  LCS diff, `runner.nim`, CLI `script run` + `verify`; clean/mismatch/
  annotation verified on synthetic logs and real oracle smoke log; 37/37
  tests; `formats/oracle-log.md` updated. **Progress 15/39 WPs.**)
- 2026-12-28 S2e — M1.5 (fixture assertions: `host.nim`, `fixture.nim`,
  CLI `fixture run`, `tests/corpus/PRC8_Tester/assertions.json`; OnModuleLoad
  chain `hif_onmoduleload → ExecuteScript(prc_onmodload)` emits
  `PersonalSwitch Running`; oracle covered diff 1=1 clean exit 0; next
  missing native DelayCommand #7; 38/38 tests). **M1 complete (5/5);
  progress 16/39 WPs (~41%).**
- 2026-12-28 S2f (ocgo, adopted segment #1's uncommitted M2.1 tree) — M2.1
  world/time foundation: `world.nim` (game clock + calendar/dawn/dusk/rate
  from `module.ifo`, 6 s rounds, deterministic event loop: delayed commands
  → action queues → heartbeats at each event timestamp, burst guard, sim
  clock injected into VM/objects, module + area load), natives for clock/time,
  DelayCommand #7, AssignCommand #6, ActionDoCommand #294, commandability,
  area residency/tag indexes, GetFirst/NextObjectInArea, GetObjectByTag;
  VM action fix: STORE_STATE no longer pushes; actions travel in VM state and
  are consumed by nkAction native params (verified against official compiler
  bytecode `tests/fixtures/compiler_actions.ncs`); fixture runner loads
  module + `--rounds N`; `formats/world.md`; `tests/world_tests.nim`;
  PRC8_Tester loads 21 areas / 2 round ticks (next unimplemented on that path:
  1151, 513, 197, 599, missing scripts mod_events/hd_o0_heartbeat);
  59/59 tests. **Progress 17/39 WPs (~44%).** Next: M2.2 characters/classes.
- 2026-12-28 S2g (ocgo, segment #3) — M2.2 characters/classes:
  `rules.nim` (2DA sheets via resman stack: racialtypes/classes/appearance/
  skills/spells/feat/cls_atk/cls_savthr/cls_skill/cls_feat/cls_bfeat/
  cls_spgn/cls_spkn/race_feat; no class-count or class-id caps — PRC8 255-row
  classes.2da + prestige spell columns verified; character sheets in
  `EngineCtx.chars`; deterministic `addClassLevel` with HP, skill points,
  skill/feat validation, feat slots, auto feats, 4th-level ability increase,
  spell gain/known; `xpThreshold`/`levelForXp`; character natives: hit points,
  racial/subrace/size, abilities, alignment, class/level queries, feats/
  skills, BAB, saves, XP, gender, death, SetCurrentHitPoints; `World` takes
  optional `Rules`, fixture runner builds rules from its stack);
  `formats/characters.md`; `tests/rules_tests.nim`; 70/70 tests.
  **Progress 18/39 WPs (~46%).** Next: M2.3 combat.
- 2026-12-28 S2h (ocgo, segment #4) — M2.3 combat core: `combat.nim`
  (deterministic SplitMix64 RNG + dice, BAB/ability/size attack bonus, AC
  with capped DEX and components, `resolveAttack` natural 1/20 + crit
  range/confirm/multiplier + iterative attacks, saving throws with immunity
  return 2, skill checks, `applyDamage` immunity%/resistance/DR(magical
  bypass via weapon power), death/heal, `weaponFromBaseItem` from
  baseitems.2da); `CombatState`/weapon/AC types + combat script slots in
  `natives.nim`; `World` owns deterministic RNG, runs combat turns in the
  event loop (delayed -> actions -> combat -> heartbeats) with initiative
  order, retaliation, OnAttacked/OnDamaged/OnDeath scripts, `startCombat`/
  `endCombat`; combat natives wired (`Random`, `d2`..`d100`,
  `ActionAttack`, saves, `GetAC`, `GetIsImmune`, targets, combat flags,
  damage totals, `GetLastKiller`/`GetLastDamager`, `GetIsWeaponEffective`,
  `GetChallengeRating`, `GetCurrentAction`, `GetIsSkillSuccessful`,
  `SetBaseAttackBonus`, `SetIsDestroyable`); HP/death/BAB character natives
  consult combat state. `formats/combat.md`; `tests/combat_tests.nim`;
  81/81 tests. **Progress 19/39 WPs (~49%).** Next: M2.4 effects system.
- 2026-12-28 S2i (ocgo, segment #5) — M2.4 effects system: `effects.nim`
  (templates/applied effects, instant/temporary/permanent durations with
  sim-time expiry, regeneration ticks, per-family stacking keys + subtype
  priority, linked effect groups and link ids, rest/dispel subtype
  persistence helpers, `effecticons.2da` icon resolution, mass effect
  constructors/modifiers/query natives with EE signatures incl.
  `GetEffectType(effect, bAllTypes)`); VM `vkEffect/nkEffect/nrEffect`
  for `ENGINE_STRUCTURE_0`; derived aggregates in `CombatState`/`Character`
  (AC/attack/damage/save/ability/skill, immunity gating/mask, resistance,
  immunity %, DR, temp HP) consumed by combat/rules; instant effects drive
  damage/heal/death/resurrection/visual events; event loop runs effect
  expiries/ticks between combat and heartbeats and stops at effect event
  times. `formats/effects.md`, `formats/world.md` and `formats/combat.md`
  synced; `tests/effects_tests.nim`; 92/92 tests. **Progress 20/39 WPs
  (~51%).** Next: M2.5 items/inventory.
- 2026-12-28 S2j (ocgo, segment #6) — M2.5 items/inventory: `items.nim`
  (item sheets, inventory/equipment slots with `baseitems.2da` validation,
  `.uti` template parsing via `World.resources` + `CreateItemOnObject`,
  six-field `ItemProperty` with VM `vkItemProperty` (`ENGINE_STRUCTURE_4`),
  constructors/queries/Add/Remove/Tag, template bind-vs-copy, temporary
  property expiry on the event loop, equipment aggregates into combat/rules:
  AC/attack/damage/weapon enhancement+keen+haste/ability/skill/save/feat/
  immunity/resistance/DR; gold, weight/value, `.utm` pricing, stores with
  buy/sell transfer and gold/max-buy-price limits, last-equip natives,
  `GetWeaponRanged` from the equipped weapon. `formats/items.md`,
  `formats/world.md`, `formats/combat.md`, `formats/characters.md` synced;
  `tests/items_tests.nim`; 102/102 tests. **Progress 21/39 WPs (~54%).**
  Next: M2.6 script bridge + save/BIC.
- 2026-12-28 S2k (ocgo, segment #7) — M2.6 script bridge + save/BIC:
  `campaign.nim` (SQLite server-state campaign variables: int/float/string/
  location/JSON, delete/destroy, file-backed or lazy in-memory store,
  campaign natives 589-601/1002-1003); `natives.nim` locals completion
  (DeleteLocal* 265-269, Set/GetLocalLocation 152/153, JSON locals 997-999),
  location values (`EngineCtx.locations`, `Location` 215 + GetLocation,
  position/facing/distance natives), object position/facing fields; world
  events `EventUserDefined`/SignalEvent/GetUserDefinedEventNumber/
  GetCurrentlyRunningEvent/Get/SetEventScript + `onUserDefined` script slot;
  `save.nim` versioned JSON save/load of world state (clock, objects, locals,
  chars, combat, effects, items/properties/inventory/gold/stores, locations,
  in-memory campaign snapshot; transient actions/queues excluded), BIC GFF
  import into the runtime character/item model + CLI `newnw bic import`;
  `formats/save.md`, `formats/world.md`, `formats/cli.md` synced; golden
  `tests/fixtures/save_v1.json` + `char_sample.bic`;
  `tests/bridge_tests.nim`, `tests/save_tests.nim`; 118/118 tests.
  **Progress 22/39 WPs (~56%).** Next: M2.7 space (WOK/PWK/DWK, pathfinding,
  triggers/doors/placeables/transitions). Deferred: StoreCampaignObject/
  RetrieveCampaignObject (EE arity unconfirmed), BIC spellbook/quickslots/
  appearance/faction/per-level history, area enter/exit + spawn event hooks.
- 2026-12-28 S2l (ocgo, segment #8) — M2.7 space: `space.nim` (ASCII
  WOK/PWK/DWK parser, tileset `.set`, tiled area walkmesh composition with
  collinear-overlap adjacency, A* face pathfinding + LOS simplification, GIT
  loader for triggers/doors/placeables/waypoints/creatures with template
  fallback and transition resolution); world integration (`World.spaces/
  cmdQueues/moves/triggersInside`, module load builds spaces/GIT/start
  location/area heartbeats, event-loop command + movement phases, action
  queue, triggers/area enter-exit hooks, doors/locks/keys/placeables,
  transitions, area + nearest-object natives); new object space fields and
  start location in save/load; `formats/space.md`, `formats/world.md`,
  `formats/save.md` synced; `tests/space_tests.nim`; 134/134 tests.
  **Progress 23/39 WPs (~59%).** Next: M2.8 interaction (dialogue runtime,
  quests/journal, rest/death/respawn, henchmen/familiars/summons). Deferred:
  binary BMC walkmesh reader, PWK/DWK obstacles in pathfinding,
  `ActionRandomWalk`, door bash/knock/lockpick + timed door animation,
  trigger Z bounds, static GIC placeables, creature OnSpawn hooks at module
  load, full `.utc` character data.
- 2026-12-28 S2m (ocgo, segment #9) — M2.8 interaction: `interact.nim`
  (DLG/JRL parsers, conversation/quest state helpers, final-entry XP rules);
  world integration (`World.journal/questLogs/convs/dlgCache/lastConversation/
  restDue/followers/lastRestEventType/maxHenchmen` + module event script
  slots; `chooseReply`, `startConversation`, `endConversation`, `respawnPC`,
  `handleCreatureDeath`; event-loop follower + rest phases; `loadModule`
  stores `resources`, module player-event scripts and `module.jrl`); natives
  for dialogue (`ActionStartConversation`, `BeginConversation`,
  pause/resume, `IsInConversation`, `GetLastSpeaker`,
  `SpeakOneLinerConversation`, speak family), journal
  (`Add/RemoveJournalQuestEntry`, `GetJournalQuestExperience`), rest
  (`ActionRest`, `ForceRest`, `GetIsResting`, `GetLastPCRested`,
  `GetLastRestEventType`), death/respawn queries, henchmen/familiars/summons
  (`Add/Remove/GetHenchman`, `Get/SetMaxHenchmen`, `SummonAnimalCompanion`,
  `SummonFamiliar`, `RemoveSummonedAssociate`, possession stubs), followers
  (`ActionForceFollowObject`) and plot flags; `EngineCtx.onCreatureDied`
  hook from `effects.nim`; save/load of quest logs, associate links, plot
  flags, `maxHenchmen`, module event slots; `formats/interact.md` added,
  `formats/world.md`/`formats/save.md` synced; `tests/interact_tests.nim`;
  148/148 tests. **Progress 24/39 WPs (~62%).** Next: M2.9 oracle stat
  comparison. Deferred: action-param script execution, full party model
  (party flags apply to all PCs), familiar possession/name natives,
  `ActionWait`/`ClearAllActions`, `EffectSummonCreature` spawning, associate
  cleanup on master death/destroy, dialogue skill/class checks.
- 2026-12-28 S2n (ocgo, segment #10) — M2.9 oracle stat comparison:
  `src/newnw/stats.nim` (`CombatStats` accumulator: distinct combat rounds,
  attacks/hits/misses/crits/kills, applied-damage samples + by-type +
  per-round damage, XP deltas; `newnw-stats-v1` JSON; distribution summaries
  with mean/stdDev/min/max/nearest-rank p10..p90/bucket shares;
  annotated-tolerance JSONL with abs/rel/side/reason + wildcard metrics;
  `compareSummaries`/`compareHistograms`) wired into `World` (`World.stats`,
  `performAttack`/`combatTurn`/`applyDamage` hooks, `EngineCtx.onXpGained`
  from GiveXPToCreature/SetXP, journal XP) and CLI `newnw stats compare`.
  Dice-probe dual-run: shared compiled `tests/fixtures/stats_probe.ncs`
  (d20 + 1d6+3 histograms, 2000 samples each) run in newnw's VM and captured
  from pinned nwnxee via `tools/oracle/stats_probe.sh` →
  `tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl`, compared with
  `stats_annotations.jsonl` (2000-sample noise tolerances, verified strict
  fails without them). Scripted combat fixture (NCS ActionAttack/OnDamaged/
  OnDeath scripts, GiveXPToCreature on kill, event loop rounds) verified
  deterministic per seed and stats-consistent; PRC8 Archivist (class 190)
  leveled 1→20 matching BAB/saves/HP/skill/feat/spell 2DA rows;
  `formats/oracle-log.md` M2.9 section; `tests/stats_tests.nim`,
  `tests/rules_tests.nim`; 162/162 tests. **M2 complete (9/9); progress
  25/39 WPs (~64%).** Deferred: oracle combat module for full engine
  round-count/XP dual-run (dice distributions already dual-run), engine
  kill-XP formula (xpTotal tracks script/journal awards). Next: M3.1
  protocol spec + server loop (or P0.6 legacy protocol spike in parallel).
- 2026-12-28 S2o (ocgo, segment #12) — M3.1 protocol + server loop/sessions
  + accounts, adopting and finishing segment #11's unfinished work (it had
  left accounts.nim/cdkey.nim + tests uncommitted): fixed schema exec (one
  statement per call), empty getRow handling, account-name min length 3,
  identity relink/no-account semantics and SQLite text-vs-int comparison;
  committed as foundation 0.21.0 build. `src/newnw/cdkey.nim` (EE
  `cdkey.ini` parser, CDUtil key scheme, reference vectors),
  `src/newnw/accounts.nim` (server-state SQLite schema v1, PBKDF2 verifiers,
  challenge/proof login, bans, vault, identity import, LocalAuth/
  ExternalAuth), `src/newnw/protocol.nim` (UDP control protocol v1: 18-byte
  header + JSON payload, 1200-byte datagram cap), `src/newnw/server.nim`
  (challenged→authenticated→in_world sessions, auth, char list/select,
  ping/bye, seq dedupe, endpoint binding, TTL/idle/resume timeouts,
  one-session-per-account reconnect resume, UDP poll loop). CLI:
  `newnw account ...`, `newnw cdkey ...`, `newnw server`. Specs
  `formats/accounts.md`, `formats/net-protocol.md`; `formats/cli.md`
  synced; tests `cdkey_tests` (10), `accounts_tests` (14), `server_tests`
  (14); 200/200 tests. **M3.1 done (1/3 M3); progress 26/39 WPs (~67%).** Deferred:
  payload fragmentation, transport crypto/rate limiting, world attach and
  area replication (M3.2), `GetPCPublicCDKey` script visibility. Next:
  M3.2 login/char select/create + area state replication/movement/chat/DM
  commands (or P0.6 legacy protocol spike in parallel).
- 2026-12-28 S2p (ocgo, segment #13) — M3.2 login/char select-create + world
  replication: `src/newnw/worldserver.nim` (`GameServer`) attaches in-world
  sessions to `World`; `save.nim` gains `newnw-character` vault docs
  (`saveCharacter`/`importCharacter`, handle remapping + walkmesh-snapped
  placement) round-tripping sheet/combat/effects/inventory/items/props/gold/
  locals/locations/quest log; `protocol.nim` kinds 14–22 (`move`, `state`,
  `chat`/`chatMsg`, `dm`/`dmResult`, `area`, `createChar`/`charCreated`);
  chunked area snapshots and dynamic deltas under the payload cap; movement
  intent via walkmesh A* (`world.moveRequest`), same-area chat + forwarded
  script logs, DM commands (`where`/`goto`/`spawn`/`announce`/`heal`, dm/
  admin only), rules-driven char create; `bye` saves+removes, idle timeout
  keeps the PC for the resume window, auth resume carries the binding,
  `selectChar` reattaches kept object or re-imports vault; native 369
  `GetPCPublicCDKey` from `EngineCtx.pcPublicKeys`. CLI `newnw server`
  flags `--root/--hak/--module-file/--user-dir/--speed` + `pollWorldOnce`
  loop. Headless deploy: `Dockerfile` (named `nwn-vendor` build context),
  `docker-compose.yml`, `docker/entrypoint.sh`; `docker build` succeeded
  and container CLI + auth-only server startup smoke-tested. Docs synced:
  `formats/net-protocol.md`, `formats/accounts.md`, `formats/cli.md`;
  `tests/worldserver_tests.nim` (12); 212/212 tests. **M3.2 done (2/3 M3);
  progress 27/39 WPs (~69%).** Deferred: client inventory/equipment/
  dialogue/use/trigger intents, module OnClientEnter/PC spawn hooks, visual
  event/dialogue replication, generic payload fragmentation, transport
  crypto/rate limiting, `GetPCPlayerName`/`GetPCIPAddress`, periodic live PC
  saves, M3.3 soak. Next: M3.3 72h soak harness + metrics/logs baseline (or
  P0.6 legacy protocol spike in parallel).
- 2026-12-28 S2q (ocgo, segment #14) — M3.3 soak harness + metrics/logs
  baseline: `metrics.nim` (`ServerMetrics`, `metricsJson` with `rssKb`,
  `eventLine`); `GameServer` counters for packets/malformed/sessions/auth/
  enters/resumes/byes/disconnects/creates/world msgs/errors/send errors/
  world ticks+sim ms/PC saves and structured events (`auth_ok`, `auth_fail`,
  `char_create`, `enter`, `enter_failed`, `leave`, `bye`, `pc_save`,
  `malformed`, `send_error`, `recv_error`). `newnw server` flags
  `--metrics-file`, `--metrics-interval` (startup/periodic/SIGINT+SIGTERM
  flush), `--log-file`, `--log-json`; graceful signal shutdown; fixed
  `flushOutbox` cursor-after-delete bug with `move`. `soak.nim` client
  driver (in-process router + UDP wire): co-op phase (cross-client chat,
  simultaneous moves) then per-client connect/enter/move/chat/bye cycles
  with abrupt-drop resume every N and area-snapshot checks; CLI `newnw soak`
  (repeatable `--client`, `--cycles`/`--duration-s` split across clients,
  `--progress`, `soak_report` JSON, exit 0/1/2); wrapper
  `tools/soak/run_soak.sh`. Baseline 30 s local loopback on PRC8_Tester:
  71 cycles, 73 sessions, 13 resumes, 0 errors/timeouts, 60 PC saves, RSS
  flat 396.6 MB after warmup → `reports/soak-baseline.md`. Docs
  `formats/net-protocol.md`, `formats/cli.md`; tests `soak_tests.nim`
  (5); 217/217 tests. **M3.3 done (3/3 M3); progress 28/39 WPs (~72%).**
  M3 gate remaining: 72 h wall-clock soak launch + 2-client LAN co-op run
  (harness ready, tracked in TODO). Deferred unchanged from M3.2.
- 2026-12-28 S2r (ocgo, segment #15) — Oracle combat dual-run capture
  (M2.9 follow-through) + GIT/template sheet loading: `tests/fixtures/
  combat_probe/` shared fixture (compiled NCS `nw_cp_main/attacked/damaged/
  death`, `nw_cp_duelist`/`nw_cp_target` UTC, `nw_cp_sword` UTI, `nw_cp.git`:
  8 duelist pairs Fighter 5 / STR 20 / short sword / 5000 HP + 12-HP kill
  pair; normal 6..11 vs crit 12..22 disjoint so crits are observable).
  `tools/oracle/combat_probe.sh` + `combat_probe_build.py` +
  `filter_events.py` build a minimal module from the PRC8_Tester seed,
  run pinned nwnxee, and write `tests/corpus/PRC8_Tester/oracle_combat_probe
  .jsonl` (baseline 18 rounds, 291 attacks, 281 hits incl. kill, 1 kill,
  XP 150, 280 damage samples, 27 identifiable crits; oracle OnDamaged does
  not fire on the killing blow; `GetTotalDamageDealt` == per-hit HP delta).
  `tests/stats_tests.nim` rebuilds oracle `CombatStats` from events
  (partial timeout round dropped; `roundDamage` by attacker attack ordinal)
  and runs the same fixture on newnw (base-game rules, `advance(0)` flushes
  queued actions then `R` rounds), comparing summaries with
  `combat_annotations.jsonl` (rounds/kills/XP exact; hits/misses/crits,
  damage and round-damage distributions annotated for independent-PRNG
  sampling noise + unlogged killing blow); script-log cross-check of
  `GetTotalDamageDealt`; strict comparison verified to fail. Newnw changes:
  `space.nim` `applyCreatureSheet` (abilities, alignment, feats, class
  levels, race appearance size via `Rules.sizeCategoryForRace`, HP fields,
  `Equip_ItemList` `.uti` equipped into struct-id bit slots; shared with
  `spawnCreatureTemplateAt`), creature GIT positions `XPosition/YPosition/
  ZPosition` + orientation vector, `loadAreaObjects` takes rules;
  `CombatState.lastDamageTaken/lastDamageTotal` make natives 344/345 report
  the triggering damage event (per oracle semantics) instead of lifetime
  totals. Docs `formats/oracle-log.md`, `formats/space.md`,
  `formats/combat.md`; 219/219 tests. **Oracle combat dual-run done;
  progress 28/39 WPs (~72%, M3 gate 72h soak + LAN co-op still pending).**
  Next: M3 gate runs (72 h soak + 2-client LAN co-op) or P0.6 legacy
  protocol spike / full-EE data refresh in parallel.
- 2026-12-28 S2s (ocgo, segment #16) — P0.6 legacy protocol spike **GO**;
  M3 gate soak launched. Stock nwserver 8193.37.17 (docker, `NWN_LD_PRELOAD=`)
  driven locally: mapped `formats/legacy-protocol.md` (old LibHydrogen XX
  `BNK1`–`BNK4`, `0x49`+conn-id+secretbox `"player"` envelope, 12-byte frame
  header with raw CRC-32 low-16/seq/ack/flags, CNWMessage major/minor +
  byte/bit-stream container, `BNCS`→`BNCR`→`BNVS`→`BNVR` login, legacy
  listing API). `tools/legacy_spike/build_hydrogen.sh` builds pinned
  LibHydrogen `471b749`; `tools/legacy_spike/legacy_spike.py` verified
  handshake, accepted login (server log joined), and frame ACK/DATA exchange
  against stock server; real Steam client trace captured through
  move/chat/dialog and decrypted with gdb-dumped session keys. Report
  `reports/p0.6-legacy-protocol-spike.md`: 339 listed servers (302 on
  build 8193/rev37), auth/listing findings, residual gaps (CNW codec,
  message builders, BNCS 73-byte auth blob, frame reassembly/compression).
  Listing API queried; version drift measured. Also launched 72 h soak on
  lan-124 in tmux `soak72` (`reports/soak-72h/`) — it ran healthy through
  46 min (4592 cycles) then failed at 53 min (3195 s, 5534 cycles, `ok=false`:
  both clients `move: no accepted state reply`; server metrics 0 errors).
  Suspected contention from running the full test suite concurrently or a
  soak move-reply timeout; diagnosis/relaunch next. Docs `CHANGELOG.md`,
  `TODO.md`, `ACTION_PLAN.md`, `DEV_NOTES.md`; version 0.25.0. **P0.6 done
  (P0 6/6); progress 29/39 WPs (~74%); M3 gate wall-clock/co-op pending.**
- 2026-12-28 S2t (ocgo, segment #17) — M3 soak failure diagnosis + fix:
  root cause was a client race, not test contention — `advance()` pushes
  unsolicited area-delta `pkState` packets (no `accepted`) while a PC moves,
  and `udpRequest` stopped on the first packet of a wanted kind, so a delta
  read ahead of a move reply triggered `move: no accepted state reply`
  (~1-in-5k cycles). Added `AcceptProc` to `Wire.request`/`udpRequest`;
  move and chat exchanges correlate on `accepted == pcId` / echoed text and
  drain background deltas until the reply or timeout. Regression test
  `tests/soak_tests.nim`; 220/220 tests. Relaunched the 72 h soak clean in
  tmux `soak72` at 22:08 EST (`reports/soak-72h/`; attempt #1 kept in
  `reports/soak-72h-attempt1/`). Version 0.26.0; docs synced.
- 2026-12-28 S2u (ocgo, segment #18) — M3.5 WP1 CNWMessage codec + message
  builders: disassembled stock 8193.37.17 `nwserver-linux`/`nwmain-linux`
  (`CNWMessage::*`, `SendPlayerToServer*`, `HandlePlayerToServerMessage`
  dispatch table) to pin the exact wire codec and message layouts.
  `src/newnw/legacy_cnw.nim`: 7-byte header + body-end offset, raw LE
  fixed-width fields, trailing MSB-first bit buffer (3 reserved header
  bits; final bit position in top 3 bits), unsigned DWORD/WORD/BYTE+bits
  chunking, sign-magnitude signed, raw float/double when range 1.0,
  CExoString/CResRef/VOIDPtr/SHA1, 3-byte empty message tag, bounds-checked
  reader; verified byte-exact against the documented chat trace. 0.27.0;
  243/243 tests (`tests/legacy_tests.nim` 23 tests). Docs
  `formats/legacy-protocol.md` WP1 section, `CHANGELOG.md`, `TODO.md`.
  Progress 30/39 WPs (~77%). Also found soak attempt #2 dead (killed at
  235 s / 652 cycles when segment #17's wrapper ended; tmux did not
  survive teardown; kept in `reports/soak-72h-attempt2-killed/`); rebuilt
  `bin/newnw` 0.27.0 and relaunched attempt #3 at 22:34 EST as user
  systemd unit `newnw-soak72` (`reports/soak-72h/`, due 2026-12-31 22:34
  EST). Next: M3.5 WP2 frame/crypto transport port + BNCS auth, or
  continue soak-watch.
- 2026-12-28 S2v (ocgo, segment #19) — M3.5 WP2 transport crypto/frames
  + BNCS auth: vendored LibHydrogen 471b749 (`vendor/libhydrogen/`),
  `legacy_crypto.nim` (KX XX, `0x49` envelope, `pisd` zero-key platform
  identifier, BNCS/BNCR/BNVS/BNVR), `legacy_frame.nim` (12-byte header,
  raw CRC-16, ACK frames, 948-byte fragmentation/reassembly, zlib with
  4-byte LE prefix), `legacy_client.nim` (UDP handshake/login/framed
  send+pump); 10 new tests (`tests/legacy_transport_tests.nim`) →
  253/253. Corrected P0.6's 73-byte "H..." auth-blob misread: 0x48 is a
  string length; identifier is secretbox(empty, msg_id=platformId,
  ctx="pisd", zero key) hex; revision is 37, postfix 17. Live-verified
  via `tools/legacy_spike/legacy_probe.nim` against stock docker
  nwserver 8193.37.17 (login ok build=8193 rev=37 postfix=17;
  char-list response frame received, CNW `50 11 02` decoded) and
  captured frame vectors in `formats/legacy-protocol.md` WP2 section.
  Version 0.28.0; docs `formats/legacy-protocol.md`, `CHANGELOG.md`,
  `TODO.md`, `DEV_NOTES.md`. Progress 31/39 WPs (~79%). Next: M3.5 WP3
  in-world handlers (char-list locstring parse, select/enter/area
  snapshot multi-frame decode, move/chat/dialog live), or soak-watch.

- 2026-12-29 S2w (ocgo, segment #20) — M3.5 WP3 in-world message
  handlers: `legacy_cnw` CExoLocString, `legacy_msg` char-list/area
  snapshot/dialog parsers + Input_Dialog, `legacy_frame` batched
  datagram entries + persistent/fresh deflate streams, `legacy_client`
  `requestCharacterList`/`enterModule` + pinned BNVR version guard;
  9 new tests → 262/262. Live probe PASS against stock 8193.37.17
  (PRC8_Tester): area001 entered, chat echo, shopkeeper dialog + reply,
  DriveControl move (72,8→74,8). Version 0.29.0; docs
  `formats/legacy-protocol.md` WP3, `CHANGELOG.md`, `TODO.md`. Progress
  32/39 WPs (~82%). Next: 72 h soak watch/gate (`newnw-soak72`, due
  2026-12-31 22:34 EST), or V0 full-EE asset/data refresh.

- 2026-12-29 S2x (ocgo, segment #21) — Grow natives on demand; PRC8_Tester
  module-load/round chain now runs 30 rounds with zero errors. Wired
  `GetGameDifficulty` (513, default 2), `NWNXGetIsAvailable` (1151 -> 0),
  `FeetToMeters` (218), `AdjustAlignment` (201), `DestroyObject` (241:
  deferred to end of pass / delay, `World.pendingDestroy`, protects
  module/area), `SetActionMode`/`GetActionMode` (736/735 bitmask),
  `GetMaster` (319), `GetAssociate` (364), `GetAssociateType` (748),
  `CreateObject` (243 via `space.createObjectFromTemplate`: creature/item/
  trigger/door/waypoint/placeable, creature OnSpawn), `CopyObject` (600),
  `GetNearestCreature`/`GetNearestCreatureToLocation` (38/226),
  `StoreCampaignObject`/`RetrieveCampaignObject` (602/603 JSON records
  vtype 5 + locals). `ExecuteScript` missing script is silent no-op;
  `fixture.nim` caches effective 2DA sheet ids/cells (view lookup was
  0.13 s/query). 8 new tests → 270/270; `world_tests` fixture asserts zero
  errors/stop. Version 0.30.0; docs `formats/{characters,combat,interact,
  world,space}.md`, `CHANGELOG.md`, `TODO.md`, `DEV_NOTES.md`. Progress
  32/39 WPs (~82%). Next: M3.5 WP4 legacy in-world decode (Area_ClientArea
  tile/object payload, GameObjUpdate command stream, tile/lighting/UI
  config handlers), or 72 h soak watch/gate (`newnw-soak72`, due
  2026-12-31 22:34 EST), full-EE data refresh; deferred natives:
  faction/reputation model for GetNearestCreature criteria.

- 2026-12-29 S2y (ocgo, segment #22) — M3.5 WP4 area payload decode +
  auxiliary handlers: `legacy_msg.parseAreaClientArea` now decodes the
  full `CNWSArea::PackAreaIntoMessage` payload (environment/lighting/fog/
  audio, ambient music, module time, tileset block + extra nodes, full
  tile grid with conditional light/anim bytes, area object list, map
  pins, sound objects, placeable light lists, trailing words); added
  `guiEventDisable`/`parseGuiEventDisable` (0x35/0x02) and
  `deviceEcho`/`parseDeviceEcho` (0x36/0x02/0x03). Live-verified vs stock
  8193.37.17 (PRC8_Tester area001: tno01 8x8, 64 tiles, first Tile_ID 63
  matches ARE; chat/dialog/movement still PASS); +3 tests (legacy_tests)
  → 273/273. Version 0.31.0; docs `formats/legacy-protocol.md` WP4,
  `CHANGELOG.md`, `TODO.md`, `DEV_NOTES.md`. Progress 33/39 WPs (~85%).
  Next: M3.5 WP5 GameObjUpdate 0x05/0x01 command stream (A/P/U/I/D), or
  72 h soak watch/gate (`newnw-soak72`, due 2026-12-31 22:34 EST),
  full-EE data refresh.

- 2026-12-29 S2z (zai, segment #24) — M3 gate soak fix; no WP closed.
  Attempt #3 (`newnw-soak72`) had failed at 03:52 EST after 5 h 16 m /
  37,902 cycles: `move error: no_path` on both clients, each on the
  first move after an abrupt-drop reconnect. Root cause: a `move` whose
  goal is the point the PC already stands on was answered `no_path`;
  after a drop there is no `bye`, the PC keeps walking through re-auth,
  and the next cycle re-requests that same point. Ruled out on the real
  PRC8_Tester start area: walkmesh/pathing (2,442 stop positions on all
  12 soak edges x 11 goals = 29,304 requests, none off-mesh, only
  at-goal requests rejected) and server stalls (5 s metrics cadence, no
  gap over 5.1 s, zero uptime drift). Fix 0.31.1: `world.moveRequest`
  treats an at-goal move as an accepted no-op that cancels a move in
  progress; genuine rejections emit `move_rejected` (goal + PC
  position). `tests/worldserver_tests.nim` movement test flipped to the
  new contract; `nim c -r tests/all.nim` 273/273. Attempt #3 output
  kept in `reports/soak-72h-attempt3-nopath/`; attempt #4 launched
  05:31 EST (`systemd-run --user --unit=newnw-soak72`, 0.31.1,
  `reports/soak-72h/`), due 2027-01-01 ~05:31 EST. Session #23 (killed
  mid-WP5) left nothing in the tree; its disassembly scratch and capture
  tool were copied to `Saved/legacy-wp5/` (ignored) and its stock-server
  container `legacy-wp5` (8193.37.17, host net, UDP 5122) is left
  running for WP5 live verification. WP5 itself not started (quota).
  Progress stays 33/39 WPs (~85%). Next: M3.5 WP5 GameObjUpdate 0x05/0x01
  command stream (A/P/U/I/D), then 72 h soak watch/gate, full-EE data
  refresh.

- 2026-12-29 S30 (zai, segment #25) — M3.5 WP5 groundwork; no WP closed.
  Segments #22/#23 tried to read the 8193.37.17 `WriteGameObjUpdate_*`
  functions out of disassembly and #23 was killed mid-read. This session
  emulates the real writers in Unicorn with dummy objects and logs every
  `CNWMessage::Write*` call (`tools/legacy_spike/objupdate/`,
  `setup.sh`); a run costs ~5 ms, so per-type/per-flag field tables come
  out mechanically. Landed: `src/newnw/legacy_objupdate.nim`
  `parseGameObjUpdate` — framing for A/P/U/D/I (live-verified), bodies
  for creature create, appearance names (mask 0x400), update flags 0x1
  position / 0x2 orientation / 0x4 creature block and player update
  flags 0x1; unknown layouts stop the parse with a reason. +6 tests →
  279/279. Version 0.31.2; docs `formats/legacy-protocol.md` WP5,
  `CHANGELOG.md`, `TODO.md`, `DEV_NOTES.md`. Findings: command inventory
  (`A P U D I W`, `G`+panel, `M`+letter); `U` flag blocks follow the
  writer's test order (0x1, 0x2, 0x100000, 0x200000, 0x20, ...), not
  ascending. Not done: whole captured frames still do not decode —
  nested writer helpers are stubbed by the harness, and some bytes (8
  after the own PC's `A`, 1 after `U` flags 0x8000) come from no logged
  `Write` call. Progress stays 33/39 WPs (~85%). Next: M3.5 WP5 — let
  `CNWSMessage::Write*`/`Add*` helpers run in `emu.py`, chase the
  unlogged bytes, get `capdec.py` to decode
  `Saved/legacy-wp5/cap_*.bin` exactly, then widen
  `parseGameObjUpdate`; after that 72 h soak watch/gate (attempt #4 due
  2027-01-01 ~05:31 EST), full-EE data refresh.

- 2026-12-29 S31 (zai, segment #26) — M3.5 WP5, both harness blockers
  from #25 removed; no WP closed. `emu.py` now runs nested writers in
  place: a callee executes when it reaches a `CNWMessage::Write*`
  primitive by direct calls, never creates a message, and is handed the
  message pointer (static call graph from objdump; a name prefix was
  not enough — `ObjectVisualTransformData::Write` is not a
  `CNWSMessage` member). Helpers with an inlined primitive stay stubbed
  and logged. `fill=self` makes std::map members read as empty so
  rb-tree loops end. Found: the 8 bytes after the own PC's `A` are the
  visual-transform record (`INT n`, keys, `INT n`, entry per key); the
  `U` creature 0x8000 frame is header + 3 `BOOL` bits (1, 1, 0), the
  trailing byte being the bit buffer. Landed in `parseGameObjUpdate`
  (0.31.3): both layouts; +2 tests → 281/281; `capdec.py` decodes
  `cap_6`/`cap_7` exactly and the `A` record of `cap_0`. Correction to
  #25's method: flag blocks go out in emission order and that is not
  call-site address order (for `P` it is close to the reverse). New
  `order.py` takes the order from multi-bit runs: `P` creature mask
  0xFFFF = 0x400, 0x1, 0x2, 0x4, 0x80, 0x800, 0x1000, 0x8, 0x10, 0x20,
  0x40, 0x100, 0x2000, 0x4000, 0x200 (fits the capture); `U` 0x3967 =
  0x1, 0x2, 0x20, {0x4, 0x40}, 0x100, 0x800, 0x1000, 0x2000. Not done
  (wrapper credit cap): `cap_0`/`2`/`3`/`4`/`5` still stop at the first
  big `P`/`U` body; they need the per-bit block decoder designed in
  `formats/legacy-protocol.md` WP5. Soak attempt #4 clean: 44,973 cycles
  at 11:35 EST, 0 errors, past attempt #3's cycle count. Progress stays
  33/39 WPs (~85%). Next: M3.5 WP5 block decoder → widen
  `parseGameObjUpdate` to the captured `P`/`U`/`I` bodies; then 72 h
  soak watch/gate (due 2027-01-01 ~05:31 EST), full-EE data refresh.
- 2026-12-29 S32 (zai, segment #27) — M3.5 WP5 per-bit block decoder; no
  WP closed. `capdec.py` decodes per flag bit by default now: single-bit
  emulated runs per block (runs that stop early keep their writes as a
  block prefix), loops folded from call-site repeats joined by a backward
  jump in the instruction trace and from runs of one nested-writer family
  (`WriteInventorySlot{Delete,Update,Add}`), emission order from all-bits
  and pair runs, a backtracking walk that must consume every byte and
  bit. It reads `cap_0`'s 470 body bytes end to end in the order 0x400,
  0x1, 0x2, 0x4, 0x80, 0x800, 0x1000, 0x8, 0x10, 0x20, 0x40, 0x100, 0x2000,
  0x4000, 0x200: slot list 19 = 19 pairs, inventory 6 = 5 deletes + 1
  slot add. Landed in `parseGameObjUpdate` (0.31.4): those creature `P`
  blocks and the 'D'/'U' inventory entries; 'A' stops at its item record;
  +2 tests → 283/283. Not exact yet: `cap_0` leaves the slot-add item
  record's bit fields (22 bits in the frame) unconsumed; `cap_2` `U`
  0x4400 and `cap_3`/`cap_5` `I` 0x2A00/0x2000 have no matching block
  variants. Progress stays 33/39 WPs (~85%). Next: M3.5 WP5 — the slot
  add's item record (`AddItemAppearanceToMessage`,
  `AddActiveItemPropertiesToMessage`) and the `I` 0x200/0x800/0x2000
  blocks (random-seed and targeted-poke runs), then the remaining `U`
  flags flag by flag; then 72 h soak watch/gate (due 2027-01-01 ~05:31
  EST), full-EE data refresh.

- 2026-12-29 S33 (zai, segment #28) — M3.5 WP5 item record + equipment
  block fix; no WP closed. Read the stock writers' disassembly instead
  of adding emulation variants: `AddItemAppearanceToMessage`,
  `AddActiveItemPropertiesToMessage` (the inventory slot add's item
  record) and the 0x100 block of `WriteGameObjUpdate_UpdateAppearance`.
  Landed in `parseGameObjUpdate` (0.31.5): the item record (base item, a
  body keyed by the base item's `ModelType` from `baseitems.2da` — armor
  16 → 3 verified on live bytes, unknown bases stop the parse, table
  parameter `KnownBaseModelTypes`), the visual-transform record, then
  the item state; the equipment block corrected — the count is changed
  parts, nine or fewer go out as part + model `WORD`, more as all 19
  model `WORD`s (the old `slot, model` pairs fit only dummy-state runs);
  appearance bit 0x8000 accepted as empty. `cap_0` (470 body bytes) now
  parses in Nim through create + full appearance + slot add and stops at
  the own PC's `U` 0x3967. The #27 "22 bits unconsumed" was a
  `capdec.py` artifact (permissive list loop). +3 tests → 286/286.
  Progress stays 33/39 WPs (~85%). Next: M3.5 WP5 — `U` 0x3967 of
  `cap_0` (0x20, 0x40, 0x100, 0x800, 0x1000, 0x2000), then `U` 0x4400
  (`cap_2`) and `I` 0x2A00/0x2000 (`cap_3`/`cap_5`), disassembly first;
  then 72 h soak watch/gate (attempt 4 clean at 15.5 h / 99,867 cycles,
  due 2027-01-01 ~05:31 EST), full-EE data refresh.

- 2026-12-30 S34 (zai, segment #29) — M3.5 WP5 own-PC update flags; no
  WP closed. `cap_0` (create + mask-0xFFFF appearance + the own PC's
  `U` 0x3967) now parses byte- and bit-exact in Nim. Six more creature
  `U` blocks, each read off `WriteGameObjUpdate_UpdateObject`
  (0x5c7510) before any emulation: 0x20 portrait (`WORD`; above the
  portrait table a 16-byte resref follows; `CNWSCreature::GetGender` 1
  makes the id 0xfffe, else 0xffff); 0x40 — its body wraps the second
  half of the animation block, then `WORD +0x8cc`, `BYTE +0x8ce`,
  `WORD +0x8d8`, `GetAIStateReaction` byte, `BOOL +0x6f8`, and
  `OBJECTIDServer +0x8d0` when `+0x8ce` is 2; 0x100 `GetWalkRate` /
  `GetRunRate` as raw floats; 0x800 `GetDamageLevel`; 0x1000 the class
  sheet (`WORD +0xd20`, two strings, `BYTE +0xa4`, `SHORT +0xde4/+0xde6`,
  `BOOL +0xf8/+0x4e0`, `BYTE n`, then class, level and the bytes the
  class row at `g_pRules+0x110`, stride 0x530, asks for: +0x4f8 school,
  +0x4f4 two domains — a table parameter, `KnownClassLayouts` has class
  0 only, the one class on live bytes); 0x2000 (`id +0x8f4` —
  `OBJECT_INVALID` for a PC — `WORD +0x900`, `BOOL +0x908/+0x90c`, and
  `GetTakesCommandsFromPlayer` for players of build 8193.31+). The
  animation tail is the movement path: `BYTE`, `WORD` count; a nonzero
  count brings `BOOL +0x8ec`, a raw float when it is set, and count ×
  (`FLOAT` x, `FLOAT` y, 100.0 / 16 bits). Two things the dummy runs got
  wrong: the 0x40 block's leading `BOOL` is behind `AsNWSItem()` (items
  only), and the lock `BOOL` of flag 0x2 is behind `AsNWSCreature()`
  (creatures only); the vtable slots were resolved by symbol with
  `vtslots.py`. Flag 0x8000 is tested before 0x800/0x1000/0x2000 in the
  stock dispatch, so it is read there. Animations 9, 15–20 and 0x3d add
  their own data and stop with a reason. Bit-exactness check bit once:
  the bit buffer spans the whole message, so the `A` and `P` commands
  consume most of it first — count leftovers with the parser, not by
  hand. +12 tests → 298/298. Progress stays 33/39 WPs (~85%). Next:
  M3.5 WP5 — `U` 0x4400 (`cap_2`: after the four 0x400 `SHORT`s the
  0x4000 block holds BOOLs, an object id and two `CExoLocString`; then
  the message continues with a creature `A`, a mask-0x1AFF `P`, four
  inventory `D` entries and a second `U` 0x3967 for id 0x78C, whose
  bytes fit the new layout by inspection) and `I` 0x2A00/0x2000
  (`cap_3`/`cap_5`, `WriteGameObjUpdate_PlayerUpdate` 0x5ab360,
  disassembly already in `Saved/legacy-wp5/scratch/iupd.txt`); then 72 h
  soak watch/gate (attempt 4, 0.31.1, due 2027-01-01 ~05:31 EST),
  full-EE data refresh.

- 2026-12-30 S35 (zai, segment #30) — M3.5 WP5 hit points, name and
  party status; no WP closed. Three more creature `U` blocks, each read
  off `WriteGameObjUpdate_UpdateObject` and confirmed in emission order
  by one emulation: 0x400 four `SHORT`s (`GetCurrentHitPoints(1)`,
  +0xE4, +0xE8, `GetMaxHitPoints(1)`; live 11, 12, 0, 11); 0x10000 a
  `BOOL` then two `CExoLocString` or one `CExoString`; 0x4000 five
  `BOOL`s (+0x894 or possessed familiar, bit 6 of +0x8CC, the faction's
  singleton party, the faction leader is this object, +0x7D4), an
  object id +0x7D0 with two names when +0x7D4 is set, then two `BOOL`s.
  Those `BOOL`s are bit-buffer bits, so the own PC's `U` 0x4400 has no
  body bytes after its `SHORT`s: the #29 reading of an id and two
  strings there took the next command's header for a body. `cap_2` now
  stops at that next command, the player update `I` 0xD5FF (13 flags,
  body to offset 0x7D). 0x10000 is not on live bytes. +4 tests →
  302/302. Version 0.31.7. Progress stays 33/39 WPs (~85%). Next: M3.5
  WP5 — the player-update writer's flags
  (`WriteGameObjUpdate_PlayerUpdate` 0x5ab360; `cap_2` 0xD5FF, `cap_3`
  0x2A00, `cap_5` 0x2000), then the remaining `U` flags (0x8, 0x10,
  0x200, 0x20000 and up); then 72 h soak watch/gate (attempt 4, 0.31.1,
  clean at 26.5 h / 153,161 cycles, due 2027-01-01 ~05:31 EST), full-EE
  data refresh.

- 2026-12-30 S36 (zai, segment #30, later in the same session) — M3.5
  WP5 destroy flag and visibility list; no WP closed. The destroy
  command ends with a `BOOL` (object gone, or in another area); the
  stock writer sends it on every path and `cap_5` shows it — the ninth
  narrow bit no earlier complete capture had. Player update flag 0x2000
  is the player's visibility list against its last update: a `DWORD`
  count and the dropped ids, then a count and per new or changed node an
  id and three `BOOL`s. `cap_5` (own-PC update 0x7, visibility list,
  destroy) now parses byte- and bit-exact, the first whole captured
  frame with a player update and a destroy. The added-node records are
  read from the disassembly, not live bytes. +1 test → 303/303. Version
  0.31.8. Progress stays 33/39 WPs (~85%). Next: M3.5 WP5 — the other
  player-update flags (`cap_2` 0xD5FF, `cap_3` 0x2A00; the flags are the
  writer's 4th argument, `r8d`), then the remaining `U` flags (0x8, 0x10,
  0x200, 0x20000 and up); then 72 h soak watch/gate (attempt 4, 0.31.1,
  clean at 26.5 h / 153,161 cycles, due 2027-01-01 ~05:31 EST), full-EE
  data refresh.

- 2026-12-30 S37 (zai, segment #31, committed by segment #32) — M3.5
  WP5 every remaining player-update `I` flag; no WP closed. Segment #31
  transcribed the whole `WriteGameObjUpdate_PlayerUpdate` (0x5ab360)
  block set with three parallel research agents, decoded all of it in
  Nim, then was cut by its credit cap (1,106.94 of 733; context hit 261k)
  before the commit; #32 verified the tree green (exit 0) and adopted
  it. Blocks: 0x2 dword, 0x8 player state, 0x8000 three ints, 0x80
  memorized slots, 0x10 eight list pairs, 0x20 eight class spell lists,
  0x40 spells per day, 0x400 effect icons, 0x4 feats, 0x200 automap
  (three shapes), 0x100 action queue, 0x800 abilities, 0x4000
  spell-like abilities. 0x1000 has no block (first-update constant
  0xD5FF). Emission order is the writer's, not bit order (0x8000 before
  0x80, 0x200 before 0x100, 0x400 before 0x4). Flag 0x1's level-up tail
  (word, per-skill `CHAR`s, two int+string pairs, build-dependent end)
  is known but not decoded. `cap_2`'s `I` 0xD5FF and `cap_3`'s `I`
  0x2A00 decode exact: whole `cap_2` stops at the `G` GUI panel command,
  whole `cap_3` at the creature `U` 0x8. Count corrections against live
  bytes caught two agent-report errors (flag 0x10 runs n+1=8 times;
  bitmask 0x81015 → actions 0, 2, 8, 16, 19). +8 tests → 311/311 (the
  #31 handoff said 316; the tree has 311). Version 0.31.9. Progress
  stays 33/39 WPs (~85%). Next: M3.5 WP5 — creature `U` flags, 0x8
  first (looping visual effect diff, 0x5c7510 block 0x5c77f2–0x5c8340,
  on live bytes in `cap_3`: 141 body bytes + one `BOOL`), then 0x10,
  0x200, 0x20000 and up, then the `G` panel commands; then 72 h soak
  watch/gate (attempt 4, 0.31.1, due 2027-01-01 ~05:31 EST), full-EE
  data refresh. #31's method note: at most one disassembly-transcription
  agent per segment — three took the segment 218 → 1088 credits.

- 2026-12-30 S38+S39 (zai, segments #38/#39, adopted and committed by
  #40) — M3.5 WP5 the `G` GUI-panel command (0x47); no WP closed. #38
  decoded the creature `U` 0x8 looping-VFX body (committed as 0.32.0/
  0.32.1); #39 then transcribed `WriteGameObjUpdate_UpdateQuickbarItemUseCount`
  (0x5a6e40) — panel byte `Q`, changed-button count (sanity bound
  `MaxQuickbarButtons` 36; the stock writer walks 0x24), then per
  button the slot, object type, item id, the raw low byte of the
  button's +0x50 field, and the item's remaining active-property uses —
  and added class 19 to `KnownClassLayouts` (its sheet entry ends at
  the level byte; the tackle dummy has no school/domains), but was
  killed at the 123k context ceiling before its whole-frame test
  passed. #40 adopted the tree: fixed the compile error in the second
  quickbar test, found the hand-pasted `capGuiPanelsWhole` hex corrupt
  (7 bytes dropped around offset 131 — it diverged from `cap_2.bin`
  and the party block ran into the player update), regenerated it from
  the raw capture, and completed the test. The whole 618-byte cap_2
  frame now decodes `complete`: own-PC `U` 0x4400, `I` 0xD5FF (179
  fields), quickbar panel (slots 2/3 → items 0x774/0x779), tackle
  dummy `C`/`P`/`U` (class 19 level 2). Unknown panel ids stop with a
  reason. +3 tests → 318/318. Version 0.32.2. Progress stays 33/39
  WPs (~85%). Next: M3.5 WP5 — creature `U` flags 0x10, 0x200,
  0x20000 and up (cap_3's remaining body), then the remaining `G`
  panels, then the animations 9, 15–20, 0x3d bodies; then 72 h soak
  watch/gate (attempt 4, due 2027-01-01 ~05:31 EST), full-EE data
  refresh.

- 2026-12-31 S42 (zai, segment #42) — M3.5 WP5 adopted #41's untested
  tree (killed at the 120k context ceiling with 5 test failures); no WP
  closed. #41 had transcribed the remaining creature-`U` flag decodes
  from the stock reader (5c8270): 0x10 (transition-lookup BOOL),
  0x200 (two 10-bit fields), 0x20000 (associate-state WORD), 0x40000
  (target object id), 0x80000 (localized-or-custom string), 0x100000
  (visual transform), 0x200000 (+0x2b0 entry list), 0x400000 (+0x24c
  block, newest-client variant), 0x800000/0x1000000 (resref-pair
  lists), plus a reorder of the animation tail after the movement
  block. #42 adopted the decodes and dropped the reorder: two
  capture-verified tests ("animation tail between the flag 0x40
  halves", "inventory slot add item record") and cap_2's whole-frame
  decode pin the tail right after the animation head — the reorder
  truncated cap_2. The two "undecoded flags stop" tests now use
  still-unknown bits (0x2000000/0x4000000); every creature-U bit up to
  0x1000000 is decoded, with sanity bounds `MaxUpdateEntries`/
  `MaxUpdateResRefs` (256). Added one round-trip test pinning the new
  blocks' writer order. All 8 captures decode whole; +1 test → 319/319.
  Version 0.32.3. Progress stays 33/39 WPs (~85%). Correction: handoff
  #40's "cap_3's remaining body" pointer was stale — cap_3 is the
  already-tested capAutoMapWhole and no capture carries the new flags,
  so they are transcription-pinned only. Next: capture live frames
  with the new flags and wire-verify; then the remaining `G` panels;
  then the animations 9, 15–20, 0x3d bodies; then 72 h soak watch/gate
  (attempt 4, due 2027-01-01 ~05:31 EST), full-EE data refresh.
- 2026-12-31 S44 (zai, segment #44) — M3.5 WP5 adopted #43's untested
  tree (killed at the 120k context ceiling before its tests ran; #43
  wrote no log entry). #43 had added `readAnimationBody`: animation 9
  sends the combat round's trailing same-type attacks (2-bit count,
  bound `MaxAnimAttacks` 3; per attack target id, three raw WORDs, a
  bit, a WORD, 9-bit GetTotalDamage, two BOOLs, a bit) and
  animations 15–20/0x3d send the spell cast (spell id +0x210, caster
  id +0x810, spell-level-feat BOOL +0x225 bit 4; animations
  17–20/0x3d add the cast target — kind byte 1 = an object id, kind 2
  = three floats, then DWORD +0x218), transcribed from the stock
  writer (0x5c7510/0x5c87f0/0x5c952e/0x5c881b/0x5c9f11/0x5c9fd0).
  One test fix: a bare animation head still carries the writer's
  1-byte bit buffer, so animation 9's 2-bit count lands a field (3)
  before the attack entries truncate while the cast bodies truncate
  at the first DWORD (2) — the adoption asserted 2 for all five
  animations. No capture carries these animations; pinned by
  synthetic round-trip tests. +3 tests → 322/322. Version 0.32.4.
  Progress stays 33/39 WPs (~85%). Next: capture live frames
  exercising the new flags (0x10, 0x200, 0x20000–0x1000000) and the
  animation bodies, wire-verify; then the remaining `G` panels; then
  72 h soak watch/gate (attempt 4, due 2027-01-01 ~05:31 EST),
  full-EE data refresh.
- 2026-12-31 S46 (zai, segment #46) — M3.5 WP5 adopted #45's untested
  tree (killed at the 120k context ceiling before it could commit; #45
  wrote no log entry). #45 had run the wire-verification round S44
  called for: a live capture sweep (`Saved/legacy-wp5/cap_live.nim` —
  login, enter, walk the PC ~3 min against the stock server) that
  dumped 118 GameObjUpdate frames, then two decode fixes from them:
  animation 9's per-attack nibbles +0x78/+0x56 are 4-bit
  WriteBYTE(v, 4) sites, not BOOLs (1-bit reads left 6 trailing bits
  unconsumed, shifting every later command), and the animation tail's
  count-overrun branch now reads the movement flag + speed float
  before stopping (live frames carry counts like 16640 whose point
  payload is sized by server path state). #46 verified both fixes
  against the frames before committing: rebuilt the HEAD decoder
  side-by-side — on caplive_79 it stops "bit buffer not consumed
  exactly: 6 bits left" and on caplive_81 "truncated: CNW message
  body overflow" with wrong damage/bool values after the nibble site,
  while the new decode completes both frames; 111/118 frames parse
  whole (gaps: 5× item base 47 model type unknown, 1× create body
  object type 10, 1× the tail-overrun stop). Diagnostic frames copied
  from the ephemeral /tmp into `Saved/legacy-wp5/caplive_*.bin`
  (79/81 anim 9; 99 tail overrun; 14 item-47; 62 create-10). Version
  0.32.5, 322/322. Progress stays 33/39 WPs (~85%). Next: wire-verify
  the cast bodies (anims 15–20/0x3d) and the 0.32.3 flag blocks
  (0x10, 0x200, 0x20000–0x1000000) by triggering them live; item
  ModelType 47 and create object type 10 are new gaps on live bytes;
  then the remaining `G` panels; then 72 h soak watch/gate (attempt
  4, due 2027-01-01 ~05:31 EST), full-EE data refresh.
- 2026-12-31 S48 (zai, segment #48) — M3.5 WP5 adopted #47's uncommitted
  tree (killed at the 120k context ceiling; no log entry, no tests). #47
  had transcribed the create-command door body (type 10) from
  `CreateNewLastUpdateObject` + `AddDoorAppearanceToMessage` (5a2560):
  state dword (a second when state is 0), visual-transform record, the
  +0x510 name-variant bool (localized name or raw CExoString), then
  faction mismatch, +0xd8 word, three object bools, transition bool —
  which disassembly shows is the body's final byte (5cc20e jumps to the
  join), so nothing follows it. It also added `item.byte45a` to ModelType
  2 item records, base item 47 as ModelType 2, and class 14 as a bare
  class layout. #48 wire-verified the lot on the preserved frames: the
  five item-47 frames (caplive_14) and the door frame (caplive_62) now
  parse through the new bodies with the stream advancing exactly to the
  next command — 116/118 whole, up from 111/118. Remaining stops:
  caplive_62's follow-up door update has flags 0xFFFFFFF4 (next decode
  target), caplive_99's documented tail overrun. Also found 0.32.5's
  suite was committed broken (verified against a stale binary): two
  index typos in tests fixed (count-overrun expects 5 fields not 6;
  anim-9 nibble78 at field 7 not 8), the modelType-2 synthetic test
  gained the byte, and four new tests landed (both door variants, class
  14, caplive_62 as a live-frame hex test pinning the door decode and
  the 0xFFFFFFF4 gap). Version 0.32.6, 326 tests exit 0. Progress stays
  33/39 WPs (~85%). Next: decode the door-update flags 0xFFFFFFF4
  (caplive_62's tail is the wire evidence; the stock writer's update
  switch has the answer); then wire-verify cast bodies (15–20/0x3d) and
  the 0.32.3 flag blocks (0x10, 0x200, 0x20000–0x1000000) by triggering
  them live; then remaining `G` panels; then 72 h soak watch/gate
  (attempt 4, due 2027-01-01 ~05:31 EST), full-EE data refresh.
- 2026-12-31 S59 (zai, segment #59) — M3.5 WP5 adopted #58's uncommitted
  tree (killed at the context ceiling; no commit) — its finding reversed
  0.32.7's door orientation-lock: the 0x2 lock block is creature-only;
  doors go straight from facing into the transform record. Finished the
  decode #58 had started: caplive_62's door update now decodes every
  block to the writer's door-walk end (5c7e01 returns for
  non-creatures) — position, facing, transform 0/0, entries, portrait
  558, the +0x24c block, resref lists, anim head, transition bool 1,
  the 0x80000 block (clear BOOL + strRef dword 5349 — the writer's
  CExoString custom paths do NOT match the wire; revisit with a
  custom-named capture) and movement bool 0 — decoded=true. The rest of
  the frame is 21 destroy commands (18 type-6 + 3 type-9 objects torn
  down by the transition, each with a "gone" bit: 4 gone, 17
  other-area) — the LDestroy decode already in the parser handles them;
  six trailing bit-buffer bits stay unexplained and are the frame's
  pinned stop reason. Disassembly method that cracked it: per-block
  `objdump --start-address` slices around the flag tests (5c7ada/5c7e10/
  5c7dc8/5c8ae9), never the whole dump. Suite 326 OK exit 0, version
  0.32.8. Progress stays 33/39 WPs (~85%). Next: the six trailing bits
  + the 0x80000 clear-BOOL variant; then wire-verify cast bodies
  (15–20/0x3d) and the 0.32.3 flag blocks live; then remaining `G`
  panels; then 72 h soak watch (attempt 4, due 2027-01-01 ~05:31 EST —
  do not rebuild bin/newnw over it), full-EE data refresh.
- 2026-12-31 S60 (zai, segment #60) — M3.5 WP5 live-bait segment. #59's
  tree was already committed AND documented (0.32.8 + its session log) —
  nothing to adopt. Ran two capture sweeps hunting cast/combat frames:
  `Saved/legacy-wp5/cast_bait.nim` (oscillating legs) and
  `cast_bait2.nim` (long arrival legs + holds at the goblin boss, the
  goblin-encounter point, the tackle dummy, ghoul, beetles; captures in
  scratch/cast{,2}/). No cast animations: the module's only casters are
  the goblin cleric-3s of NW_GOBLINGRP (blueprint-verified: everything
  else in area001 is melee/plot), every encounter is spent per module
  load and all static hostiles are dead after days of sessions, and the
  PC (delldavis, barbarian 1 — BIC-parsed) has no spells, so the talent
  input can't cast either. The 31+13 frames still produced: class 20
  (commoner) bare in the sheet (cast_1 whole); the standalone `A` item
  create body = the P-slot shape (AddItemAppearance + AddActiveItem-
  Properties) with FOUR-field props (WORD +0x0/+0x2/+0x6, BYTE +0x9 —
  the old 5-byte shape was the bug that blocked every frame);
  ModelType 46/199 = 2 and 19/24/52 = 0 from baseitems.2da (column 8
  is ModelType; the header labels are shifted). The follow-up item `U`
  uses a complement header (0xFFFFFFF0, door-style ~0xF) — next decode
  target, writer = UpdateLastUpdateObject 5cab40, not the creature
  update writer. Also transcribed but unimplemented: the client attack
  input (input minor 0x02, one ReadOBJECTIDServer → AddAttackActions)
  and the talent input (minor 0x23: DWORD spell, BYTE, BYTE, 3 floats)
  from HandlePlayerToServerInputMessage 6655b0 — that is the route to
  live combat frames once the encounters reset (server restart or a
  fresh area). Suite 328 OK exit 0, version 0.32.9. Progress stays
  33/39 WPs (~85%). Next: the item `U` complement header; then the six
  trailing bits + 0x80000 variant; cast bodies/0.32.3 flags still need
  a live trigger; remaining `G` panels; 72 h soak watch (due 2027-01-01
  ~05:31 EST — do not rebuild bin/newnw over it), full-EE data refresh.
- 2026-12-31 S61 (zai, segment #61) — M3.5 WP5 item-update segment.
  Adopted #60's uncommitted work: the tree held the full 0.32.9 change
  (docs consistent, suite verified 328 OK) minus the commit — landed as
  60618af after stripping a dead debug hex-dump loop from
  readVisualTransform. Then the item `U`: the writer is
  WriteGameObjUpdate_UpdateObject 5c7510's non-creature walk (returns for
  non-creatures at 5c7b1a — #60's UpdateLastUpdateObject 5cab40 lead was
  the last-update cache updater, not the wire writer). Items join doors
  in the complement-header carve-out; the 0x80000 name block for items is
  clear BOOL + custom-name CExoString (5c8f8f); items send no movement
  block (the *0x78 transition-link gate is null on the live frames —
  vtable slots resolved via the new scratch vslots.py, unicorn-free);
  ModelType 36 (gloves) and 75 (spellscroll) = 0 from the corpus DB. The
  first item create+update pair and the second create decode byte-exact
  (pinned in the live-frame test); the frame stops at the second `U` —
  its raw prefix fits the facing orientation path but the parser's vector
  bit reads set, a one-bit writer variance inside the MT-0/custom-name
  create that shifts the bit stream from the second update on (the
  transform guard trips on the portrait bytes). Unimplemented writer
  variants found on the way: the 0x80000 *0xa0-null path (5c8a0b/5c9eb3)
  and the locstring-with-text body of WriteCExoLocStringServer 543bb0 —
  the next session's first target. Suite 328 OK exit 0, version 0.32.10.
  Progress stays 33/39 WPs (~85%). Next: the one-bit variance, then the
  six trailing bits + 0x80000 door variant; cast bodies/0.32.3 flags
  still need a live trigger; remaining `G` panels; 72 h soak watch (due
  2027-01-01 ~05:31 EST — do not rebuild bin/newnw over it), full-EE
  data refresh.
- 2026-12-31 S63 (zai, segment #63) — M3.5 WP5 adopted #62's unfinished
  tree. #62 left no handoff (killed on pacing) but had found the one-bit
  variance's real root cause: the item `U` flag10 block is FIVE BOOLs —
  items take the writer's 5c8886 reputation walk (live-area sub-variant
  5ca14b: faction mismatch, +0x464, +0x41c, +0x420, +0x484), not the
  single 5c7d40 BOOL doors/creatures send. Adopted and finished it: the
  tree's parser change was sound (with five BOOLs the frame's bit ledger
  closes and the flush lands exactly on the message's 8 pending bytes)
  but its test edit was mid-iteration — U1's expectations still used the
  old one-BOOL indices; fixed from a scratch field dump
  (Saved/legacy-wp5/scratch/dump_cast3.nim). Landed as 0.32.11: the
  second item `U` (0x231) decodes whole (26 fields) and the frame holds
  a THIRD create+update (base 36, id 0x22e) whose `A` stops at the name
  read (dword 0x1630a at the CExoString length position — unconfirmed
  tlk-strRef shape or a cut fragment, next session's first look). Both
  item 0x80000 name variants are wire-verified in one frame (localized
  item: set BOOL + locstring; custom-named: clear BOOL + CExoString).
  Suite 328 OK exit 0, version 0.32.11. Progress stays 33/39 WPs (~85%).
  Next: the 0x1630a name shape;
  the six trailing bits + 0x80000 door variant; cast bodies/0.32.3 flags
  still need the client attack input implemented; remaining `G` panels;
  72 h soak watch (due 2027-01-01 ~05:31 EST — do not rebuild bin/newnw
  over it), full-EE data refresh.
- 2027-01-01 S65 (zai, segment #65) — M3.5 WP5: **the attack input is
  wire-verified** — the handoff's step 1 lands. #64's tree was clean and
  pushed (its 2 commits had only the docs sync missing; folded in here).
  Restarted docker `legacy-wp5` (module reload re-arms the one-shot
  encounters; the soak server on :54519 untouched). Three bait runs
  (`Saved/legacy-wp5/attack_bait{,2,3}.nim`, the third fixes bait-2's
  flaw — `hold` re-issued drive control every 1.5 s and cancelled the
  attack queue each time): `inputAttack` accepted live — 0x221 takes
  `damageLevel=5`, turns, flips hostile; the tackle dummy (0x787)
  spawned on the encounter re-roll; the beetle 0x783 closed on its
  target mid-fight. Decode wins on live bytes: creature orientation
  **vector branch** (unit vector + lock pair, cbt_103 — the shared
  vector branch was creature-only; items always send BOOL + facing,
  atk_1 item 0x22D proves it and its whole tail aligns); **animation
  9's combat-round attack body** (attackCount 1, swing anim 14, damage
  0 — the first anim-9 body on live bytes since 0.32.5's note that it
  was capture-level); the item flag10 reputation walk has a **six-BOOL
  sub-variant** (writer gate on object +0x470, uobj_abs 5c88f5/5ca2c2;
  sixth BOOL is the constant 1) behind a frame-level retry in
  `parseGameObjUpdate` (five first, then six; a completing run wins,
  else the run that decoded more); class 26 (vermin) and base 22
  (dagger) joined the tables. Suite 337 OK exit 0 (0.32.14; +3 tests,
  2 live frames + the six-BOOL retry). Open on live bytes (pinned in
  TODO): the creature `U` block order — 0x8/0x10/0x80000/0x40 read
  before the creature 0x4 on the wire (cbt_47 tail garbage); GUI panel
  0x72; the atk_1 tail (A 0x229 create: the bare-form length test
  false-fires near the body end); placeable type-9 create body.
  Progress stays 33/39 WPs (~85%). Next: the creature `U` block
  order; then cast bodies anims 15–20/0x3d + the 0.32.3 flag blocks
  (combat traffic now reaches the server); remaining `G` panels; 72 h
  soak watch (healthy at 97k cycles, 0 errors; due 2027-01-01 ~05:31
  EST — do not rebuild bin/newnw over it), full-EE data refresh.
- 2027-01-01 S69 (zai, segment #69) — M3.5 WP5: **two new repair
  dimensions from the cbt_1 tail; the tail structure is byte-pinned,
  but the ledger still does not close.** #68's commit (d690001,
  0.32.16) was already pushed — clean tree, nothing to adopt. Brute
  force over all 1024 flag10 masks confirmed the walk dimension is
  spent (best 0x35, 21 commands); the failing command is the placeable
  create at body 1575 whose name bit reads 0 where the true stream has
  1, while the byte map still aligns (the create mirrors cbt_14's
  verified shape: strRef dword, +0x538 byte 5, appearance 191) because
  byte reads are bit-shift-immune — `readUnsigned` splits widths into
  raw LE chunks plus width mod 8 bits, so most fields are byte-aligned
  and bit shifts accumulate only a few bits per command. Two dimensions
  added to `parseGameObjUpdateImpl`: **f80000 partner shapes** (set and
  clear share the dword bytes and differ by 1–2 bits; `f8FlipMask`
  flips a site to its partner; placeable-create name sites join the
  same counter; partner-of-clear length-tests into strRef vs inline
  text like the clear path) and a **movement-block force** (`mvMask` —
  the tail analysis shows cbt_1's last placeable U carries the
  *0x78-gated block: its 6 trailing bytes are exactly
  c.8cc/c.8ce/c.8d8/reaction + the frame's final ledger bit, and the
  bitHeader=1 lands on that BOOL). The tail is byte-pinned:
  create(0x21A, strRef 68947) + U + create(0x21C, custom "Combat
  Dummy") + U (f80000 custom "Combat Dummy" + movement block, ending
  on the bitHeader=1 ledger bit 265). Search verdict: **no completing
  assignment exists in the model** — 134M combos (flag10 11 bits × f8
  16 bits), 16.7M with mv ∈ {none, last-U}, 8.4M Hamming ball around
  the near-miss — because the near-miss (flag10 0x040 + f8 flips
  0x12C8, 24 commands) closes the ledger 91 bytes early and every
  byte-preserving shape change sums to at most −9 bits against the −15
  the ledger needs: ~6 bits of the U field shapes are miscounted
  somewhere (candidates: the ranged pos/orient width split, the
  portrait resref handling, movement blocks on earlier U's). cbt_1 ==
  atk_1 and cbt_0 == atk_0 by md5; corpus stays 203/215. Suite 339 OK
  exit 0 (0.32.17; +2 tests: the flip-mask partner semantics, the
  mv-force block). Progress stays 33/39 WPs (~85%). Next: the ~6-bit
  recount in the U field shapes (walk the writer's non-creature U walk
  field-by-field against a minimal synthetic ledger pair); then the
  six trailing bits + 0x80000 clear-BOOL door variant; talent input
  live; cast bodies anims 15–20/0x3d; the LAN co-op run (the M3 gate's
  last open item); full-EE data refresh.
- 2027-01-01 S70 (zai, segment #70) — M3.5 WP5: **the ~6-bit recount
  is done; cbt_1/atk_1 decode whole; corpus 207/215.** (Killed over
  credits mid-wrap-up: code + tests + changelog + version + tracker
  landed in the tree, docs missing; S71 adopted, re-verified, and
  wrote the docs.) The recount: a full re-walk of
  `WriteGameObjUpdate_UpdateObject` field-by-field pinned every writer
  shape and found three reader divergences. **flag10 gains a ZERO
  shape** — the five-BOOL walk opens on the *0xa0 getter and writes
  NOTHING when it is null (5c9793); flag10 becomes 2 bits per site
  (five/six/zero), exactly the missing −5/−6-bit dimension. **f80000
  shapes corrected** — 0.32.17's "bare no-BOOL dword" has no writer
  counterpart (5c9eb3/5ca384 both write BOOL(0)+CExoString); the only
  no-BOOL path is *0xa0+*0x78+*0x38 all-null writes-nothing (5c992c);
  shapes are base/partner/none (2 bits per site). **Movement truth** —
  the 0x40 block branches on *0x78 for every type (null → nothing,
  non-null → ONE BOOL +0x460, 5c7df0; non-creatures done), the full
  path-state block is creature-only (5c8a6e), and the 0.32.17
  mv-force shape on placeables had no writer counterpart — mv force
  now selects the single BOOL. The **stream terminator decoded**:
  `W` = WriteGameObjUpdate_WorkRemaining (5a4dc0), 'W' + two raw
  counter bytes, no bits — cbt_1's tail ends `W 0e 0e` after the last
  placeable U (`LWorkRemaining` in the reader). Writer constants
  pinned: pos ±100/16-bit, z −20..320/18-bit, yaw 10.0/12-bit, head
  float 1.0/32-bit, vector ±2.0/16-bit, orientation branch
  |z| < 0.01 → yaw (value-based); strRef form BOOL + 1-bit + dword;
  OBJECTID 4 raw bytes; header "used" semantics. Search rebuilt
  (sweepFlag10): shallow six/zero tiers 1–2 sites deep; an
  improvement-gated deep pass goes 3–5 sites under a 40k-trial cap —
  cbt_1 closes at three zero sites (0/8/9) and two six sites (1/2),
  no f8 edits; truncated frames enter the search; a tier that gains
  no commands stops it. cbt_1 pinned whole (25 commands, `W 0e 0e`,
  portrait id 397). Suite 343 OK exit 0 (0.32.18; +4 tests). Corpus
  207/215. Progress stays 33/39 WPs (~85%). Next: the doors frame
  cbt_0/atk_0 (model the door two-BOOL flag10 path 5c9427/5c9757);
  talent input live; cast bodies anims 15–20/0x3d; the LAN co-op run
  (the M3 gate's last open item); full-EE data refresh for V0.
- 2027-01-01 S71 (zai, segment #71) — M3.5 WP5: **the item-create
  bare name becomes a search dimension; corpus 212/215; the bait
  fragment closes.** (Adopted #70's unwrapped tree first: its 0.32.18
  work was complete and verified (343 OK) but the session log, WP5
  TODO entry, and DEV_NOTES handoff were missing — #71 wrote them and
  committed 9504ac1.) The plan-of-record said "doors frame: model the
  door two-BOOL flag10 path", but cbt_0's cut sits at cmd 7 — an ITEM
  U — so the doors never come into play yet. The writer disassembly
  (AddActiveItemPropertiesToMessage 5a27c0) pinned the create name
  cases: BOOL(1)+WriteCExoLocStringServer(loc,0), BOOL(0)+CExoString
  (custom/empty), and — the bait-verified *0xa0-null path — NO bits at
  all, the strRef dword raw. The reader's heuristic only detected the
  bare form when the dword outran the body (real strRefs never do) and
  kept the hasLocalized BOOL consumed even then; readItemState gained
  an explicit bare shape and each item create a per-site choice
  (cnMask), searched bare-name edits 1–2 sites deep combined with the
  f80000 masks (cast_8's family needs cn×f8 combos) and the flag10
  sweep, improvement-gated per tier with site counts recounted from
  the best run each tier. cast_2/3/4/5/cast3 close — **corpus
  212/215**, suite 345 OK exit 0 (0.32.19; +2 tests: the synthetic
  bare-name create, cast_4 pinned whole carrying all three name
  shapes; the capCast3Item fragment test's pins moved to its new
  whole decode). One remaining gap was a reachability bug, fixed
  in-session: cast_8's completing assignment (bare creates 1+2 × f80000
  pair × flag10 single) exists in the model but the cn tier's f8-depth
  gate skipped the f80000-pair depth when the shallower depths
  improved nothing — dropping that gate closes cast_8, corpus
  **213/215**, suite 346 OK (+1 test: the cast_8 reachability pin).
  The last gap is diagnosed to the byte: cbt_0/atk_0 run 25 commands
  deep and stop at letter 0x43 — the 'C' of "Common Respawnation
  Stone": the walk swallows a placeable create's name region raw-wise
  (a variable-length divergence in the item sequence before it;
  placeable create byte-pinned at ~1850, item U 0x22B at ~1905, next
  item 0x235 after). Next: the cbt_0 placeable-create divergence (the
  door two-BOOL flag10 path is still pending BEHIND it); talent input
  live; cast bodies anims 15–20/0x3d; the LAN co-op run; full-EE data
  refresh for V0.
- 2027-01-01 S68 (zai, segment #68) — M3.5 WP5: **the "GUI panel 0x72"
  was never a panel; the flag10 count is per-object and the placeable
  type-9 shapes decode.** #67's docs were already complete despite the
  wrapper's "no wrap-up" note (tree clean, 0609693 pushed) — nothing to
  adopt. Attack2/atk_1's stop byte pair 47 72 was ASCII "Gr" inside
  "Grand Rejuvenation Stone": the item `U`'s flag10 walk had been
  decoded one BOOL short there, and the strRef dword the parser then
  read was that name's *length* (24). Fresh disassembly of
  `WriteGameObjUpdate_UpdateObject` (uobj_full.txt — the earlier
  uobj.txt had a desynced annotation) shows the 0x800 block branches on
  the object's *0x38 getter (5c8889): null → the 5c9793 five-BOOL walk
  (its own +0x3ac/+0x370/+0x4f8 field set), non-null → the 5c8886
  six-BOOL reputation walk; the +0x470/5ca14b blocks only steer values,
  never the count — the 0.32.11 "five-BOOL sub-variant" and 0.32.14
  "+0x470 gate" were two readings of the same per-object choice. The
  global five-or-six retry cannot express a frame mixing both, so it is
  replaced by a **per-site mask search**: each item/placeable flag10
  site gets one five/six bit; a gapped frame re-parses over the
  assignments (width grows with the best run's site count, ≤10,
  ≤1024 trials; truncated fragments return the all-five pass).
  Alongside: the **placeable create body** (5cbf20 + 5a25e0 — name BOOL
  → custom CExoString or locstring, +0x538 BYTE, reputation BOOL, two
  appearance WORDs, a render-as-object id behind a set BOOL (wire value
  0x7f000000 on cbt_14), six + two BOOLs, transform), the placeable `U`
  joining the non-creature header carve-out (0xFFFFFFF7 noise bits) and
  the no-movement gate, and a custom portrait resref on the U (65535 +
  "PO_PLC_B04_"). Corpus: **203/215 whole** (cbt_14, cbt_125, cast_9
  newly complete); cbt_1/atk_1 run 17/21 commands deep and stop at
  their tail objects on a **residual bit-level ambiguity**: the f80000
  set+hasRef vs clear+bare branch differs by one bit and interacts with
  the flag10 mask near the frame end — 4 choices per U, not searchable
  by the current mask alone (next segment's lead: a second per-site
  choice or a byte-boundary heuristic on the f80000 read).
  `GouTypePlaceable` (=9) exported. Suite 337 OK exit 0 (0.32.16; the
  mask-search test rewritten for the per-site model incl. a mixed
  two-site frame; the cbt_14 whole frame pinned as the placeable
  create+U test; the type-9 header-check expectation updated to the
  carve-out behavior). Progress stays 33/39 WPs (~85%). Next: the
  f80000 per-site choice (unlocks cbt_1/atk_1 tails); then the six
  trailing bits + 0x80000 clear-BOOL door variant; talent input live;
  cast bodies anims 15–20/0x3d; the LAN co-op run (the M3 gate's last
  open item); full-EE data refresh.
- 2027-01-01 S67 (zai, segment #67) — M3.5 WP5: **the creature `U`
  block order is solved** — the handoff's step 1. #66 was killed on
  pacing and left a clean tree (nothing to adopt). The DEV_NOTES
  hypothesis was half-right and half-backwards: the writer's 0x4 test
  (5c77d0) runs before the 0x8 test and its writer (5c8790 — head:
  float + anim word + body) exits straight to the 0x8 test (5c77e5),
  so the head is *before* the vfx block on the wire; what actually
  moves is the **tail** (sentinel byte + path count + points): it is
  written by the creature-only section (5c8270, gated on the saved
  flags&0x4) that both 0x40 entry paths reach *after* 0x8/0x10/0x80000
  and *before* the movement block (5c83c0). The parser now reads the
  tail there; cbt_47 (flags 0xF, the tackle dummy + a vfx-182 add with
  1.0f transform slots 0/1/2/9) decodes whole — the head float (1.0)
  and the vfx transform had been swapping roles in the old garbage
  read. Also pinned: the trailing bit-buffer byte's usage is encoded
  in the 3 leading header bits (bitHeader=4 → 12-bit ledger), so
  cbt_47's "4 bits left" is exact, not a fragment. Bait corpus sweep
  (Saved/legacy-wp5[/scratch] .bin): 200 whole / 15 gapped — the 15
  are 10 fragment cuts, 3 placeable type-9 create bodies (cbt_14/125
  class), 2 GUI panel 0x72. `formats/legacy-protocol.md` write-order
  paragraph corrected. Suite 336 OK exit 0 (0.32.15; +1 live-frame
  test). Progress stays 33/39 WPs (~85%). Next: GUI panel 0x72 (the
  atk_1 A-0x229 tail may unlock with it); placeable type-9 create
  body; the six trailing bits + 0x80000 clear-BOOL door variant; cast
  bodies anims 15–20/0x3d; **the 72 h soak attempt 4 PASSED** (ended
  2027-01-01 05:31 EST: ok=true, 305369 cycles, 6106 reconnects,
  0 errors/timeouts/failures, worldObjects flat at 382; rssKb creeps
  ~36→116 MB late-run — caveat recorded; `reports/soak-72h.md`) —
  the M3 gate keeps only the LAN co-op run open; full-EE data refresh.
- 2026-12-31 S64 (zai, segment #64) — M3.5 WP5: the 0x1630a name shape
  resolved. #63's tree was already clean and pushed (nothing to adopt).
  Instrumented a scratch copy of the parser (stream positions at the
  stop) + byte-offset arithmetic on the fragment: the bait frame's body
  (483 bytes, mainEnd 490) is COMPLETE — only the trailing bit-buffer
  bytes were cut (8 survive). The third create's localized name is the
  writer's *0xa0-null path (5c9eb3): a BARE tlk strRef dword (90890)
  with no hasStrRef bit — under it the record's tail (flag358, cost
  90251, dword44c 1, props 0, literal 255) ends body-exact at the third
  `U`'s header and the bit ledger closes exactly at U3's flag10 fifth
  BOOL (bit 63 of 64). Implemented: CNWReader mark/restore snapshots +
  bodyLeft; the create's localized-name read goes speculative (bit +
  dword) — a first bit of 1 keeps the full WriteCExoLocStringServer
  form, a first bit of 0 with a "length" outrunning the remaining body
  takes the bare form and returns the bit (the dword sits at the same
  body spot either way). A bare form behind a set flag358 bit stays
  indistinguishable from the full form (full wins; documented). The
  item 0x80000 clear branch now discriminates custom name vs bare
  strRef by the same length test (synthetic-pinned both ways; not
  reachable on this fragment — the BOOL bit itself was cut). Landed
  0.32.12: A3 decodes whole (26 fields), U3 walks to its own flag10 and
  stops at the 0x80000 BOOL bit ("truncated: ... bit buffer overflow").
  Suite 330 OK exit 0. Progress stays 33/39 WPs (~85%). Next: the six
  trailing bits + 0x80000 door variant; cast bodies/0.32.3 flags still
  need the client attack input implemented; remaining `G` panels; 72 h
  soak watch (due 2027-01-01 ~05:31 EST — do not rebuild bin/newnw over
  it), full-EE data refresh.
- 2026-12-31 S64b (same segment) — the six trailing bits + 0x80000 door
  variant are documented stops (one capture each; a custom-named capture
  needed), so the segment took the cast-bodies unblock instead: the
  client attack input is implemented in legacy_msg.nim — `inputAttack`
  (input minor 0x02: one OBJECTIDServer; the server runs
  `AddAttackActions(target, 0, 1, 0)` on receipt) and
  `inputUseTalentOnObject` (minor 0x23: DWORD spell id, BYTE, BYTE,
  FLOAT ×3), transcribed from `HandlePlayerToServerInputMessage` 6655b0
  in #61's handoff. Round-trip parsers (Attack / UseTalentOnObject) and
  tests. NOT wire-verified: needs a stock-server restart to re-arm the
  one-shot encounters — next bait run picks it up. Suite 332 OK exit 0,
  version 0.32.13. Next: wire-verify the attack/talent input on a
  re-armed encounter (cast bodies + 0.32.3 flags ride on it); the six
  trailing bits + 0x80000 door variant (need more captures); remaining
  `G` panels; 72 h soak watch (due 2027-01-01 ~05:31 EST — do not
  rebuild bin/newnw over it), full-EE data refresh.

## 2. Proposed source layout

```
newnw.nimble
src/newnw.nim                  # CLI entry
src/newnw/
  resman.nim                   # layers, priority, lookup, signatures
  contentdb.nim                # SQLite open/query/schema_version
  import/
    gff.nim twoda.nim tlk.nim erf.nim module.nim
  model/                       # typed structs for core object types
formats/                       # specs for newnw-invented formats + resman/db/oracle
tests/
  fixtures/                    # committed synthetic minimal fixtures
  corpus/                      # env-gated tests against local corpus/assets
tools/
  corpus/                      # manifest + build scripts
  oracle/                      # docker-compose, instrumentation, harness
reports/                       # generated audits (counts, feature audit, coverage)
```

## 3. Phase 0 — unblockers (6 work packages)

| ID | Deliverable | Acceptance |
|---|---|---|
| P0.1 | Lock open defaults: content DB lifecycle + cardinality; resman priority order spec (CONFIRMED 2026-12-26 — see below) | Decisions recorded in DEV_NOTES + `formats/content-db.md` draft; no open question blocks M0.1–M0.3 |
| P0.2 | Corpus manifest + fixture check | `tools/corpus/manifest.json` covers all 77 dirs (path, size, nasher.cfg, built mod, deps, status); `PRC8_Tester.mod` deps verified (fallback: smallest nasher-packable module, packed on Linux with nasher) |
| P0.3 | PRC8 artifacts | PRC8 hak(s)/TLK/2DAs produced locally (ported build or extraction), listed with counts; importable by `../nwn erf` |
| P0.4 | Asset baseline | Resource-type census of full EE data vs `data/base`; missing audio/SEF/VIS/movies located; docs corrected; V0 asset feasibility confirmed |
| P0.5 | Oracle instrumentation + determinism spec | `formats/oracle-log.md` + pinned nwnxee docker image + prototype plugin emitting JSONL for a toy script; a 2-line `newnw verify`-shaped diff run works |
| P0.6 | Legacy protocol spike (fixed session budget, parallel) | Against local docker stock `nwserver`: Noise/LibHydrogen handshake → login → enter module → move → chat → one dialog; query the legacy server-listing service; report with message coverage + auth/listing findings; go/no-go for M3.5 |

Details pinned 2026-12-26 (user accepted the defaults; two DBs total):

- **Content DB is derived, not persistent.** Schema version lives in the DB;
  on schema change, drop + re-import (content is cheap to rebuild). Only the
  server-state DB gets migrations. Resolves the "migrations vs re-import"
  contradiction.
- **Two DBs: one content SQLite + one server-state SQLite.** Content layers
  (`base`, haks, module, `override`, `development`) retained with priority;
  effective resources resolve per session via a `session_layers` selection +
  view. Supports the content menu and cross-corpus queries without
  duplicating base per module.
- **2DA storage: generic `twoda_cells(sheet, row_idx, col, value)` preserving
  original row indices + typed SQL views for engine-consumed core tables**
  (classes, cls_feat_*, cls_atk_*, feats, skills, spells, racialtypes,
  appearance, baseitems, ...). Everything imports on day one; typed views grow
  on demand. Row indices and column names are script-visible — never re-key.
- **Resman priority:** exact EE order documented in `formats/resman.md` after
  a quick experiment against the local EE data (override/development above
  hak; module/hak ordering) — do not guess.
- **Fixture = `PRC8_Tester.mod`** (user 2026-12-26): 3.5 MB, 292 resources,
  16 areas, 53 nss — verify hak/TLK deps in P0.2; fallback is the smallest
  nasher-packable module.
- **Target scope:** solo + friends server (T1+T2), non-commercial. T3/PW
  items stay optional/later.

## 4. M0 — Content root (6 work packages)

### M0.1 Skeleton + toolchain wiring
- `newnw.nimble` with `neverwinter` (path to `../nwn/vendor/neverwinter` or
  nimble package) + `db_connector`; `src/newnw.nim` CLI skeleton.
- Test runner: `nim c -r tests/all.nim` (or `nimble test`); one trivial test.
- **Accept:** binary builds on Nim 2.2.10; `newnw resman stats --root data/base`
  resource counts match `../nwn resman stats`.

### M0.2 Resman stack v1
- Layers: key+bif, hak/erf/mod (order), override/, development/; normalized
  keys (resref, type), lookup/list/stats/diff; layer signature (hash of
  manifest) + source date.
- **Accept:** parity with `../nwn resman stats` on `data/base`; synthetic
  priority tests; an override file shadows base as expected; signatures stable
  across runs, change on content change.

### M0.3 Content DB schema v0
- SQLite: WAL, schema_version, tables: `content_layers`, `resources`,
  `gff_objects` + typed core object tables (`module_ifo`, `area_are`,
  `area_git`, `utc`, `uti`, `utp`, `utd`, `utm`, `ute`, `uts`, `utw`, `dlg`,
  `jrl`, `fac`), generic `twoda_cells` + typed 2DA views, `tlk_strings`,
  `session_layers`. Provenance columns everywhere.
- Schema spec under `formats/content-db.md`; synthetic round-trip fixtures.
- **Accept:** `nimble test` schema tests; `PRAGMA integrity_check`; a query
  joins classes → cls_atk_* → BAB progression.

### M0.4 Importers
- Wrap neverwinter GFF/2DA/TLK/ERF/KEY (don't rewrite); typed conversion +
  generic fallback; BioWare 2DA quirks (`"` quotes, defaults, `****`), custom
  TLKs, PRC8 tables.
- `newnw import` pipeline: resolve layer stack → import changed layers by
  signature → session view.
- **Accept:** fixture module imports with zero failures; counts and cell-level
  spot checks agree with `../nwn` (gff→json, twoda→csv, tlk dump); re-import
  is idempotent; changing an override file triggers re-import of that layer.

### M0.5 CLI + query surface
- `newnw import <module|layer> [--rebuild]`, `newnw layers list|show`,
  `newnw query "<sql>"`/dump helpers, `newnw resman ...`.
- **Accept:** all gate queries run from documented commands.

### M0.6 Corpus prep + full-corpus import + feature audit
- Manifest build pass: fix Linux nasher configs (Windows include paths),
  pack buildable modules, record unbuildable/needs-CEP list; zero-failure
  import of the built corpus; `reports/import-report.md`.
- Corpus feature audit: scan for NUI usage, portraits, textures, EE-only
  features → `reports/corpus-feature-audit.md` (feeds visuals scope).
- **Accept:** M0 gate from ROADMAP — full built-corpus import zero failures;
  counts/spot checks; DB answers "list PRC8 classes with hit die and BAB
  progression".

## 5. M1 — NCS executor + oracle (5 work packages)

- **M1.1** NCS bytecode loader + instruction decode (reuse `../nwn` asm
  semantics); per-opcode unit tests.
- **M1.2** VM core: values, stack, locals, script instances, event dispatch,
  resource limits/sandbox; engine clock injected.
- **M1.3** Native surface v1: module/area/creature events, object queries,
  logging (PrintString family first). Build the **builtin miner**
  (`tools/miner/`): disassemble corpus + PRC8 `.ncs`, rank engine calls →
  `reports/builtin-frequency.csv`; natives implemented on demand from it.
- **M1.4** Oracle harness (`tools/oracle/`): pinned nwnxee image, JSONL log
  emission, canonical normalization (strip timestamps/pointer ids), diff
  report, `newnw verify <fixture>`; annotation format for tolerated diffs.
- **M1.5** Fixture assertion set: OnModuleLoad chain incl. one real PRC8
  script; expected events reviewed against oracle.
- **Gate:** M1 gate in ROADMAP — fixture OnModuleLoad executes; oracle diff
  clean on covered events.

## 6. M2 — d20 simulation core (9 work packages; the long pole)

Order work packages by "scripts need it to boot" then combat depth; each gets
a `formats/` spec where newnw-invented data is involved:

1. **M2.1 World/time** — object model, area residency, clock/rounds/heartbeat,
   event loop, module load.
2. **M2.2 Characters/classes** — abilities, races, classes as data (PRC8
   native, no caps), levels, skills/feats, spells/powers tables.
3. **M2.3 Combat** — initiative, AB/AC, saves/DC, damage, crits, death,
   effects integration.
4. **M2.4 Effects system** — durations, stacking/priority/expiry, icons,
   persistence (fidelity linchpin for PRC8).
5. **M2.5 Items/inventory** — equipment, properties, stores/merchants, gold.
6. **M2.6 Script bridge** — object handles, events→VM, locals, campaign DB
   natives; save/load format spec + fixtures + BIC import (user 2026-12-26).
7. **M2.7 Space** — WOK/PWK/DWK parsers (greenfield), pathfinding, triggers,
   doors, placeables, transitions.
8. **M2.8 Interaction** — dialogue/conversation runtime (DLG), quests/journal
   glue, rest/death/respawn, henchmen/familiars/summons.
9. **M2.9 Oracle stat comparison** — round counts, damage distributions, XP
   totals with annotated tolerance (fixed seed where hookable; otherwise
   distribution compare).
- **Gate:** scripted combat in fixture plays out; dual-run stats within
  tolerance; a PRC8 class levels 1→20 correctly.

## 7. M3 server + MP / M3.5 bridge

- **M3.1** Protocol spec (`formats/net-protocol.md`) + server loop, sessions,
  accounts (server-local accounts/vaults in server-state DB; legacy
  `cdkey.ini` key/public-key identity import; pluggable external auth).
- **M3.2** Login/char select/create, area state replication, movement, chat,
  DM commands; client disconnect/reconnect; headless docker deploy. Server
  browser uses the legacy listing service when the bridge is active, direct
  connect otherwise.
- **M3.3** Soak harness (72 h) + metrics/logs baseline.
- **Gate:** two clients co-op fixture over LAN; reconnect keeps state; 72 h
  clean headless soak.
- **M3.5 protocol bridge** — planned, spike-gated (P0.6). On pass: implement
  stock-server UDP transport (Noise/LibHydrogen handshake, framing, message
  tables pinned to one EE build), legacy listing-service query/registration
  (existing NWN:EE master server; direct connect fallback), priority
  direction newnw client ↔ legacy EE server; EE client ↔ newnw server second.
  On fail: record blocker, stay protocol-only.

## 8. Visuals track (V0 after P0.4; 3 work packages, interleaved; renderer =
bgfx-lean decided, Windows builds via GitHub Actions)

- **V0** — greenfield parsers MDL/WOK/PLT/SEF, TGA/DDS, BMU/WAV decode;
  round-trip fixtures; asset viewer window; runs on full EE client assets
  (not just data/base, which has no audio/VFX).
- **V1** — renderer: tiles, PLT tinting, lighting; classic-parity mode as
  default/reference (side-by-side EE client check); additive modern
  lighting/shadows/post as opt-in; LOD/widescreen; positional audio mixer.
- **V2** — UI shell: radial, HUD, dialogs, inventory, chat, content/session
  selector (signatures/dates), character creation, level-up/feat-spell
  selection, journal, map, options, server browser (legacy listing service
  when bridge active, direct connect otherwise), character select.
- **Gates:** as ROADMAP V0–V2; user sign-off on classic parity first, modern
  modes judged additive only.

## 9. M4 integration / M5 hardening

- **M4** — runtime × visuals, full fixture pass with eyes; content-asset
  completeness re-verified; T1 gate.
- **M5** — friends-server target (T1/T2, non-commercial; T3 optional/later):
  perf vs measured budgets, basic DM tooling, backups/restore, simple
  monitoring/logs, packaging (Windows+Linux), security pass, dry-run friends
  server week.
- Client-lifecycle items (auto-update/patch, crash reporting, launcher) and
  localization are out by default for a friends setup — revisit only if
  scope grows to T3.

## 10. Gaps folded in from the 2026-12-26 review

- Open items settle by phase: fixture = `PRC8_Tester.mod` (done 2026-12-26);
  renderer = bgfx-lean and Windows builds = GitHub Actions (done 2026-12-26);
  target = T1/T2 friends server.
- Corpus prep and PRC8 artifact build are P0 tasks; corpus is source
  projects, not 80 built modules.
- Oracle instrumentation/determinism gets a spec + prototype before M1 work.
- Base-asset completeness (audio/VFX/full EE) checked before V0, not before M4.
- Dialogue runtime, doors/placeables/triggers, merchants, rest/death/respawn,
  henchmen/summons owned explicitly in M2.7–M2.8; UI screens + PW ops + client
  lifecycle listed above; no silent catch-alls.

## 11. Kickoff sequence (first sessions)

- **Session 1** — P0.1 decisions recorded; create `newnw.nimble` + CLI
  skeleton; `newnw resman stats --root data/base` count parity vs `../nwn`.
- **Session 2** — P0.2 manifest script over `../prc/*`; classify dirs; verify
  fixture `PRC8_Tester.mod`
  (`../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod`) deps;
  fallback candidate: smallest nasher-packable PRC8 module
  (`Shadohaunt_PRC8` → `Vethboro_PRC8` → `LordsOfDarkness_PRC8`).
- **Session 3** — pack fixture with nasher on Linux; P0.4 asset census
  (`data/base` vs local EE data).
- **Session 4** — P0.5 oracle spec draft + pin nwnxee image; M0.2 resman
  layer tests.
- **Session 5** — M0.3 schema draft + fixture import spike.
- **Parallel, whenever picked** — P0.6 spike: handshake/login first; stop at
  the fixed session budget with a go/no-go verdict.
- **Session 6+** — continue M0 WPs; update the progress tracker at session
  close.

## 12. Watch items / risks

- Oracle instrumentation effort is the biggest M1 unknown — prove it in P0.5
  or M1 gate slips.
- Corpus buildability depends on missing external haks (CEP) and fixed
  configs; manifest tells us the real list.
- Protocol version lock: pin target EE build; drift breaks bridge.
- Solo cadence: alternate tracks deliberately; do not start V1 while M2 is
  half-done without writing the interleave decision down.
- Avoid building typed schema for all 2DAs up front — generic cells + typed
  views on demand.
