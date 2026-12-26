# ROADMAP — newnw (workshop draft v1)

_Status: 2026-10-08, first full draft for workshopping. Markers: **[DECIDED]**
settled (changing costs rework), **[OPEN]** wants your input, **[ASSUMPTION]**
I picked a default you can overturn. Everything here is arguable on purpose._

---

## 0. What "production" means

Three tiers, each a shippable state; later tiers don't gate earlier ones:

| Tier | Bar | First reached at |
|---|---|---|
| **T1 — Solo runtime** | Install newnw, load any corpus module, play the main path start→finish with PRC8 classes/races/spells behaving correctly. | end of M4 |
| **T2 — Co-op MP** | Internet/LAN server, small group plays a corpus module together, chars persist across sessions. | end of M3 (headless) / M4 (with client) |
| **T3 — PW production** (optional stretch) | Persistent-world grade: weeks-uptime server, player vaults, campaign DB, DM tooling, your player community on it. | end of M5 |

**[DECIDED 2026-12-26, user]** Target is **T1 + T2**: personal play and a
small friends server, non-commercial. T3 (public PW scale) is optional/later;
its ops-heavy back third shrinks to what a friends server needs.

## 1. Assumptions (challenge these first)

1. **[ASSUMPTION]** *Cadence*: one developer + AI assistance, part-time-to-
   focused. Work is tracked in sessions and work packages (`ACTION_PLAN.md`),
   not calendar dates; a team changes everything.
2. **[ASSUMPTION]** *Canonical asset version*: NWN:EE 8193.x data (what the
   docker images and your installs carry). Original 2002 data is not a target.
3. **[DECIDED 2026-12-26, user]** *Language*: Nim for all core code, reusing
   `../nwn` as the data-format layer. Renderer = **bgfx via C bindings**
   (lean), classic-parity + additive lighting scope only since graphics
   upgrades are a future fork. If binding pain exceeds building cost, the
   client render core may go C++ — firewalled decision, not a rewrite.
4. **[DECIDED]** *Content fidelity is the bar, format freedom* — importers own
   the schema; re-import is the workflow; schema is versioned with migrations.
5. **[DECIDED]** *NCS/NWScript is the content language forever* — existing
   scripts execute; new content is still authored in NWScript (compiled by the
   `../nwn` compiler). No new scripting language.
6. **[ASSUMPTION]** *Authoring stays external for v1*: modules keep being
   built in the EE/Aurora toolset, newnw imports them. A newnw-native toolset
   is post-production (§9). Cuts the biggest scope bomb off v1.
7. **[DECIDED 2026-10-08, user]** *Art and all audio-visual content = as
   near a direct import as possible*: MDL models + animations + emitters,
   PLT tinting, TGA/DDS textures, SEF/VFX, BMU/WAV audio, UI art, TLK text,
   camera feel, radial menu. The renderer and audio mixer consume original
   formats natively — no intermediate art format of our own, no re-authoring,
   no baked-in "improvements". Transcoding happens only at the GPU/audio-
   device boundary and passes the original data through unchanged. Modern
   lighting/shadows/post-processing are additive, opt-in layers on top, with
   a **classic-parity mode** as the reference render. Art modernization
   remains post-production and separable.
8. **[ASSUMPTION]** *NWNX plugin compat is out*: the corpus's *modules* must
   run; NWNX *server plugins* do not. Their capabilities get absorbed natively
   where the sim actually needs them (prc9-style hooks shouldn't exist here).
9. **[ASSUMPTION]** *Client platforms*: develop on Linux (this box), ship
   Windows (PW players are overwhelmingly Windows). macOS not in v1.
10. **[DECIDED 2026-12-26, from P0.4 census]** *Base asset completeness*:
    `data/base/` (236 MB, 99,857 resources) has art data but **no audio /
    movies / SEF / VIS / MDB**; it suffices through M3, but a consistent full
    EE data set (audio etc.) is required **before V0** (the local GOG archive
    is inconsistent: key/bif mismatch; see `reports/asset-census.md`).
11. **[DECIDED]** *.22 stays untouched* without explicit named per-action
    approval; all dev/testing on local docker. Production deployment on .22
    (or its successor) is a named-approval event at M5, not a default.
12. **[ASSUMPTION]** *Legal posture*: original code only, owned asset copies,
    no asset redistribution in any repo or release; PRC8 license
    (`../prc/PRC8/LICENSE`) respected — its content imports but its files
    don't enter our source tree beyond the working data dir. Non-commercial
    (user 2026-12-26): no monetization or commercial distribution.
13. **[DECIDED 2026-12-26, user]** *Override/development folders stay live
    content, and players choose content per session*: files dropped in
    `override/` or the dev dir are used during play like the original engine
    (resman layers, scanned/refreshed at session start, never import-only).
    Imported content carries a signature (hash) + date; a menu section lets
    players pick which imported content is active for a session.
14. **[DECIDED 2026-12-26, user]** *Maximum legacy compatibility*: connecting
    a newnw client to the legacy NWN:EE nwserver is the headline win; the
    reverse direction (EE client ↔ newnw server) remains the PW-strangler
    path. M3.5 bridge is a planned compatibility track (spike-gated), not an
    optional stretch. Legacy key identity is imported directly from the
    EE-compatible `cdkey.ini`; online ownership verification (Beamdog
    key-authentication, Steam/GOG tickets) is a pluggable external auth
    provider, never a core-play dependency.
15. **[DECIDED 2026-12-26, user]** *Graphics modernization is a future fork*:
    concentrate on the core systems upgrade for the prime target. Regenerated
    art, raytracing and "look 2027" are parked until after the core works;
    v1 visuals remain classic-parity + additive lighting/shadows (§8/§9).

## 2. Guidelines (project law)

- **No milestone without a gate.** Every phase below ends in a verifiable
  command/check. "Feels done" is not done.
- **The oracle is the referee.** From M1 on, every behavior change dual-runs
  (same module, local docker nwnxee vs newnw) and the log diff must be clean
  or explicitly annotated. The corpus regression set only grows.
- **Natives on demand, never speculatively.** The required engine-function
  surface is *mined* (disassemble corpus + PRC8, rank by call frequency) —
  not copied from a spec sheet.
- **Surgical scope**: no feature without a corpus module exercising it. No
  speculative generality.
- **Every newnw-invented format gets a spec** under `formats/` in-repo, with
  round-trip fixtures, before code depends on it.
- **Look-and-feel decisions need your eyes on screen** from the visuals track
  onward — taste isn't auto-verifiable; I build, you judge.
- **AV direct-import law** (user, 2026-10-08): original art/audio files are
  the canonical source of truth, forever. Derived forms (GPU uploads, decoded
  audio streams, load-time caches) are allowed but *disposable* — deletable
  and rebuildable from the originals at any time, never hand-edited, never
  committed. Acceptance test for anything visual/audible is parity with the
  classic output; modern modes are additions, never replacements.
- **Scripts are sandboxed by design**: NCS VM gets resource limits; natives
  touching disk/network get explicit gating. PW servers live on the internet.
- **Perf budgets are set late (M3+)**, measured not guessed; placeholders in
  §5 to be workshopped then.
- **Everything reproducible in docker** — content pipeline, oracle, server.

## 3. Shape: two tracks, one root

```
        M0 content root (importers, schema, resman)
             │
     ┌───────┴────────────────────────┐
  runtime track                     visuals track
  M1 NCS VM + oracle                V0 asset viewer (MDL/WOK/PLT/SEF + audio)
  M2 d20 sim core                   V1 renderer (meshes, PLT, lighting)
  M3 server + MP protocol           V2 UI shell (radial, HUD, dialogs)
     │                                 │
     └───────────► M4 integration ◄────┘
                    (play with eyes)
                        │
                    M5 hardening → T3 production
```

The tracks are independent after M0 and can alternate — that's the main
sequencing freedom to workshop. My default: runtime first (M1→M3), visuals
starts as a background track once M2 is grinding (it's the long pole; a
parallel viewer keeps client risk from landing all at once at M4).

**Correction baked in from fact-check**: `../nwn` covers *data* formats only
(GFF/2DA/TLK/ERF/KEY/NCS). Art formats — MDL models, WOK/PWK/DWK walkmeshes,
PLT tinting, VIS, texture plumbing — are **greenfield parsers**, well
documented publicly but unwritten here. Sized into the tracks below.

## 4. Phases

### M0 — Content root (6 work packages)
Goal: everything static converts; corpus becomes data we can query.
- Wire `../nwn` as dependency (vendor); hello-binary loads `data/base` resman.
- Typed schema v0: IFO/ARE/GIT/UTC/UTI/UTS/UTP/UTE/UTD/UTM/DLG/JRL from GFF;
  2DA loader (no row caps, real BioWare quirks: quotes/defaults/`****`);
  TLK loader incl. custom/PRC8 TLK.
- Resman stack: key+bif, erf/hak, override dirs — priority-ordered, matching
  engine semantics. `override/` and the dev dir are live layers: scanned at
  session start (and on refresh), changed files imported automatically so
  drops work during play like the original engine. Every content layer
  records a signature (content hash) + source date for provenance/staleness.
- `newnw import <module>` → content DB. **[DECIDED 2026-10-08, user: SQL.]**
  SQLite as the content DB — modern, fast, queryable, schema-versioned with
  migrations. PW-scale server *state* (players, vaults, campaign vars) gets
  its own DB: SQLite first, Postgres option when ops demand it. Bounded by
  the AV direct-import law: art/audio *bytes* never enter the DB — rows
  reference resrefs; derived data (navmesh etc.) is disposable cache.
  Content rows keep source-layer provenance; the runtime plays a session view
  composed from the layers selected in the player content menu.
- PRC8 ingestion: prc8 haks + 2DAs + TLK into the same DB.
- **Corpus feature audit**: scan all ~80 modules for EE-specific client
  features (NUI usage, portrait/texture expectations) → feeds visuals track
  scope.
- Fixture: one small corpus module chosen as M0/M1 regression target.
- **Gate**: import the full corpus, zero failures; spot-check counts and
  cell-level dumps agree with `../nwn` toolchain output; DB query answers
  "list all PRC8 classes with hit die and BAB progression".

### M1 — NCS executor + oracle (5 work packages)
Goal: scripts run and we can prove behavior matches the real engine.
- NCS loader + executor (opcode semantics from `../nwn` disassembler work).
- Native surface v1: module/area/creature events, object queries, logging
  (PrintString-family first — oracle runs on log output).
- **Native coverage miner**: disassemble PRC8 + corpus, rank engine calls by
  frequency → the authoritative to-do list for M2.
- Oracle harness: dockerized dual-run, log capture, diff report; wired as the
  regression command (`newnw verify <module>`).
- **Gate**: fixture module's OnModuleLoad chain incl. one real PRC script
  executes; oracle diff clean on covered events.

### M2 — d20 simulation core (9 work packages; the long pole)
Goal: the game underneath the scripts.
- Clock/rounds/heartbeats; areas, spawning, perception, factions.
- Combat math from data: AB/AC/saves/damage/crits; **effects system** with
  real stacking/expiry rules (NWN's effect semantics are load-bearing for
  PRC8 — this is where fidelity lives or dies).
- Items/inventory/equipment; XP/leveling; **classes/races/spells as data,
  no caps** (PRC8 native lands here as a first-class import, not a patch).
- Pathfinding: WOK/PWK/DWK walkmesh parsing (greenfield) + navmesh on top.
- Campaign-DB natives (PW persistence depends on them).
- Save/load: new format, schema-specced; BIC import for existing characters
  required (user 2026-12-26).
- **Gate**: scripted combat encounter in the fixture module plays out;
  dual-run stat comparison (round counts, damage distributions, XP totals)
  within annotated tolerance; a PRC8 class levels 1→20 correctly.

### M3 — Server + multiplayer (3 work packages)
Goal: headless T2.
- newnw's own UDP protocol (server-authoritative, same architecture class as
  Aurora: client sends intents, server owns truth — this preserves NWN's
  multiplayer *feel* including its quirks).
- Client sessions, char selection/vaults, basic DM commands, headless docker
  deployment.
- Legacy-compatible identity/auth: read EE `cdkey.ini` (key/public-key
  derivation, duplicate-key rule, script-visible public key,
  `GetPCPublicCDKey` behavior) so newnw clients present a real owned key;
  auth policy pluggable — server-local accounts baseline, optional external
  verifier (Beamdog master-server key-auth `if-reachable`-style, Steam/GOG
  tickets).
- Long-run soak tests (memory, uptime) begin here and never stop.
- **Gate**: two clients co-op the fixture module over LAN; reconnect
  mid-session preserves state; 72h headless soak clean.

### M3.5 — Protocol bridge (legacy compatibility; planned, spike-gated)
Goal: maximum compatibility with the NWN:EE ecosystem — the headline win is
newnw client ↔ legacy EE nwserver; both directions share the protocol work:
- **newnw client ↔ EE server** (priority direction): play on the servers
  people already run; also early-client play against a known-good server
  while M2 matures.
- **EE client ↔ newnw server** = the PW strangler path: players keep the
  client they own while the server migrates under them.
- **Listing:** reuse the existing NWN:EE server listing service (Beamdog
  master server) like the original — newnw client queries it for the server
  browser; newnw server registers there when compatible/authorized (server
  key); direct connect is the fallback.
- **Spike first (fixed session budget, local docker stock nwserver):** Noise /
  LibHydrogen handshake, login, enter module, move, chat, one dialog; message
  tables from `../nwserver_re` + community protocol RE (EE message index
  exists for 37.17). Exit criteria decide scope: pass → minimal bridge
  scoped; fail → record the blocker, stay protocol-only.
- Measure in the spike: version lock (target one EE build; protocol drifts),
  key-auth / player-auth settings on target servers, CD-key identity.
- Depends on `../nwserver_re` + community protocol RE. Priority resolved
  2026-12-26; full bridge after M3 core, spike may run alongside M1.

### Visuals track V0–V2 (3 work packages; interleaved — see ACTION_PLAN.md)
- **V0 asset viewer** (start anytime after M0): MDL/WOK/PLT/SEF parsers and
  BMU/WAV audio decode (all greenfield), TGA/DDS, round-trip fixtures proving
  lossless pass-through; loads and renders corpus models in a window. Kills
  parser risk long before M4 needs it.
- **V1 renderer**: tile areas, PLT player tinting, additive modern
  lighting/shadows (the headline "no Aurora limitations" win) **with a
  classic-parity mode as reference**, LOD, widescreen; positional audio
  mixer (3D listeners, ambient/reverb mapping for the dead-EAX presets —
  DSP choice, never asset changes).
- **V2 UI shell**: radial menu, HUD, dialogs, inventory, chat, content/session
  selector (enable/disable imported content, signature + date shown), server
  browser (legacy listing service when the bridge is active, direct connect
  otherwise), character creation, level-up/feat-spell selection, journal,
  map, options — the look-and-feel gate. Needs your eyes, repeatedly.
- **Gate (each)**: V0 renders N fixtures from the corpus with round-trip
  fixtures green; V1 walks an area at target fps **side-by-side with the EE
  client rendering the same area** — classic-parity mode judged faithful by
  you, modern mode judged additive; V2 plays a full conversation + inventory
  session without mouse-friction complaints, with audio placed and mixed
  to your ear.

### M4 — Integration (1 work package)
Goal: T1. Runtime × visuals, full pass over the fixture module with eyes and
combat; content-DB asset completeness re-verified.
- **Gate**: you play the fixture module start→finish on newnw, PRC8 character,
  no showstoppers, and sign off on feel.

### M5 — Production hardening (5 work packages)
Goal: solid T2 friends-server deployment; T3 optional/later (user 2026-12-26).
- Perf passes against budgets (§5); threading where measured, not vibes.
- DM tooling minimum viable; vault management; crash/leak hunt via soak.
- Packaging/installers (Windows + Linux), docs, content distribution story
  for a PW (docker + files; **[ASSUMPTION]** no nwsync compat — format
  freedom makes it unnecessary).
- Security pass: exposed-server surface, script sandbox audit.
- **Gate**: friends-server dry-run on local docker with real client machines
  (a week of play, backups/restore tested); T3 production-hosting approval
  only if ever pursued.

## 5. Cross-cutting threads (never "done", always tracked)

- **Oracle/corpus regression** — grows monotonically from M1; CI-shaped.
- **PRC8-native completion** — a coverage gate, not a phase: every class/
  race/spell behavior green across corpus modules; tracked as a living
  checklist from M2 on.
- **Native surface growth** — miner-ranked, demand-driven, forever.
- **Perf budgets [PLACEHOLDER — workshop at M3]**: server 50+ concurrent
  players on one core box; client 60 fps @ 1440p on mid-tier GPU; load time
  < original. Numbers are straw men until measured.

## 6. Open decisions — the actual workshop agenda

1. **Tier target — RESOLVED 2026-12-26, user: T1 + T2.** Solo play + small
   friends server, non-commercial; T3/PW scale is optional/later.
2. **Bridge priority — RESOLVED 2026-12-26, user: pursue compatibility.**
   Legacy-server connect is the big win (newnw client ↔ EE server first);
   M3.5 promoted to a planned track, gated on a timeboxed protocol spike
   (see M3.5). Remaining: schedule the spike early vs after M3.
3. **Content DB medium — RESOLVED 2026-10-08, user: SQL.** SQLite content DB
   + separate server-state DB (Postgres option at PW scale); art/audio bytes
   stay canonical files, DB rows reference them.
4. **Character migration — RESOLVED 2026-12-26, user: BIC import in scope.**
   Existing NWN character files import into the new save format.
5. **Corpus fixture — RESOLVED 2026-12-26, user: PRC8_Tester.mod**
   (`../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod`);
   dependency check in P0.2 (fallback: smallest nasher-packable module).
6. **Renderer stack — RESOLVED 2026-12-26, user: bgfx-lean** via C bindings
   (classic-parity + additive lighting only; no graphics-upgrade work before
   the future fork).
7. **Windows client build — RESOLVED 2026-12-26, user: GitHub Actions.**
   GitHub-hosted Windows runner builds the client; Linux dev stays local.

## 7. Risks & mitigations

| Risk | Shape | Mitigation |
|---|---|---|
| Scale | long solo path; xoreos died of breadth | single-game focus, strangler gates, each phase independently shippable |
| NCS fidelity | ~800 EE builtins ≈ the whole rules engine | miner-driven coverage, dual-run oracle, corpus regression |
| Effects/stacking semantics | subtle, load-bearing for PRC8, under-documented | oracle diffing against real engine from day one; treat divergences as bugs not features |
| Look-and-feel drift | easy to build "an engine", hard to build *NWN* | V-track gates require your visual sign-off; original assets unmodified |
| Solo cadence / motivation | long pole is long | two-track alternation; every milestone playable/verifiable; bridge track offers early-player wins |
| Art-format greenfield | MDL/WOK/PLT parsers unwritten | V0 exists to kill this risk early and cheaply |
| AV transcode drift | silent lossiness creeping in at import | direct consumption of original formats; disposable derived caches only; round-trip fixtures; classic-parity gate vs EE client |
| Legal | assets are owned, community is watching | no redistribution, original code, PRC8 license honored |

## 8. Out of scope for v1 (explicit)

- newnw-native module toolset (authoring stays in EE toolset; import).
- Asset/art modernization (re-meshing, new tile paradigm, HD packs) — future
  fork, see §9 (user 2026-12-26).
- Commercial distribution / monetization (personal + friends, non-commercial).
- NWNX plugin compatibility. nwsync compatibility. macOS client.
- NWN2 / other Aurora games. Multiplayer mod-list serving.

## 9. Post-production candidates (parking lot, not commitments)

newnw-native authoring tools · script debugger/IDE · **graphics modernization
future fork** (asset upgrades behind feature flags, regenerated/improved art,
raytracing, "look 2027" — scoped only after core systems; user 2026-12-26) ·
the prc9 "unlimited virtual classes" idea revisited as *native* unlimited
classes (no cap left to fight) · content-market/distribution story for other
PWs.
