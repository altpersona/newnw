# TODO — newnw

Open items only. History: CHANGELOG.md. Gotchas: LESSONS.md. Architecture:
DEV_NOTES.md. Full plan-of-record: ROADMAP.md (workshop draft — see its §6
open decisions). Execution plan: ACTION_PLAN.md.

## Standing rules
- **Nothing on .22 without explicit named per-action approval.** Local docker
  only.
- Act autonomously on anything not strictly needing the user (prc9 rule,
  carried). Pause for: game-client actions, .22 work,
  destructive/irreversible ops.

## Done
- 2026-10-08: base game data extracted to `data/base/` and verified readable
  via `../nwn/bin/nwn resman grep`. Charter in DEV_NOTES.md.
- 2026-12-27: M0 complete — content pipeline, DB schema/importers, CLI/query
  surface, corpus manifest/build/import (63 modules, 0 errors), feature audit
  (`reports/import-report.md`, `reports/m0-gate-prc8.md`).
- 2026-12-28: M1 complete — NCS loader/VM, native surface v1 + builtin miner
  (`reports/builtin-frequency.csv`), oracle harness `newnw verify`, fixture
  assertions (`newnw fixture run`, covered event clean against oracle smoke).
- 2026-12-28: M2 complete — d20 sim core (world/time, characters/classes,
  combat, effects, items/inventory, script bridge + save/BIC, space/
  pathfinding, interaction, oracle stat comparison + dice probe dual-run).
- 2026-12-28: M3.1 + M3.2 complete — UDP control protocol v1, sessions,
  accounts/CD-key identity, world attach from vault (`newnw-character`
  docs), char create, chunked area replication + state deltas, movement/
  chat/DM intents, disconnect/resume preservation, headless Docker deploy.
- 2026-12-28: Oracle combat dual-run — `tests/fixtures/combat_probe/`
  fixture + `tools/oracle/combat_probe.sh` capture (nwnxee baseline:
  18 rounds, 281 hits, 1 kill/150 XP) compared against newnw `CombatStats`
  with annotated tolerances; GIT/template creature sheet + equipment
  loading; `GetTotalDamageDealt`/`GetDamageDealtByType` fixed to per-event
  semantics.
- 2026-12-28: P0.6 legacy protocol spike — mapped stock 8193.37.17 wire
  protocol (`formats/legacy-protocol.md`), verified LibHydrogen XX
  handshake + encrypted login + frame exchange against local stock server
  (`tools/legacy_spike/`, `reports/p0.6-legacy-protocol-spike.md`, verdict
  GO for scoped M3.5); legacy listing API queried (339 servers).
- 2026-12-28: M3.5 WP1 — stock 8193.37.17 CNWMessage codec
  (`src/newnw/legacy_cnw.nim`) + login/char-list/enter/move/chat/dialog
  message builders and parsers (`src/newnw/legacy_msg.nim`), pinned from
  the unstripped binaries; `tests/legacy_tests.nim` (23 tests; 243/243).

## Open work packages
- [x] **M2.1 World/time foundation**: world object model, area residency,
  clock/rounds/heartbeat, event loop; engine clock injected into VM; tests.
- [x] **M2.2 Characters/classes**: abilities, races, classes as data (PRC8
  native, no caps), levels, skills/feats, spells/powers.
- [x] **M2.3 Combat**: initiative, AB/AC, saves/DC, damage, crits, death,
  effects integration.
- [x] **M2.4 Effects system**: duration, stacking/priority/expiry, icons,
  persistence (fidelity linchpin for PRC8) — `formats/effects.md`;
  templates/applied instances, sim-time expiry + regeneration ticks,
  subtype priority stacking, linked groups, rest/dispel subtype helpers,
  effecticons.2da resolution, derived stat/immunity/mitigation/temp-HP
  aggregates, instant damage/heal/death/resurrection/visual events.
- [x] **M2.5 Items/inventory**: equipment, properties, stores/merchants,
  gold — `formats/items.md`; item sheets, inventory/equipment slots,
  `baseitems.2da` validation, `.uti` templates (`CreateItemOnObject`),
  six-field item properties with `ENGINE_STRUCTURE_4` VM values,
  constructors/queries/Add/Remove/Tag, temporary expiry on the event loop,
  equipment aggregates into combat/rules, `.utm` pricing + buy/sell
  transfers, gold/weight/value/stack/charge/flag natives.
  Deferred (revisit when scripts need them): `.utm` StoreList stock import,
  on-hit/CastSpell/regeneration item-property effects, vs-race/alignment
  property scoring, item container weight reduction.
- [x] **M2.6 Script bridge**: object handles (existing raw-handle model),
  events→VM (user-defined events, SignalEvent, event-script slots, running
  event), locals (all types incl. location/JSON + deletes), locations/
  positions, campaign DB natives on SQLite (`campaign.nim`), versioned JSON
  save/load (`save.nim`, fixtures), BIC GFF import + CLI `newnw bic import`
  — `formats/save.md`, `formats/world.md`. Deferred: Store/RetrieveCampaign
  Object (EE arity unconfirmed), BIC spellbook/quickslots/appearance/
  faction/per-level history, area enter/exit + spawn event hooks.
- [x] **M2.7 Space**: ASCII WOK/PWK/DWK parsers, tileset `.set` + area
  walkmesh composition, A* pathfinding/LOS, GIT object loading (triggers,
  doors, placeables, waypoints, creatures), movement, triggers/area
  enter-exit hooks, doors/locks/keys, placeables, transitions, area/nearest/
  start-location natives — `formats/space.md`. Deferred: binary `BMC `
  walkmesh reader, PWK/DWK obstacle volumes in pathfinding, `ActionRandomWalk`,
  door bash/knock/lockpick + timed animation, trigger Z bounds, static GIC
  placeables, creature OnSpawn at module load, full `.utc` character data.
- [x] **M2.8 Interaction**: dialogue runtime (DLG: conditions/actions,
  reply selection via `World.chooseReply`, pause/resume, journal hooks, end
  scripts), journal (JRL `module.jrl`, `Add/RemoveJournalQuestEntry`,
  `GetJournalQuestExperience`, final-entry XP once), rest (`ActionRest` 6 s
  schedule, `ForceRest`, `Mod_OnPlrRest`), death/respawn (unified
  `handleCreatureDeath`, `Mod_OnPlrDying`/`Mod_OnPlrDeath`/`Mod_OnPlrRespawn`,
  `respawnPC`), henchmen/familiars/summons (`Summon*` templates from master
  locals `newnw_animal_companion`/`newnw_familiar`, replace same kind,
  follow at 2 m), followers (`ActionForceFollowObject`), plot flags —
  `formats/interact.md`. Deferred: action params execution, party model
  (party flags apply to all PCs), familiar possession/name natives,
  `ActionWait`/`ClearAllActions`, summon effects from `EffectSummonCreature`,
  associate cleanup on master death/destroy, dialogue skill/class checks
  beyond script conditions.
- [x] **M2.9 Oracle stat comparison**: `src/newnw/stats.nim` combat stats
  accumulator wired into `World` (rounds, attacks/hits/misses/crits, kills,
  applied-damage samples + by-type totals, per-round damage, XP deltas from
  GiveXPToCreature/SetXP/journal), `newnw-stats-v1` JSON, distribution
  summaries, annotated-tolerance JSONL comparison and `newnw stats compare`
  CLI; dice-probe dual-run (`tests/fixtures/stats_probe.ncs` run in newnw VM
  and captured from nwnxee via `tools/oracle/stats_probe.sh` →
  `tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl` +
  `stats_annotations.jsonl`); scripted combat fixture (ActionAttack/
  OnDamaged/OnDeath scripts, deterministic per-seed stats/XP); PRC8
  Archivist (class 190) levels 1→20 checked against BAB/saves/HP/skills/
  feats/spell 2DA rows — `formats/oracle-log.md`. Deferred: oracle combat
  module for engine round-count/XP dual-run (see open item below); engine
  kill-XP formula (xpTotal currently tracks script/journal awards).
- [x] **M3.1 Protocol + server loop/sessions + accounts**: newnw UDP control
  protocol v1 (`formats/net-protocol.md`, `protocol.nim`), session state
  machine + poll loop (`server.nim`), server-state SQLite accounts/vaults/
  identities/key bans + pluggable auth (`accounts.nim`), legacy `cdkey.ini`
  parser + CDUtil key scheme (`cdkey.nim`, `formats/accounts.md`), CLI
  `account`/`cdkey`/`server`; tests `cdkey_tests`, `accounts_tests`,
  `server_tests`. Deferred: payload fragmentation, transport crypto,
  world attach/area replication (M3.2), `GetPCPublicCDKey`.
- [x] **M3.2 Login/char select/create + world replication**:
  `worldserver.nim` `GameServer` attaches in-world sessions to `World`;
  `save.nim` `newnw-character` vault docs (`saveCharacter`/`importCharacter`,
  handle remap, walkmesh-snapped placement); protocol kinds 14–22 (`move`,
  `state`, `chat`/`chatMsg`, `dm`/`dmResult`, `area`, `createChar`/
  `charCreated`); chunked area snapshots/deltas under the payload cap;
  `moveRequest` walkmesh pathing; same-area chat + forwarded script logs;
  DM commands `where`/`goto`/`spawn`/`announce`/`heal` (dm/admin);
  rules-driven level-1 char create into vault; `bye` saves+removes, idle
  timeout keeps the PC for the resume window, auth resume carries binding,
  `selectChar` reattaches or re-imports; native 369 `GetPCPublicCDKey`;
  CLI `server` `--root/--hak/--module-file/--user-dir/--speed` +
  `pollWorldOnce`; root `Dockerfile`/`docker-compose.yml`/entrypoint
  (named `nwn-vendor` build context; build + container smoke verified) —
  `formats/net-protocol.md`, `formats/accounts.md`, `formats/cli.md`;
  `tests/worldserver_tests.nim` (12). Deferred: client inventory/equipment/
  dialogue/use/trigger intents, module OnClientEnter/PC spawn hooks, visual
  event/dialogue replication, generic payload fragmentation, transport
  crypto/rate limiting, `GetPCPlayerName`/`GetPCIPAddress`, periodic live PC
  saves.
- [x] **M3.3 Soak harness + metrics/logs baseline**: headless soak driver
  `newnw soak` (co-op phase + repeated connect/enter/move/chat/bye cycles,
  abrupt-drop reconnect-resume, area snapshot checks), structured server
  metrics JSONL + event logs (`--metrics-file`, `--metrics-interval`,
  `--log-file`, `--log-json`, SIGINT/SIGTERM flush, `rssKb` gauge), wrapper
  `tools/soak/run_soak.sh`, baseline report `reports/soak-baseline.md`
  (30 s local loopback, PRC8_Tester, 71 cycles, 0 errors/timeouts, flat
  RSS), `tests/soak_tests.nim` (5); 217/217 tests.
- [x] **M3.5 WP1 Legacy CNWMessage codec + message builders** (2026-12-28,
  session #18): `src/newnw/legacy_cnw.nim` (two-stream codec, widths 1..64,
  signed/unsigned, floats, strings/resref/bytes/SHA1, empty 3-byte tags,
  bounds-checked reader) and `src/newnw/legacy_msg.nim` (login, char-list
  requests, module/area/play-module enter, walk-to-waypoint/drive-control,
  chat variants + server chat talk, dialog reply; matching parsers),
  disassembly-verified layouts in `formats/legacy-protocol.md`; 23 tests in
  `tests/legacy_tests.nim`; 243/243 tests. Deferred: frame
  reassembly/compression, BNCS auth blob, CExoLocString/char-list response,
  server dialog entry/replies.
- [x] **M3.5 WP2 Transport frame/crypto + BNCS auth** (2026-12-28,
  session #19): vendored LibHydrogen 471b749 (`vendor/libhydrogen/`);
  `legacy_crypto.nim` (KX XX handshake, `0x49`+conn-id secretbox
  envelope, `pisd` zero-key platform identifier, BNCS/BNCR/BNVS/BNVR
  builders/parsers); `legacy_frame.nim` (12-byte header, raw-CRC16 low16,
  ACK frames, 948-byte fragmentation/reassembly, zlib 4-byte-LE-length
  compression); `legacy_client.nim` (UDP handshake/login/framed
  send+pump with ACK); `tests/legacy_transport_tests.nim` (10 tests;
  253/253). Live probe `tools/legacy_spike/legacy_probe.nim` verified
  against stock 8193.37.17 docker: login ok build=8193 rev=37
  postfix=17, char-list response frame received/decoded. Deferred:
  char-list response CExoLocString parsing, select/enter/area snapshot
  (multi-frame responses), dialog/UI-config/input live handlers.
- [x] **M3.5 WP3 In-world message handlers** (2026-12-29, session #20):
  `legacy_cnw` CExoLocString (inline + strref forms); `legacy_msg`
  char-list response (locstrings, resref, portrait id/resref, class pairs),
  `parseAreaClientArea` (token, x/y/z/facing, area id/resref/name),
  `inputDialog`, `parseDialogEntry`, `parseDialogReplies`; `legacy_frame`
  batched datagrams (multiple 12-byte slots per datagram) and
  persistent-vs-fresh deflate streams; `legacy_client`
  `requestCharacterList`, `enterModule` (select → waypoint response →
  Module_Loaded → Area_ClientArea parse → Area_Loaded + RunModule) and
  BNVR build/rev version guard (pinned 8193/37/17). Live probe
  `tools/legacy_spike/legacy_probe.nim` PASS against stock
  `nwnxee/unified:build8193.37.17` (PRC8_Tester, fresh vault with delldavis):
  entered area001, chat echo, shopkeeper dialog entry + 2 replies, reply
  0 accepted (store-open feedback), DriveControl movement (72,8 → 74,8).
  9 new tests (`tests/legacy_tests.nim`, `tests/legacy_transport_tests.nim`);
  262/262. Deferred: full Area_ClientArea tile/object payload decode,
  full GameObjUpdate command-stream parser, Tile/lighting/UI-config
  handlers, EE client ↔ newnw server direction, relay/sign_pk.
- [x] **M3.5 WP4 Area payload decode + auxiliary handlers** (2026-12-29,
  session #22): `legacy_msg.parseAreaClientArea` decodes the complete
  8193.37.17 `PackAreaIntoMessage` payload — environment/lighting/fog/
  audio fields, ambient music block, module time, tileset block + extra
  nodes, full tile grid (Tile_ID/orientation/height/flags, conditional
  main/source light + anim-loop bytes), area object list, map pins,
  sound objects, placeable light lists, trailing words. Added
  `guiEventDisable`/`parseGuiEventDisable` (0x35/0x02) and
  `deviceEcho`/`parseDeviceEcho` (0x36/0x02 request, 0x36/0x03 response).
  `legacy_probe` validates the decoded area grid (tno01 8x8, 64 tiles,
  first Tile_ID 63 matching ARE) and device echo frames; live PASS
  against stock 8193.37.17 (PRC8_Tester). +3 tests (`tests/legacy_tests.nim`);
  docs `formats/legacy-protocol.md` WP4. Deferred: full GameObjUpdate
  0x05/0x01 command stream (A/P/U/I/D), tile-change/lighting event
  handlers, EE client ↔ newnw server direction, relay/sign_pk.
- [ ] **M3.5 WP5 GameObjUpdate command-stream decode** (started
  2026-12-29, session #25):
  **Current (0.32.23, segment #76):** second client unblocked on
  paper — minted key passes the local CRC + duplicate check
  (scratch/cdkey_b.ini); DM logins (ConnectTypeGamemaster) skip
  master key-auth and need dm-password non-empty ("x" set). ALL
  legacy-wp5 boots since 2027-01-02 08:15 EST stall at LoadModule
  (2da cache → silence, ~0% CPU) — suspect master-side throttle of
  our IP/key; attempt ONE spaced boot per segment (container now on
  port 5123). On the first healthy boot: cast_bait4 for cast bodies
  (anims 15–20/0x3d) + the 0.32.3 flag blocks. Details:
  DEV_NOTES handoff #76. Decode
  0x05/0x01 commands — `A` create (per object type: creature 5, item 6,
  door 10, trigger 7, placeable 9, AOE 11; creature = 6 floats + WORD +
  ObjectVisualTransformData), `P` appearance update, `U` update (flag
  word: 0x1 quantized position, 0x2 orientation, 0x4 animation,
  0x20/0x40/0x100/0x800/0x1000/0x2000/etc., creature vs item paths),
  `D` destroy, `I` player update; live-verify against captured
  0x05/0x01 commands — `A` create (per object type: creature 5, item 6,
  door 10, trigger 7, placeable 9, AOE 11; creature = 6 floats + WORD +
  ObjectVisualTransformData), `P` appearance update, `U` update (flag
  word: 0x1 quantized position, 0x2 orientation, 0x4 animation,
  0x20/0x40/0x100/0x800/0x1000/0x2000/etc., creature vs item paths),
  `D` destroy, `I` player update; live-verify against captured
  enter-area stream. `formats/legacy-protocol.md` WP4 has the initial
  captured flag/byte notes and WP3's probe scanner.
  **Done (0.31.3):** `parseGameObjUpdate`
  (`src/newnw/legacy_objupdate.nim`) — framing for A/P/U/D/I; creature
  create incl. the visual-transform record; appearance names (mask
  0x400); update flags 0x1 position, 0x2 orientation, 0x4 animation,
  0x8000 (3 BOOLs); player update flags 0x1; unknown layouts stop with
  a reason. `cap_6`/`cap_7` decode exactly. **Done (0.31.4):** every
  creature `P` block of the captured mask-0xFFFF frame, in emission order
  (0x1 WORD; 0x2/0x4/0x8/0x10/0x20/0x40/0x4000 BYTE; 0x80 WORD;
  0x800/0x1000 DWORD; 0x100 `BYTE n` + models (n ≤ 9:
  n × (part, model WORD); n > 9: 19 × model WORD — corrected in
  0.31.5); 0x2000 WORD +
  INT; 0x200 `BYTE n` + n entries 'D'/'U' (id, slot flags[, BYTE,
  visual-transform record]) and, since 0.31.5, 'A'). The harness
  `tools/legacy_spike/objupdate/` runs nested writers (`emu.py`),
  `order.py` gives emission order, and `capdec.py` decodes per flag bit
  (`LIST=U:5:0x7` lists a bit's block variants, `D=1` prints decoded
  fields).
  **Done (0.31.5):** the 'A' item record — `cap_0` parses in Nim up
  to the next command: base item, a body keyed by the base item's
  `ModelType`, visual-transform record, then the active item state.
  `parseGameObjUpdate` takes a base → `ModelType` table; only armor
  (16) is built in, verified on the live frame. The equipment block
  was corrected and appearance bit 0x8000 accepted as empty.
  **Done (0.31.6):** the own PC's `U` 0x3967 — `cap_0` (create + full
  appearance + update) parses byte- and bit-exact. Creature update
  flags 0x20 portrait, 0x40 (wraps the animation tail), 0x100 rates,
  0x800 damage level, 0x1000 class sheet (class extras from a table;
  only class 0 on live bytes), 0x2000; the animation tail is a path
  (`BYTE`, `WORD` count, flag + float, count × (x, y)). Flag 0x8000 is
  read before 0x800/0x1000/0x2000.
  **Done (0.31.7):** `U` 0x400 four `SHORT`s (hit points), 0x10000
  name (`BOOL`, two `CExoLocString` or one `CExoString`), 0x4000
  party status (five `BOOL`s, an id + two names when the fifth is
  set, two `BOOL`s); `cap_2`'s own-PC `U` 0x4400 parses on live
  bytes. 0x10000 is not on live bytes yet.
  **Done (0.31.8):** the destroy command's trailing `BOOL` and player
  update flag 0x2000 (the visibility list: dropped ids, then added
  nodes with three flags each — the added nodes not on live bytes).
  `cap_5` parses whole.
  **Done (0.31.9):** every remaining player-update `I` block (0x2, 0x8,
  0x8000, 0x80, 0x10, 0x20, 0x40, 0x400, 0x4, 0x200, 0x100, 0x800,
  0x4000; 0x1000 has no block — first-update constant). Blocks emit in
  the writer's order, not by bit number. `cap_2`'s `I` 0xD5FF and
  `cap_3`'s `I` 0x2A00 decode exact; whole `cap_2` stops at the `G` GUI
  panel command, `cap_3` at the creature `U` 0x8. Flag 0x1's level-up
  tail is known but not decoded (not on live bytes).
  **Done (0.32.1):** the creature `U` 0x8 looping-visual-effect diff
  body (session #38's work, adopted after its context-ceiling kill):
  per effect an op letter (`A`/`D`), the effect id, a beam target id +
  type byte when the id is a `visualeffects.2da` Type B/P row
  (`KnownBeamVfx`), then the full `ObjectVisualTransformData` (identity
  BOOL, per entry ten float/int sub-blocks, short form stops after two
  ints). The captured automap frame now decodes whole (2 commands,
  complete).
  **Done (0.32.2):** the `G` GUI-panel command (0x47) with the `Q`
  quickbar panel (session #39's work, adopted after its context-ceiling
  kill; its hand-pasted cap_2 hex was corrupt — regenerated from
  `cap_2.bin`): changed-button count (bound 36), then per button slot,
  object type, item id, the raw +0x50 low byte, and the item's
  remaining active-property uses. Class 19 joined `KnownClassLayouts`
  (sheet entry ends at the level byte). The whole cap_2 frame now
  decodes `complete` (6 commands). Other panel ids stop with a reason.
  **Done (0.32.3):** creature `U` flags 0x10, 0x200, 0x20000, 0x40000,
  0x80000, 0x100000, 0x200000, 0x400000, 0x800000, 0x1000000 (session
  #41's transcription from the stock reader 5c8270, adopted; its
  animation-tail reorder was dropped — two capture-verified tests pin
  the tail right after the animation head). Every flag bit up to
  0x1000000 is now decoded; unknown bits start at 0x2000000. All 8
  captures decode whole. Note: handoff #40's "cap_3's remaining body"
  pointer was stale — cap_3 is the already-tested capAutoMapWhole, and
  no capture carries the new flags, so those decodes are pinned by a
  synthetic round-trip test, not wire-verified.
  **Done (0.32.4):** the animation bodies after the animation word
  (session #43's transcription from the stock writer
  WriteGameObjUpdate_UpdateObject 0x5c7510, adopted after its
  context-ceiling kill): animation 9 sends the combat round's trailing
  same-type attacks (2-bit count, bound `MaxAnimAttacks` 3; per
  attack target id, three raw WORDs, a bit, a WORD, 9-bit damage,
  two BOOLs, a bit); animations 15–20/0x3d send the spell cast (spell
  id +0x210, caster id +0x810, spell-level-feat BOOL; 17–20/0x3d add
  the cast target — kind byte 1 = object id, 2 = three floats, then
  DWORD +0x218). No capture carries these animations; pinned by
  synthetic round-trip tests (a bare head leaves the 1-byte bit
  buffer, so animation 9's count lands a field before the attack
  entries truncate, the cast bodies truncate at the first DWORD).
  **Done (0.32.5):** wire verification from 118 live frames (session
  #45's `cap_live.nim` login-and-sweep against the stock server,
  adopted): animation 9's per-attack nibbles +0x78/+0x56 are 4-bit
  WriteBYTE(v, 4) sites, not BOOLs — the 1-bit reads left 6 trailing
  bits unconsumed (old decode on caplive_79: "bit buffer not consumed
  exactly: 6 bits left"; caplive_81: body overflow, wrong damage/bool
  values after the site); with 4-bit reads both frames decode whole
  and 111/118 frames parse complete. The animation tail's count
  overrun (caplive_99 carries count 16640) now reads the movement
  flag + speed float before stopping — the point payload is sized by
  server path state, unknowable to a passive observer. Frames kept:
  `Saved/legacy-wp5/caplive_*.bin` (79/81 anim 9; 99 tail overrun;
  14 item ModelType 47 gap; 62 create object type 10 gap).
  **Done (0.32.6):** adopted #47's uncommitted decodes and wire-verified
  them on the preserved frames: the `A` door body (type 10 — state
  dword + optional second, transform, +0x510 name variant, faction
  mismatch, +0xd8 word, three object bools, transition bool which ends
  the body), `item.byte45a` on ModelType 2 records with base item 47
  as ModelType 2, and class 14 as a bare class layout. The five
  item-47 frames (caplive_14) and the door frame (caplive_62) parse
  through the new bodies to the exact next-command boundary — 116/118
  frames whole, up from 111/118. Also fixed two index typos in 0.32.5's
  tests (that suite never ran green: stale-binary verification).
  **Done (0.32.7):** landed #53's uncommitted door-`U` work (killed at
  the context ceiling): the door header check is skipped (live doors
  header updates 0xFFFFFFF7-style, bits exceeding the emitted blocks),
  doors share the orientation-lock bool + target with creatures, and
  the creature-only blocks are gated on creature. caplive_62's door
  update decodes nine fields (position 15.32/60.0/~9.0, facing 89.9,
  lock 1 → target 0) then stops where the body diverges from the
  creature-shaped transform block; still 116/118 whole.
  **Done (0.32.8):** adopted #58's uncommitted reversal of the 0.32.7
  lock decode — the 0x2 orientation-lock block is creature-only (doors
  never send it; 5c76cf writes it only when the lock-link getter
  returns non-null); the bytes after facing are the transform's count
  fields. The door update now decodes every block to the writer's
  door-walk end (5c7e01 returns for non-creatures): transform 0/0,
  entries 0, portrait 558, +0x24c block (−1.0f sentinels), resref
  lists, anim head (1.0f, 22), transition bool 1, the 0x80000 block
  (clear BOOL + strRef dword — NOT the CExoString the writer's custom
  paths suggest; revisit with a custom-named capture) and movement bool
  0 — decoded=true. The frame's tail is 21 destroy commands (18 type-6
  + 3 type-9 objects torn down by the area transition, each with a
  "gone" bit: 4 gone, 17 other-area); six trailing bit-buffer bits
  stay unexplained and pin the stop reason. Still 116/118 frames
  whole.
  **Done (0.32.9):** two live bait runs (session #60,
  `Saved/legacy-wp5/cast_bait{,2}.nim`) hunting combat/spell frames —
  the module's casters never fired (goblin cleric-3s are the only
  spell source; every encounter/static hostile is spent or dead and
  the PC delldavis is a level-1 barbarian with no spells), but the
  frames still landed three wire fixes: class 20 (commoner) is bare in
  the class sheet — the bait enter frames decode whole with it in
  `KnownClassLayouts`; the standalone `A` item create (type 6) decodes
  (same body as the P-slot 'A': AddItemAppearance + AddActiveItem-
  Properties, nothing between the id and the appearance) with active
  props in the writer's four-field shape (WORD +0x0/+0x2/+0x6, BYTE
  +0x9) — five bytes per prop was the old wrong shape; ModelType
  table extended (46/199 → 2, 19/24/52 → 0, from baseitems.2da col 8
  — the header column list is shifted, row column 8 is ModelType).
  Two live frames pinned as tests (capCast1Enter complete; capCast3
  item body + the follow-up `U` complement header 0xFFFFFFF0 stop).
  Suite 328 OK exit 0.
  **Done (0.32.10):** the item `U` complement header decodes — the writer
  is `WriteGameObjUpdate_UpdateObject` 5c7510's non-creature walk (returns
  for non-creatures at 5c7b1a; the earlier UpdateLastUpdateObject 5cab40
  lead was the cache updater, not the wire writer). Items join doors in
  the header carve-out; the 0x80000 name block for items is clear BOOL +
  custom-name CExoString (5c8f8f); items send no movement block (the
  *0x78 transition-link gate is null on the live frames); ModelType 36/75
  = 0. The first item create+update pair (capCast3, "Rod of Change")
  decodes byte-exact to the next command; the second create (base 75,
  custom name) decodes whole. The frame pins at the second `U`: its raw
  prefix fits the facing path but the parser's vector bit reads set — a
  one-bit writer variance inside the MT-0/custom-name create shifts the
  bit stream from the second update on (the transform guard trips on the
  portrait bytes). Pinned in the live-frame test.
  **Done (0.32.11):** the variance was never in the create — the item
  `U`'s flag10 block is FIVE BOOLs (items take the writer's 5c8886
  reputation walk, live-area sub-variant 5ca14b: faction mismatch, +0x464,
  +0x41c, +0x420, +0x484), not the single 5c7d40 BOOL doors and creatures
  send. With five the frame's bit ledger closes and the flush total lands
  exactly on the message's 8 pending bytes; the second item `U` (0x231)
  decodes whole and a THIRD item create+update appears (base 36, id 0x22e;
  its `A` stops at the name read — the dword at the CExoString length
  position is 0x1630a, unconfirmed tlk-strRef shape or a cut fragment).
  Both item 0x80000 name variants are wire-verified in one frame
  (localized item: set BOOL + locstring; custom-named item: clear BOOL +
  CExoString 5c8f8f). Pinned in the live-frame test.
  **Done (0.32.12):** the 0x1630a name shape resolved — the third create's
  localized name is the writer's *0xa0-null path (5c9eb3): a BARE tlk
  strRef dword (90890) with no hasStrRef bit, against the full
  WriteCExoLocStringServer 543bb0 form (live-verified in the same frame:
  "Rod of Change" text; armor create strRef 12902). Wire-ambiguous, so
  the parser reads a speculative bit + dword and a "length" outrunning
  the remaining body decides for the bare form (a bare form behind a set
  flag358 bit is indistinguishable from the full form — the full form
  wins there). The bit ledger closes only with the bare form: the third
  create decodes whole (26 fields: strRef 90890, flag358 0, cost 90251,
  dword44c 1, no props, literal 255) and the third `U` walks to its own
  flag10, stopping at the 0x80000 BOOL bit — the fragment cut the
  message's bit-buffer bytes; the name strRef 90890 is the body's last
  dword (bare vs clear-BOOL+DWORD not decidable here). The item 0x80000
  clear branch discriminates custom name vs bare strRef by the same
  length test (synthetic-pinned both ways). Reader gained mark/restore
  stream snapshots. Suite 330 OK exit 0.
  **Done (0.32.13):** the client attack input is implemented —
  `inputAttack` (minor 0x02: one OBJECTIDServer; the server runs
  `AddAttackActions(target, 0, 1, 0)`) and `inputUseTalentOnObject`
  (minor 0x23: DWORD spell id, BYTE, BYTE, FLOAT ×3), round-trip
  parsers + tests.
  **Done (0.32.14):** attack input **wire-verified** (segment #65): a
  `docker restart legacy-wp5` re-armed the encounters and the combat
  runs landed live bytes — 0x221 takes `damageLevel=5`, turns, flips
  hostile after `inputAttack`; creature orientation **vector branch**
  live (cbt_103: unit vector + lock pair onto its target);
  **animation 9's combat-round attack body live** (attackCount 1, swing
  anim 14, damage 0); non-creature orientation proven BOOL + facing
  always (atk_1 item 0x22D) — the parser's orientation split is by
  type now; the item flag10 reputation walk has a **six-BOOL
  sub-variant** (writer gate on object +0x470, uobj_abs 5c88f5; the
  parser retries a gapped frame with the other variant); class 26
  (vermin) and base 22 (dagger) joined the tables from live frames.
  Suite 337 OK exit 0. **Done (0.32.15, session #67):** the creature `U`
  block order — the 0x4 block is *split*: its head (float + anim word +
  body) writes before the 0x8 looping-vfx block (writer 5c8790 exits to
  the 0x8 test at 5c77e5), its tail (sentinel byte + path count +
  points) is emitted by the creature-only section (5c8270, gated on the
  saved flags&0x4) only after 0x8/0x10/0x80000, ahead of the movement
  block; non-creatures never get the tail. cbt_47 (flags 0xF) decodes
  whole now and is test-pinned; the bait corpus sweeps 200/215 frames
  whole (suite 336 OK exit 0).
  **Done (0.32.16, session #68):** the "GUI panel 0x72" was a
  misalignment symptom — the 'G' sat inside "Grand Rejuvenation Stone"
  because the item `U`'s flag10 walk is **per-object** (writer 5c8889
  branches on the *0x38 getter: null → five-BOOL 5c9793, non-null →
  six-BOOL 5c8886); the global five-or-six retry became a **per-site
  mask search**, placeables join the speculation, and both type-9
  shapes decode: the **placeable create body** (5cbf20 + 5a25e0) and
  the placeable `U` (header carve-out, custom portrait resref, no
  movement block). Corpus 203/215 whole (cbt_14/125, cast_9 newly
  complete; cbt_14 pinned as a whole-frame test).
  **Done (0.32.17, session #69):** two repair dimensions from the
  cbt_1 tail analysis — **f80000 partner shapes** (set/clear share
  the dword bytes, differing 1–2 bits; `f8FlipMask` flips a site to
  its partner; placeable-create name sites join) and a
  **movement-block force** (`mvMask`: cbt_1's last placeable `U`
  carries the *0x78-gated block — 6 bytes + the frame's final ledger
  bit). The tail is byte-pinned (create strRef 68947 + U + create
  "Combat Dummy" + U + movement, ending on bitHeader=1), but the
  ledger needs the prefix 15 bits lighter while byte-preserving shape
  changes cap at −9: ~6 bits of the U field shapes are still
  miscounted (ranged pos/orient widths, portrait resref, extra
  movement blocks are the candidates). Corpus stays 203/215 (cbt_1 ==
  atk_1, cbt_0 == atk_0 by md5).
  **Done (0.32.18, session #70, docs by #71):** the recount closed —
  a field-by-field re-walk of `WriteGameObjUpdate_UpdateObject` pinned
  every writer shape. **flag10 gains a ZERO shape** (the five-BOOL
  walk opens on the *0xa0 getter; null → the writer emits nothing,
  5c9793 — flag10 is 2 bits per site: five/six/zero, the missing
  −5/−6 bits). **f80000 shapes corrected** (the 0.32.17 "bare no-BOOL
  dword" has no writer counterpart — 5c9eb3/5ca384 both write
  BOOL(0)+CExoString; the only no-BOOL path is *0xa0+*0x78+*0x38 all
  null → writes nothing, 5c992c — 2 bits per site: base/partner/none).
  **Movement truth** (0x40 branches on *0x78 for every type: null →
  nothing, non-null → one BOOL +0x460 and non-creatures done; the
  full path-state block is creature-only 5c8a6e — mv force selects
  the single BOOL). The **stream terminator is `W`
  WriteGameObjUpdate_WorkRemaining** (5a4dc0: 'W' + two raw counter
  bytes; cbt_1's tail ends `W 0e 0e`, decoded as `LWorkRemaining`).
  Writer constants pinned (pos ±100/16-bit, z −20..320/18-bit, yaw
  10.0/12-bit, head 1.0/32-bit, vector ±2.0/16-bit, orientation
  branch |z|<0.01 value-based; strRef form BOOL + 1-bit + dword;
  OBJECTID 4 raw bytes; header "used" semantics). Search rebuilt as
  shallow (1–2 site) + improvement-gated deep (3–5 site, 40k-trial
  cap) six/zero tiers; truncated frames enter the search; **cbt_1/
  atk_1 decode whole (25 commands; zero sites 0/8/9, six sites 1/2,
  `W 0e 0e` terminator, portrait id 397) — corpus 207/215 whole.**
  Suite 343 OK exit 0.
  **Done (0.32.19, session #71):** the item-create **bare name**
  becomes the third wire-invisible repair dimension — the writer's
  *0xa0-null name path (AddActiveItemPropertiesToMessage 5a27c0,
  bait-verified 0.32.12) sends NO name bits at all, the strRef dword
  raw; the reader's huge-dword heuristic became an explicit per-site
  create shape (`cnMask`), searched bare-name edits 1–2 sites deep ×
  f80000 masks × the flag10 sweep, improvement-gated with per-tier
  site recounts. cast_2/3/4/5/8/cast3 close — **corpus 213/215**
  (suite 346 OK exit 0); cast_4 pinned whole (all three name shapes
  in one frame: inline localized, custom CExoString, bare strRef
  40088), cast_8 pinned whole (a bare-create pair × an f80000 pair ×
  a flag10 single — the reachability fix: every f80000 depth runs
  under every create mask); the capCast3Item bait fragment decodes
  WHOLE — its third `U` takes the flag10 ZERO body and the bare
  strRef dword, answering 0.32.12's open question.
  **Done (0.32.20):** **corpus 215/215** (suite 348 OK exit 0) —
  the doors frame closes. The 0x43 stop was the first byte of the
  stone's inline custom name: item U 0x22B's writer body carries the
  name re-sent through the f80000 path (dword 25 + text), 25 bytes
  past the reader's cut. The frame's bytes close only under four
  flag10 zero sites AND the f80000 partner pair together — beyond
  every ladder tier (deep flag10 runs only under zero masks), so
  `parseGameObjUpdate` gains a trial-capped **joint tail** (deep
  flag10 1..5 sites × f80000 pairs, create names pinned to the
  winner's choice); cbt_0/atk_0 close at 27 commands (~3.7 s per
  frame, paid only when the ladder cannot close). `ObjUpdate` now
  records the winning run's shape masks (winF10/winF8/winCn/winMv).
  **Done (0.32.21):** the doors' own two-BOOL flag10 path (5c9427/
  5c9757) modeled — per-site shapes 0=one BOOL, 1=two (the +0x3d4!=0
  walk), 2=none (null *0x88 transition getter) — and wire-verified on
  caplive_62 (the only live frame with real door U flag10 sites;
  cbt_0/atk_0 carry no door objects): byte map unchanged, residue
  6 → 5, later fields read identically. The joint tail's flag10 site
  count now includes doors (mask/site alignment).
  **Done (0.32.22):** talent input live — the 0x23 writer was wrong
  twice (RE of case 0x23, 6655b0): the DWORD is a spells.2da row
  gated on CNWSpellArray::GetSpell (null → silent exit), and BYTE
  flags bit0/bit1 gate the OBJECTIDServer target and the x/y/z
  floats (leftover bytes fail the underflow check — the old
  unconditional-floats writer was rejected on every send). Rewritten
  as inputUseTalentOnObject/inputUseTalentAtLocation; live
  differential: valid id queues the action (movement-block update,
  same as inputAttack), invalid id streams nothing. Cast execution
  wire-pending (needs a caster PC).
  **Done (S74, 0.32.22, scratch-only): the caster-PC lever is mapped
  and one runnable caster exists.** Built `Saved/legacy-wp5/
  bic_make_casty.nim` (clone of delldavis.bic mutated into a human
  sorcerer-1; bisect steps) and walked the EE login validator
  (CNWSPlayer::ValidateCharacter 5970c0) to pass its gates:
  skills must be class-legal at level-1 rank caps (skills.2da row 0
  is AnimalEmpathy, Concentration is row 1), HP/level-history must
  match the class die (LvlStatHitDie), and the spellbook gates:
  KnownList%d entries read as ReadFieldWORD("Spell") → AddKnownSpell;
  cantrips-only passes, but ANY level-1 known fails with "learned an
  illegal number of spells" (validator allowance path 0x10c16; a
  played PRC wizard-11 fails too, 0x10bc9 — the PRC-module 2da set
  and the vanilla validator disagree on L1 book legality). The
  accepted cantrips-only casty casts (Ray_of_Frost input sent), but
  the own-PC update stream carries no cast-body fields (movement
  0x40 only) — consistent with own-cast animation riding only on
  OTHER clients' views, so the wire-verify shape is a second
  observer client. `cast_bait4.nim` (two clients in one process)
  enters A and is blocked on B: BNCS err 9 = CD_KEY_IN_USE
  (formats/legacy-protocol.md) — cdkey.ini holds one key, and a
  second simultaneous login with the same key is refused
  (a [Login Information] entry does not bypass it). Lever options:
  mint a second self-valid key (RE the server's BNVS key check), a
  second owned key (user), DM-possess route, or point the capture
  server at a non-PRC module so L1 books validate. Vault: castybait.bic
  (cantrips sorcerer, accepted) left in place; server probes live in
  `Saved/legacy-wp5/scratch/` (framescan/framedump — note walkFiles
  needs a "/*" glob).
  **Next:** two-client observer bait for the cast bodies (unblock
  the second key or module swap); the 0.32.3 flag blocks
  wire-pending; then the LAN co-op run (the M3 gate's last open
  item); full-EE data refresh for V0.
  Details: `formats/legacy-protocol.md` WP5,
  `DEV_NOTES.md` handoff #46/#48/#53/#59/#60/#61/#63/#64/#65/#67/#68/#69/#70/#71/#72/#73/#73b.
- [ ] **M3 gate run (wall clock/LAN)**: launch the 72 h soak
  (`tools/soak/run_soak.sh --duration-s 259200 --reconnect-every 50
  --report-dir reports/soak-72h`, run in tmux/systemd) and a 2-client
  co-op run over LAN; verify clean report + flat `rssKb`/world gauges and
  record results in `reports/soak-72h.md`.
  **Attempt 2026-12-28 21:01 EST (failed at 53 min):** 72 h soak in tmux
  `soak72` ended at 3195 s / 5534 cycles with `ok=false`, failures
  `soak0/hero: move: no accepted state reply` and `soak1/hero: move: no
  accepted state reply` (output kept in `reports/soak-72h-attempt1/`).
  **Diagnosed 2026-12-28 (S2t):** client race — `advance()` queues
  unsolicited area-delta `pkState` packets while a PC moves and the soak
  UDP client returned on the first decoded packet of a wanted kind;
  fixed with a reply-correlation matcher (`AcceptProc`), regression test
  added. **Attempt 2 launched 2026-12-28 22:08 EST** in tmux `soak72`
  (`reports/soak-72h/`, version 0.26.0); it was killed at 235 s (652
  cycles, 0 errors) when segment #17's wrapper ended at 22:12 (tmux did
  not survive teardown; output kept in `reports/soak-72h-attempt2-killed/`).
  **Attempt 3 launched 2026-12-28 22:34 EST** as user systemd unit
  `newnw-soak72` (systemd-run --user, 0.27.0, `reports/soak-72h/`); verify
  clean report + flat gauges when it completes (due 2026-12-31 ~22:34
  EST), then LAN co-op and `reports/soak-72h.md`.
  **Attempt 3 FAILED 2026-12-29 03:52 EST** at 5 h 16 m / 37,902 cycles:
  `soak0/hero` and `soak1/hero` both got `move error: no_path`, each on
  the first move after an abrupt-drop reconnect (0.27.0+; output kept in
  `reports/soak-72h-attempt3-nopath/`). **Diagnosed 2026-12-29 (S2z):**
  the move goal was the point the PC already stood on — after a drop
  there is no `bye`, the PC kept walking through re-auth and arrived, and
  the next cycle re-requests the same goal; walkmesh ruled out by a
  stop-position sweep on the real start area. Fixed in 0.31.1 (at-goal
  move = accepted no-op). **Attempt 4 launched 2026-12-29 05:31 EST** as
  user systemd unit `newnw-soak72` (systemd-run --user, 0.31.1,
  `reports/soak-72h/`).
  **Attempt 4 PASSED 2027-01-01 05:31 EST (S67)** — the first soak to
  finish: `ok=true`, 72.0004 h wall clock, 305369 cycles, 6106
  reconnects, 0 errors / 0 timeouts / 0 failures, `worldObjects` flat
  at 382; recorded in `reports/soak-72h.md`. Caveat: `rssKb` settles
  ~36 MB after the startup peak then creeps to ~116 MB (~1.5–3 MB/h
  late-run growth — allocator slack vs real leak unresolved; sample
  heap composition on the next long run). Remaining for this item:
  the 2-client co-op run over LAN, then check the item off.
- [x] **Oracle combat dual-run capture**: combat fixture module from the
  PRC8_Tester seed (GIT-placed controlled sheets via the shared
  `tests/fixtures/combat_probe/` templates/scripts; `tools/oracle/combat_probe.sh`
  → `tests/corpus/PRC8_Tester/oracle_combat_probe.jsonl`) and newnw
  `CombatStats` compared with `combat_annotations.jsonl` (18 rounds exact,
  kills 1 / XP 150 exact, damage/round-damage distributions within sampling
  tolerance; `GetTotalDamageDealt` per-event fix).
- [x] **Grow natives on demand** (2026-12-29, session #21): PRC8_Tester
  module-load/round chain now runs 30 rounds with zero errors. Wired
  `NWNXGetIsAvailable` (1151 -> 0), `GetGameDifficulty` (513, default 2),
  `CreateObject` (243: creature/item/trigger/door/waypoint/placeable, fires
  creature OnSpawn), `CopyObject` (600: objects, items into owner
  inventory, optional locals), `RetrieveCampaignObject` /
  `StoreCampaignObject` (603/602 JSON records + locals, vtype 5),
  `SetActionMode` / `GetActionMode` (736/735 bitmask on
  `WorldObject.actionModes`), `GetMaster` (319), `GetAssociate` (364),
  `GetAssociateType` (748), `DestroyObject` (241 deferred to end of pass /
  sim delay), `AdjustAlignment` (201),
  `GetNearestCreature` / `GetNearestCreatureToLocation` (38/226,
  RACIAL_TYPE/PLAYER_CHAR/CLASS/IS_ALIVE/HAS_SPELL_EFFECT),
  `FeetToMeters` (218); `ExecuteScript` on a missing script is now a silent
  no-op (`mod_events`/`hd_o0_heartbeat` no longer error). Fixture lookup2da
  caches effective sheet ids + cells (0.13 s/query view -> cached) and
  `tests/world_tests.nim` asserts the 2-round fixture chain is error-free.
  +8 tests, 270/270. Deferred: GetNearestCreature REPUTATION/PERCEPTION
  (needs faction/reputation model), CreateObject STORE/ENCOUNTER/AOE/VFX,
  CopyObject effects/contained items, campaign-object effects/action queues.
  Next stops from deeper oracle/soak runs.
- [x] **P0.6 legacy protocol spike** (2026-12-28, session #16): handshake
  (BNK1–4, old LibHydrogen XX) + encrypted frame transport + login
  (`BNCS`→`BNCR`→`BNVS`→`BNVR`) verified against local stock nwserver
  8193.37.17; reference client trace captured through move/chat/dialog;
  legacy listing API queried (339 servers, build/rev drift measured);
  protocol map in `formats/legacy-protocol.md`, verdict **GO** and open
  items in `reports/p0.6-legacy-protocol-spike.md`; spike harness in
  `tools/legacy_spike/`. Remaining: CNW bit-stream codec, game-message
  builders, BNCS auth blob, frame reassembly/compression details.
- [x] **Full EE data set** for V0 audio/VFX — RESOLVED 2027-01-02
  (segment #77): the owned Beamdog Library install
  (`/home/default/Beamdog Library/00785`, 8193.37 family) is consistent
  and complete — key/bif pairs verified 1:1 (74,768 + 11,453 entries),
  resman loads clean 86,502 with the loose media dirs added
  (amb 114 wav, mus 96 bmu, mov 20 wbm, bic videos, portraits);
  ambientsound.2da 112/112, ambientmusic.2da 116/118 resolve. SEF/VIS/MDB
  absent everywhere (EE-native, not needed for classic parity). GOG
  archive superseded. Details + V0 wiring note: `reports/asset-census.md`.
- [ ] **Corpus issues to revisit**: 4 projects fail pack (missing
  Mod_StartArea: Alangara, Ancordia, AOC, BeyondTheCage); 2 nasher projects
  lack src (LordsOfDarkness, Shadohaunt); 26 source_only dirs.

## Later (after M2)
- M3 server + MP; M3.5 protocol bridge (if spike says go); V0–V2 visuals
  (classic-parity + additive lighting; V0 after full-EE data); M4
  integration; M5 hardening (friends-server target).

## Scheduled sessions
`Tools/session_chain.sh --status` shows the chain; `Tools/session_stop.sh`
stops it; `Tools/session_chain.sh --arm` resumes it. Reference:
`DEV_NOTES.md` "Scheduled development" and `Tools/segment_prompt.md`.
