# CHANGELOG — newnw

## 0.32.24 — 2027-01-02
- Full-EE data set resolved (docs-only, segment #77): the owned Beamdog
  Library install (`/home/default/Beamdog Library/00785`, 8193.37 family)
  is the consistent full EE data set for V0 — key/bif pairs verified 1:1
  via a raw key-table parse (nwn_base 74,768 + loc 11,453 entries, all
  resolving; the GOG archive's tileset_tcm02.bif off-by-one is absent),
  resman loads 86,502 resources clean with the loose media dirs added
  (amb 114 wav, mus 96 bmu + 2 wav, mov 20 wbm, dmv/lcv 40 bic,
  prt 20). Spot-checks: ambientsound.2da 112/112 refs resolve,
  ambientmusic.2da 116/118 (2 genuinely-absent EE-era resrefs).
  SEF/VIS/MDB absent from every local source — EE-native formats,
  not needed for classic-parity V0/V1. V0 wiring note recorded in
  `reports/asset-census.md`. No code change; WP5 capture still blocked
  by the stock boot stall (one spaced boot attempted this segment,
  stalled again).

## 0.32.23 — 2027-01-02
- M3.5 WP5 (segment #76). Second-client unblock, RE round on the stock
  login path (all pinned from the wp5 binary, capture-only; `src/`
  change is client-side only):
  - `login*` takes a `connectType` parameter (default unchanged,
    `ConnectTypePlayer`) so the harness can drive DM logins
    (`ConnectTypeGamemaster`).
  - New transport test pins the DM BNCS layout (connect type 0x20 at
    offset 6, same field order).
  - CD key facts: a locally minted key (any 8-char public part + 20
    middle chars, base-26 CRC-32 check over both — our `cdkey.nim`
    scheme) passes the server's local `CDUtil::ValidateKey` and gets
    past the duplicate-key check, but dies at BNVR 0x0c
    `CDKEY_UNAUTHORIZED` — the master server answers key-auth for
    leased keys only. `mode = "if-reachable"` +
    `enforce-on-private-networks = false` + unreachable master would
    skip master auth (HandleBNVSMessage 0x2b082c →
    `GetMasterServerResponsive()` false → RFC1918 address check →
    accept), but stock module load stalls without a live master
    connection, so the skip path is unreachable in practice.
  - DM route mapped: HandleBNVSMessage compares the BNVS connect type
    against playerinfo+0x80 and jumps straight to the accept
    (`SendBNVRMessage(conn, 0)` 0x2b09a9) — DM logins never touch
    master key-auth. Refused with err 0x0d until
    `[server.login] dm-password` is non-empty
    (`SetGameMasterPassword` feeds the 0x28a5608 flag).
  - Capture server state: docker `legacy-wp5` recreated on port 5123
    (same image/mounts/volume; master-side stall unchanged), dm-password
    "x", key-auth mode back to stock "always".
  - Cast bodies remain wire-pending: blocked on the stock-server boot
    stall (LoadModule → 2da cache → silence at ~0% CPU; master
    connection cycles but never completes post-registration). Pinned
    as the WP5 blocker in DEV_NOTES.

## 0.32.22 — 2027-01-01
- M3.5 WP5 (segment #73b). Talent input wire-verified — and the old
  writer was wrong on two counts, both from the RE of the server
  handler (case 0x23 of `HandlePlayerToServerInputMessage` 6655b0,
  jump-table entry walked in the wp5 binary):
  - The DWORD is a **spells.2da row id**, gated server-side on
    `CNWSpellArray::GetSpell` — null exits the case before anything
    is queued. The old 0.32.13 "DWORD spell id" reading held, but no
    talent-id encoding had ever been pinned (the feat-based guesses —
    raw or NWScript-packed — all pass the gate as null).
  - BYTE flags bitfield: bit0 = an OBJECTIDServer target rides the
    wire, bit1 = the three x/y/z floats. The server reads only what
    the bits allow and fails `MessageReadUnderflow` on leftovers —
    the old writer (flags 0 + unconditional floats) was rejected
    silently on every send.
  - `inputUseTalentOnObject` rewritten (bit0 + target id);
    `inputUseTalentAtLocation` added (bit1 + floats). Parsers for
    both shapes; round-trip test updated with a cross-parse check.
  - Live differential (talent_bait3, capture server): valid spell id
    at a hostile target queued the action — the same movement-block
    update stream as inputAttack; invalid spell id streamed nothing
    (gate exit). Attack liveness confirmed the client/server path.
  - Boundary: the PC (barbarian 1) knows no spells, so the executed
    cast (cast-body anims over talent input) stays wire-pending
    until a caster PC exists.
- Suite 349 OK exit 0 (round-trip test rewritten in place). Next:
  cast bodies anims 15–20/0x3d; the 0.32.3 flag blocks (wire-pending);
  the LAN co-op run (the M3 gate's last open item); full-EE data
  refresh for V0.

## 0.32.21 — 2027-01-01
- M3.5 WP5 (segment #73; adopts segment #72's uncommitted work). The
  doors' own two-BOOL flag10 path is modeled and wire-verified on
  caplive_62:
  - Writer truth 5c7d40/5c7d71/5c9427/5c9757: a door's flag10 walk
    branches on the *0x88 transition getter — non-null for any door
    with a transition. +0x3d4==0 writes ONE BOOL; != 0 writes TWO
    (the reputation compare against 0x59, then the +0x3f8 hook); a
    null getter writes nothing. Per-site shapes 0=one BOOL, 1=two,
    2=none; door flag10 sites join the search's site indexing.
  - Wire check: under the two-BOOL shape caplive_62's byte map is
    unchanged, every later field (f80000 dword, movement BOOL) reads
    identically, and the ledger residue drops 6 → 5 bits — the
    two-BOOL reading is the writer-consistent one; the remaining five
    trailing zeros stay unattributed (the late categories write
    nothing for this frame). cbt_0/atk_0 carry no door objects
    (placeables + items only), so caplive_62 is the frame that
    exercises this path — 0.32.20's "verify on cbt_0" pointer was a
    naming slip, corrected here.
  - Alignment fix: the joint tail's flag10 site count now includes
    doors, matching the impl's site counter — masks map to sites in
    decode order, so an uncounted door site would shift every later
    site's mask bits.
- Suite 349 OK exit 0 (+1 test). Corpus stays 215/215. Next: talent
  input live; cast bodies anims 15–20/0x3d; the 0.32.3 flag blocks
  (wire-pending); the LAN co-op run (the M3 gate's last open item);
  the full-EE data refresh for V0.

## 0.32.20 — 2027-01-01
- M3.5 WP5 (segment #72). **The corpus closes: 215/215** (suite 348 OK
  exit 0, +2 tests). The doors frame cbt_0/atk_0 — the last gap since
  0.32.13 — decodes whole:
  - **Diagnosis.** The stop at letter 0x43 was the first byte of the
    stone's inline custom name: item U 0x22B's writer body runs 25
    bytes past the reader's (dword 25 + "Common Rejuvenation Stone"
    re-sent inline through the f80000 name path, exactly as the create
    carries it). The misread BOOL was bit-stream fallout, not a name
    shape gap.
  - **The joint tail.** The frame's per-command bytes close only under
    four flag10 zero sites AND the f80000 partner pair together — a
    joint no ladder tier reaches, because the deep flag10 tiers run
    only under zero f80000/create masks. `parseGameObjUpdate` gains a
    final trial-capped joint pass (deep flag10 space 1..5 sites ×
    f80000 pairs 0..2, create names pinned to the winner's choice);
    frames that close earlier never reach it. Both doors frames close
    at 27 commands under it (~3.7 s per frame, paid only on frames the
    ladder cannot close).
  - **Diagnostics.** `ObjUpdate` records the winning run's per-site
    shape masks (`winF10/winF8/winCn/winMv`) — a decoded frame now
    says which wire-invisible choices interpreted it.
- WP5's remaining open items are command coverage, not corpus gaps:
  the doors' own two-BOOL flag10 path (5c9427/5c9757), talent input,
  cast bodies anims 15–20/0x3d, 0.32.3 flag blocks (wire-pending).

## 0.32.19 — 2027-01-01
- M3.5 WP5 (segment #71). A third wire-invisible repair dimension —
  the **item-create bare name** — takes the corpus 207/215 → **213/215**
  (suite 346 OK exit 0; only the doors frame cbt_0/atk_0 remains
  gapped):
  - **The bare name is a create-body shape, not just a heuristic.** The
    writer's *0xa0-null name path (bait run 0.32.12) sends NO name bits
    at all — the strRef dword raw, two bytes and two bits lighter than
    the BOOL-led forms. The old reader only detected it when the dword
    outran the body (which real strRefs never do), and even then kept
    the hasLocalized BOOL consumed. `readItemState` gains an explicit
    bare shape (no bits, dword raw); each item create is a per-site
    choice (`cnMask`), wired into the search as bare-name edits one and
    two sites deep, each combined with the f80000 masks (every edit
    depth under every create mask — see cast_8) and the flag10 sweep,
    improvement-gated per tier (site counts recounted from the best
    run each tier — a bare name on an early create is what exposes the
    later ones).
  - **Six frames close**: cast_2/cast_3/cast_4/cast_5/cast3/cast_8.
    cast_4 carries all three name shapes in one frame and is pinned
    whole (the ring's inline localized name, "Man Eater +3" as the
    custom CExoString, bare strRef 40088); cast_8 is pinned whole too
    (a bare-create PAIR × an f80000 pair × a flag10 single — the combo
    that forced every f80000 depth to run under every create mask, the
    intermediate depths improving nothing for it). The bait fragment
    capCast3Item now decodes WHOLE as well: its third `U` takes the
    flag10 ZERO body and the bare strRef dword, answering 0.32.12's
    open question (the update sends the name bare as well). Both
    fragment tests' pins moved to the new truth.
  - **The last gap, diagnosed to the byte**: cbt_0/atk_0 (the doors
    frame) run 25 commands deep under the new dimensions and stop at
    letter 0x43 — which is the 'C' of "Common Respawnation Stone": the
    walk swallows a placeable create's name region raw-wise (a
    variable-length divergence in the item sequence before it; the
    placeable create sits byte-pinned at ~1850, item U 0x22B at ~1905,
    item create 0x235 after). Next: that divergence, then the doors
    frame's own door paths (two-BOOL flag10), talent input live, cast
    bodies anims 15–20/0x3d.

## 0.32.18 — 2027-01-01
- M3.5 WP5 (segment #70). The ~6-bit ledger hunt is over: cbt_1/atk_1
  decode whole (25 commands), and the corpus goes 203/215 → 207/215.
  Everything rests on re-walking `WriteGameObjUpdate_UpdateObject` in
  the unstripped binary field-by-field against the reader:
  - **flag10 gains a ZERO shape.** The "five-BOOL" walk (5c9793) opens
    on the *0xa0 getter; when it is null the writer emits NOTHING for
    flag 0x10. flag10 becomes a 2-bit-per-site choice (five/six/zero),
    coupled to the same *0xa0 nullness that gates the f80000 name
    source — the missing −5/−6-bit dimension.
  - **f80000 shapes corrected.** The 0.32.17 "bare no-BOOL dword" has
    no writer counterpart (5c9eb3 and 5ca384 both write BOOL(0) +
    CExoString); the only no-BOOL path is *0xa0 null, *0x78 null,
    *0x38 null → writes nothing (5c992c). Shapes are now base /
    partner-flip / none (2 bits per site).
  - **Movement truth.** The 0x40 block branches on *0x78 for every
    type: null → nothing, non-null → ONE BOOL (+0x460, 5c7df0) and
    non-creatures are done. The full path-state block is creature-only
    (5c8a6e); the 0.32.17 mv-force shape on placeables has no writer
    counterpart and mv force now selects the single BOOL.
  - **`W` = WriteGameObjUpdate_WorkRemaining decoded** (5a4dc0): the
    stream terminator — 'W' + two raw counter bytes, no bits. cbt_1's
    tail ends `W 0e 0e` after the last placeable U; the reader now
    decodes it (LWorkRemaining).
  - Writer constants pinned from the binary: pos ±100/16-bit, z
    −20..320/18-bit, yaw 10.0/12-bit, head float 1.0/32-bit, vector
    ±2.0/16-bit, orientation branch = |z| < 0.01 → yaw (value-based,
    not type-based); WriteCExoLocStringServer's strRef form is BOOL +
    1-bit (its own byte arg) + dword; WriteOBJECTIDServer is 4 raw
    bytes; GetWriteMessage's header = bits-used-in-last-byte ("used"
    semantics confirmed).
  - **Search rebuilt.** The 0.32.17 blind mask enumeration could not
    reach cbt_1's needed edit depth. sweepFlag10 now enumerates
    six/zero edits one and two sites deep; when the shallow sweep
    improves on the base pass (a fragment cut never improves), a deep
    pass goes three to five sites under a 40k-trial cap — cbt_1 closes
    at three zero sites (0/8/9) and two six sites (1/2), no f8 edits.
    Truncated frames now enter the search (a repairable stop can
    surface as a body overflow); a tier that gains no commands stops
    the search, keeping fragment cuts cheap. Site counters are
    structural (a shape that emits no fields still counts its site).
  - Tests: cbt_1 pinned whole (25 commands, the `W 0e 0e` terminator,
    portrait id 397 on the last U); the f80000 none shape; the flag10
    zero shape; the single-BOOL mv force; the creature movement block
    unchanged. Suite 343 OK exit 0. Progress stays 33/39 WPs (~85%).

## 0.32.17 — 2027-01-01
- M3.5 WP5 (segment #69). Two new wire-invisible repair dimensions in the
  GameObjUpdate decode, both born from the cbt_1/atk_1 tail analysis:
  - **f80000 partner shapes.** The set and clear name shapes share the
    strRef/custom dword bytes and differ only in bits (set+strRef 3,
    set+custom 2, clear 1), so a shifted decode cannot tell them apart
    by bytes. `parseGameObjUpdateImpl` gains an `f8FlipMask`: bit k
    flips the k-th f80000 site (or placeable-create name site) to the
    partner shape, with the partner-of-clear length-tested into strRef
    vs inline text like the clear path. The placeable create's name
    BOOL joins the same site space.
  - **Movement block force.** Items/placeables gate the movement block
    on the *0x78 transition getter (null on every frame verified so
    far), but the getter is per object: cbt_1's last placeable `U`
    carries the block (6 bytes + the frame's final ledger bit). The
    impl gains `mvMask` (bit k forces the block for the k-th
    item/placeable `U` carrying the movement flag); doors keep their
    unconditional single BOOL and are not indexed.
  - Analytical status of cbt_1/atk_1 (one unique frame, 203/215
    unchanged): the tail is byte-pinned as create(0x21A, strRef 68947)
    + U + create(0x21C, custom "Combat Dummy") + U (f80000 custom
    "Combat Dummy", then the movement block, ending exactly on the
    bitHeader=1 ledger bit). The near-miss assignment (flag10 0x040,
    f8 flips 0x12C8) decodes 24 commands and closes the ledger 91 bytes
    early; every byte-preserving shape change caps at −9 bits against
    the −15 the ledger needs, so ~6 bits of the model are still
    miscounted somewhere in the U field shapes (candidates: the ranged
    pos/orient widths, the portrait resref handling, extra movement
    blocks). 134M- and 16.7M-combo sweeps found no completing
    assignment; the frame stays gapped pending that recount.
  - Tests: the flip-mask partner semantics and the mv-force block.

## 0.32.16 — 2027-01-01
- M3.5 WP5. **The "GUI panel 0x72" was never a panel** (segment #68):
  the 'G' was read from inside "Grand Rejuvenation Stone" after the
  item `U`'s flag10 walk was decoded one BOOL short. The writer's
  0x800 block branches on the object's *0x38 getter (5c8889): null →
  the 5c9793 **five**-BOOL walk, non-null → the 5c8886 **six**-BOOL
  reputation walk — per *object*, wire-invisible, and the old global
  five-or-six retry cannot express a frame that mixes both. The retry
  is replaced by a bounded per-site mask search (each item/placeable
  flag10 site gets a five/six bit; a gapped frame re-parses over the
  assignments, a completing run wins, else the furthest). Placeables
  join the flag10 speculation, and both new type-9 shapes decode: the
  **placeable create body** (5cbf20 + AddPlaceableAppearanceToMessage
  5a25e0: name BOOL → custom CExoString or locstring, +0x538 BYTE,
  reputation BOOL, two appearance WORDs, a render-as-object id behind a
  set BOOL, six + two BOOLs, transform) and the placeable `U` (non-
  creature header carve-out, custom portrait resref, no movement block
  — the *0x78 gate is null). The combat corpus sweeps **203/215 whole**
  (up from 200): cbt_14, cbt_125 and cast_9 now complete; cbt_1/atk_1
  advance 17/21 commands deep into their tail objects and stop on a
  residual bit-level ambiguity (the f80000 set+hasRef vs clear+bare
  branch interacts with the flag10 mask near the frame end — next
  segment's lead). Suite 337 OK exit 0; the placeable frame cbt_14 is
  pinned whole.

## 0.32.15 — 2027-01-01
- M3.5 WP5. **The creature `U` block order is pinned** (segment #67):
  the 0x4 animation *head* (float + animation word + body) writes
  *before* the 0x8 looping-vfx block (writer 5c8790 exits to the 0x8
  test at 5c77e5), and the 0x4 *tail* (sentinel byte + path count +
  points) is emitted by the creature-only section (5c8270, gated on the
  saved flags&0x4) only after 0x8/0x10/0x80000, ahead of the movement
  block. The old head-adjacent tail read the vfx bytes as a path count;
  cbt_47 (flags 0xF, the tackle dummy + vfx 182 add) now decodes whole
  and is test-pinned. The bait corpus sweeps 200/215 frames whole —
  every remaining gap is a fragment cut or an already-pinned open item
  (placeable type-9 create body, GUI panel 0x72).

## 0.32.14 — 2027-01-01
- M3.5 WP5. **Attack input wire-verified** (segment #65): after a
  `docker restart` of the stock capture server re-armed the encounters,
  the attack-bait runs landed live bytes — `inputAttack` accepted
  (0x221 takes `damageLevel=5`, turns, flips hostile), the creature
  orientation **vector branch** wire-verified on a creature (real unit
  vector + lock pair, cbt_103), non-creature orientation proven
  BOOL + facing always (atk_1 item 0x22D — the parser's shared vector
  branch is split by type now), **animation 9's combat-round attack
  body on live bytes** (attackCount, swing anim 14, damage), and the
  item flag10 reputation walk has a **six-BOOL sub-variant** (writer
  gate on object +0x470; `parseGameObjUpdate` retries a gapped frame
  with the other variant and keeps the one that decodes further).
  Class 26 (vermin) and base 22 (dagger) joined the built-in tables
  from live frames. Three new tests incl. two live frames.

## 0.32.13 — 2026-12-31
- M3.5 WP5. The client attack input is implemented (the cast bodies'
  live-unblock): `inputAttack` (input minor 0x02 — one OBJECTIDServer,
  `AddAttackActions(target, 0, 1, 0)` on receipt) and
  `inputUseTalentOnObject` (minor 0x23 — DWORD spell id, BYTE, BYTE,
  FLOAT x/y/z), both transcribed from `HandlePlayerToServerInputMessage`
  6655b0. Round-trip parsers and tests. Not yet wire-verified: needs a
  stock-server restart to re-arm the one-shot encounters.

## 0.32.12 — 2026-12-31
- M3.5 WP5 (work package still open). The bait frame's third item
  create+update (base 36, id 0x22e) decodes as far as the capture fragment
  carries data. Its create's localized name is the writer's *0xa0-null
  path (5c9eb3): a BARE tlk strRef dword (90890) with no hasStrRef bit,
  against WriteCExoLocStringServer 543bb0's bit form (still live-verified
  on the same frame's "Rod of Change" text and the armor create's
  strRef). The two shapes are ambiguous on the wire — a first bit of 1
  means the full form; a first bit of 0 with a "length" outrunning the
  remaining body decides for the bare form (a bare form behind a set
  flag358 bit is indistinguishable from the full form there). The bit
  ledger closes only with the bare form: U3's flag10 fifth BOOL lands on
  the surviving buffer's last bit. The update then walks to its own
  flag10 and stops at the 0x80000 BOOL bit — the fragment cut the
  message's bit-buffer bytes; the name strRef 90890 sits as the body's
  last dword, so bare vs clear-BOOL+DWORD is not decidable from this
  fragment (the item 0x80000 clear branch now discriminates the custom
  name against a bare strRef by the same length test, synthetic-pinned).
  Reader: mark/restore stream snapshots for the speculative read.

## 0.32.11 — 2026-12-31
- M3.5 WP5 (work package still open). The item `U`'s flag10 block is FIVE
  BOOLs, not one: items whose *0x88 transition getter is null take the
  writer's 5c8886 reputation walk whose live-area sub-variant (5ca14b)
  sends faction mismatch, +0x464, +0x41c, +0x420, +0x484 as five BOOLs
  (doors and creatures keep the single 5c7d40 BOOL). This resolves the
  one-bit writer variance that pinned the frame at the second item `U`
  since 0.32.10 — with five BOOLs the frame's bit ledger closes and the
  flush total lands exactly on the message's 8 pending bytes. The second
  item `U` (0x231) now decodes whole (26 fields), and the frame reveals a
  THIRD item create+update (base 36, id 0x22e); its `A` stops at the name
  read (the dword at the CExoString length position is 0x1630a — a tlk
  strRef in an unconfirmed wire shape, or the capture fragment cut the
  message). Both item 0x80000 name variants are now wire-verified in one
  frame: the localized item takes the set-BOOL locstring path, the
  custom-named item the clear BOOL + CExoString (5c8f8f).

## 0.32.10 — 2026-12-31
- M3.5 WP5 (work package still open). The standalone item `U` (complement
  header 0xFFFFFFF3, writer `WriteGameObjUpdate_UpdateObject` 5c7510's
  non-creature walk, which returns for non-creatures at 5c7b1a) decodes for
  the first time — wire-verified on the bait-run frame's first item update
  (A create + U, byte-exact to the next command):
  - Items join doors in the complement-header carve-out (their header
    carries bits with no body; the per-block decodes guard the body).
  - The 0x80000 name block for items: a clear BOOL is followed by the
    custom-name `CExoString` (writer 5c8f8f writes BOOL 0 + the +0x310/
    +0x318 string), not the door's DWORD variant.
  - Items send no movement block on the live wire (the writer gates it on
    the transition-link getter *0x78, null for these items).
  - ModelType table extended from baseitems.2da: 36 gloves and 75
    spellscroll are 0 (wire-checked: the second create decodes whole).
- The frame still pins at the second item `U`: its raw prefix fits the
  facing orientation path, but the parser's vector bit reads set — a
  one-bit writer variance inside the scroll's create (hasLoc 0/MT-0 shape)
  that shifts the bit stream from the second update on; the transform
  count-then-then-again guard trips on the portrait bytes. Two writer
  variants remain unimplemented: the 0x80000 *0xa0-null path (5c8a0b) and
  the locstring-with-text body of `WriteCExoLocStringServer` (543bb0).
  The pinned stop and the decoded fields are in the live-frame test.

## 0.32.9 — 2026-12-31
- M3.5 WP5 (work package still open). Two live bait runs against the stock
  server (Saved/legacy-wp5/cast_bait.nim, cast_bait2.nim — capture dirs
  scratch/cast/, scratch/cast2/) to provoke combat and spell frames; the
  module's only casters (goblin cleric-3s in the NW_GOBLINGRP encounter,
  area001) never fired — every encounter and static hostile is spent or
  dead, and the PC (delldavis, barbarian 1) has no spells. The runs still
  produced three wire findings:
  - Class 20 (commoner — Mr Ethereal, the shopkeep) is bare in the class
    sheet like 14/19; with the entry in KnownClassLayouts the bait enter
    frames decode whole (cast_1: 6 commands complete).
  - The standalone `A` item create (type 6) decodes: body = the same
    AddItemAppearanceToMessage + AddActiveItemPropertiesToMessage shape as
    the P-slot 'A' slot (writer 5cc06b/5cc09a write nothing between the id
    and the appearance). Active-item properties are four fields per prop —
    WORDs at +0x0/+0x2/+0x6 and a BYTE at +0x9 (writer 5a2a08-5a2a7b); the
    old five-byte shape misaligned every later field. ModelType table
    extended from baseitems.2da: 46 magicwand + 199 craft_magicrod are 2,
    19 amulet + 24 miscsmall + 52 ring are 0; wire-checked on the bait
    frames (cast_3 decodes to its exact end).
  - The `U` that follows a standalone item create uses a complement-style
    header (0xFFFFFFF0) like doors — not decoded yet; that stop reason is
    pinned in the new live-frame test.
- `parseCommand` exported for the scratch harnesses.

## 0.32.8 — 2026-12-31
- M3.5 WP5 (work package still open). Adopted session #58's unfinished work
  (no commit) and finished the door-update decode it had started. The 0x2
  orientation-lock block is creature-only after all: doors never send it on
  the live wire — their update continues straight into the transform record,
  and the bytes that looked like a lock bool + target id are the transform's
  count fields. caplive_62's door update now decodes every block to the end
  of the writer's door walk (5c7e01 returns for non-creatures): position,
  facing 89.9, transform 0/0, entries 0, portrait 558, the +0x24c block
  (-1.0f sentinel floats), resref lists, the animation head (1.0f, word 22),
  the transition bool (1 — the door has one), the 0x80000 block (clear BOOL
  + a strRef dword, 5349 — not the CExoString the writer's custom paths
  suggest) and the movement bool (0). The rest of the frame is 21 destroy
  commands — the transition tears down 18 type-6 and 3 type-9 objects with
  a per-object "gone" bit — all decoding; six trailing bit-buffer bits
  remain unexplained and pin the frame's stop reason.
- The 0x80000 block's clear-BOOL branch reads one DWORD per the live wire;
  the synthetic creature test now writes that shape.

## 0.32.7 — 2026-12-31
- M3.5 WP5 (work package still open). Landed session #53's unfinished work
  (killed at the context ceiling, no commit): the door `U` header no longer
  gaps on its complement-style flag word — the live server headers door
  updates with 0xFFFFFFF7-style words whose bits exceed the blocks the
  writer's door walk emits, so the header check is skipped for doors and
  the per-block decodes guard the body instead. Doors now share the
  creatures' orientation-lock bool (+ target id) in the 0x2 block, and the
  creature-only blocks (animation tail, rates, target, 0x200 floats, hit
  points, name, party status, 0x8000 flags, associate state, damage level)
  are skipped unless the object is a creature; the creature `U` movement
  block's path/reaction/id reads stay creature-shaped while doors write a
  single bool (layout unverified — unreachable until the body decodes).
- caplive_62's follow-up door update now decodes nine fields — quantized
  position (15.32, 60.0, ~9.0), facing 89.9, orientation locked to target 0
  — before stopping where the door's body diverges from the creature-shaped
  visual-transform block ("transform count written twice differs: 0 then
  36569088"). Still 116/118 live frames whole; the embedded caplive_62 test
  pins the new stop point. Next: the door's post-orientation body (the
  stock writer's update switch against the live bytes), then caplive_99.

## 0.32.6 — 2026-12-31
- M3.5 WP5 (work package still open). Adopted session #47's unfinished work
  (killed at the context ceiling before it committed): the create-command
  door body (type 10) decodes per `CreateNewLastUpdateObject` +
  `AddDoorAppearanceToMessage` (5a2560) — state dword (a second when state
  is 0), the visual-transform record, the +0x510 name-variant bool
  (localized name or raw CExoString), then faction mismatch, the +0xd8
  word, three object bools and the transition bool, which ends the body.
  Item records with ModelType 2 gained the `item.byte45a` byte after the
  three model words, and base item 47 (doors) joined the model-type table
  as ModelType 2; class 14 joined the default class layouts (bare, ends at
  the level byte).
- Wire-verified on the preserved live frames: the five item-47 frames
  (caplive_14 included) and the door frame caplive_62 now parse through the
  new bodies with the stream advancing exactly to the next command —
  116/118 frames whole, up from 111/118. The two remaining stops: caplive_62's
  follow-up door update carries flags 0xFFFFFFF4 (not exercised anywhere
  yet — next decode target), and caplive_99's known tail-overrun stop.
- Fixed two index typos in tests committed with 0.32.5 (that suite never
  actually ran green — it was verified against a stale binary): the
  count-overrun test expected 6 fields where a flag-false overrun yields 5,
  and the animation-9 test checked the +0x78 nibble at field 8 where it
  sits at field 7 (field 8 is atk.word7a). New synthetic round-trip tests
  for both door-body variants, class 14, and the modelType-2 byte; the
  caplive_62 hex is embedded as a live-frame test pinning the door decode
  and the new 0xFFFFFFF4 gap. Suite: 326 tests, exit 0.

## 0.32.5 — 2026-12-31
- M3.5 WP5 (work package still open). Adopted session #45's wire-verification
  round (killed at the context ceiling before it could commit): a live
  capture sweep (`Saved/legacy-wp5/cap_live.nim` — login, enter, walk the
  PC ~3 min against the stock server) produced 118 GameObjUpdate frames;
  two decode defects fell out and were fixed. Animation 9's per-attack
  nibbles +0x78/+0x56 are 4-bit `WriteBYTE(v, 4)` sites, not BOOLs — the
  1-bit reads left 6 trailing bits unconsumed and shifted every later
  command (old decode: caplive_79 stops "bit buffer not consumed exactly:
  6 bits left", caplive_81 overruns the message body; new decode: both
  frames complete, 111/118 parse whole). The animation tail's
  count-overrun branch now reads the movement flag + speed float before
  stopping — live frames carry counts like 16640 whose point payload is
  sized by server path state, unknowable to a passive observer.
  Diagnostic frames kept at `Saved/legacy-wp5/caplive_*.bin` (79/81 anim
  9; 99 tail overrun; 14 item ModelType 47 gap; 62 create type 10 gap).
  322/322.

## 0.32.4 — 2026-12-31
- M3.5 WP5 (work package still open). Adopted session #43's work (killed
  at the context ceiling before its tests ran): the animation bodies
  `readAnimationBody` — animation 9 sends the combat round's trailing
  same-type attacks (2-bit count, bounded by `MaxAnimAttacks` 3; per
  attack: target id, three raw WORDs, a bit, a WORD, 9-bit total
  damage, two BOOLs, a bit), animations 15–20/0x3d send the cast
  (spell id +0x210, caster id +0x810, spell-level-feat BOOL +0x225
  bit 4; animations 17–20/0x3d add the cast target: kind byte 1 = an
  object id, kind 2 = three floats when the target is gone, then
  DWORD +0x218). Transcribed from the stock writer
  (WriteGameObjUpdate_UpdateObject 0x5c7510/0x5c87f0/0x5c952e/
  0x5c881b/0x5c9f11/0x5c9fd0). Fixed the adoption's truncation test:
  a bare head still leaves the writer's 1-byte bit buffer, so
  animation 9's 2-bit count lands a field (3) before the attack
  entries truncate, while the cast bodies truncate at the first
  DWORD (2). No capture carries these animations; pinned by synthetic
  round-trip tests. +3 tests → 322/322.

## 0.32.3 — 2026-12-31
- M3.5 WP5 (work package still open). Adopted session #41's work (killed
  at the context ceiling before its tests ran): creature-update flag
  decodes 0x10 (transition-lookup bool), 0x200 (two 10-bit fields),
  0x20000 (associate-state word), 0x40000 (target object id), 0x80000
  (localized-or-custom string), 0x100000 (visual transform), 0x200000
  (+0x2b0 entry list), 0x400000 (+0x24c block, newest-client variant),
  0x800000/0x1000000 (resref-pair lists) — transcribed from the stock
  reader (5c8270) with sanity bounds `MaxUpdateEntries`/`MaxUpdateResRefs`
  (256). Dropped #41's animation-tail reorder: two capture-verified tests
  and the cap_2 decode pin the tail right after the animation head; the
  reorder truncated cap_2. +1 round-trip test pinning the new blocks'
  writer order; the two "undecoded flags stop" tests now use still-unknown
  bits (0x2000000/0x4000000). All 8 captures decode whole. +1 test →
  319/319. Verification gap: no capture exercises the new flags yet; the
  decodes match the transcription, not wire-verified data — capture them
  live when the stock harness allows.

## 0.32.2 — 2026-12-30
- M3.5 WP5 (work package still open). Adopted session #39's work (killed
  at the context ceiling before commit): the `G` GUI-panel command
  (0x47) — the `Q` quickbar panel decodes per
  `WriteGameObjUpdate_UpdateQuickbarItemUseCount` (0x5a6e40): changed
  button count (sanity bound `MaxQuickbarButtons`, 36), then per button
  slot, object type, item id, the raw low byte of the button's +0x50
  field, and the item's remaining active-property uses. Other panel ids
  stop with a reason. Class 19 joined `KnownClassLayouts` (sheet entry
  ends at the level byte — verified on the tackle dummy of the cap_2
  frame); unknown-class gap message reworded. The whole cap_2 frame
  (618 bytes, own-PC 0x4400, 0xD5FF player update, quickbar panel,
  tackle dummy create/appearance/update) now decodes `complete` —
  session #39's hand-pasted hex for it was corrupt (7 bytes dropped);
  regenerated from `cap_2.bin`. +3 tests → 318/318.

## 0.32.1 — 2026-12-30
- M3.5 WP5 (work package still open). Adopted session #38's work (killed
  at the context ceiling before commit): the looping-visual-effect diff
  body — per effect an op letter (`A`/`D`), the effect id, a beam target
  id + type byte when the id is a `visualeffects.2da` Type B/P row
  (`KnownBeamVfx`, read off the corpus DB), then the full
  `ObjectVisualTransformData` (identity BOOL, per entry ten
  float/int sub-blocks, short form stops after two ints). The captured
  automap frame (`capAutoMapWhole`) now decodes whole: 2 commands,
  `complete` — what read as a third command before was the 0x8 body
  misparsed as commands. New bound `MaxLoopingVfx` (256); a doubled
  count mismatch stops with a reason. +4 tests → 315/315.

## 0.32.0 — 2026-12-30
- Session wrapper: context-ceiling kill (`SESSION_CONTEXT_MAX=120000`,
  `session_run.sh` ends a session past it via `session_usage.py
  .last_context`); segment #31 grew to 261k context and billed 1,106.94
  credits in 29 minutes — metering verified against the raw transcript
  (111 glm-5.4 requests, 18.5M cached-read tokens; per-request cost climbs
  ~1 → ~15 credits as context grows). Flash promo in the rate table
  extended to 2027-01-31 (verified against the live counter).
- M3.5 WP5: adopted the stall-killed session's work and completed the
  creature `UpdLoopingVfx` (0x8) BYTE decode in the update path; fixed the
  two tests that asserted 0x8 stops undecoded; the captured automap frame
  now decodes through the 0x8 update (3 commands, stop at trailing bytes).
- Tests: 280+ pass standalone (`tests/legacy_objupdate_tests.nim` 38 OK);
  full `tests/all.nim` run green.

## 0.31.9 — 2026-12-30
- M3.5 WP5 (work package still open). Every remaining player-update `I`
  block, read from `WriteGameObjUpdate_PlayerUpdate` (0x5ab360): 0x2
  dword, 0x8 player state, 0x8000 three ints, 0x80 memorized slots, 0x10
  eight list pairs, 0x20 eight class spell lists, 0x40 spells per day,
  0x400 effect icons, 0x4 feats, 0x200 automap (three shapes), 0x100
  action queue, 0x800 abilities, 0x4000 spell-like abilities. 0x1000 has
  no block: it is set only by the first-update constant 0xD5FF. The
  blocks emit in the writer's order, not by bit number. `cap_2`'s
  `I` 0xD5FF and `cap_3`'s `I` 0x2A00 decode exact, so whole `cap_2`
  stops at the `G` GUI panel command and whole `cap_3` at the creature
  `U` 0x8 that follows. Flag 0x1's level-up tail is known from the
  disassembly but not decoded (not on live bytes). +8 tests → 311/311.

## 0.31.8 — 2026-12-30
- M3.5 WP5 (work package still open). The destroy command ends with a
  `BOOL` (the object is gone, or is in another area than the player's);
  the stock writer always sends it, but no complete capture had shown a
  destroy until now. Player update flag 0x2000 is the player's visibility
  list against its last update: a `DWORD` count with the dropped ids, then
  a count with, per new or changed node, an id and three `BOOL`s. With
  both, a whole captured frame (`cap_5`: position update, visibility
  list, destroy) parses byte- and bit-exact for the first time. The
  added-node records are read from the writer's disassembly and are not on
  live bytes yet. +1 test → 303/303.

## 0.31.7 — 2026-12-30
- M3.5 WP5 (work package still open). Three more creature `U` blocks, read
  from the stock writer's disassembly and its emission order confirmed by
  emulation: flag 0x400 hit points (`SHORT` current, two raw creature
  words, `SHORT` maximum); 0x10000 name (a flag, then the two localized
  name parts or one custom string); 0x4000 party status (five `BOOL`s, an
  object id with two localized names when the fifth is set, two `BOOL`s).
  The area-load frame's own-PC `U` 0x4400 parses on live bytes (HP 11 of
  11), so `cap_2` now stops at its next command, the player update `I`
  0xD5FF, which is not decoded. The 0x10000 block is not on live bytes
  yet. +4 tests → 302/302.

## 0.31.6 — 2026-12-30
- M3.5 WP5 (work package still open). The captured enter-area frame
  (`cap_0`: create + full appearance + the own PC's `U` 0x3967) now
  parses byte- and bit-exact. New creature `U` blocks, read from the
  stock writer's disassembly: flag 0x20 portrait (`WORD`; ids above the
  portrait table add a 16-byte resref, 0xfffe female / 0xffff male); 0x40
  (the animation tail sits inside this block, then `WORD`, `BYTE`,
  `WORD`, `BYTE` reaction, `BOOL`, plus an object id when the byte is 2);
  0x100 walk/run rates as raw floats; 0x800 damage level; 0x1000 class
  sheet (`WORD`, two strings, `BYTE`, `SHORT` ×2, `BOOL` ×2, `BYTE n` +
  class and level plus the bytes the class row asks for — a spellcaster's
  school, a domain class's two domains — from a caller-supplied table;
  only class 0, no extra bytes, is on live bytes); 0x2000 (id, `WORD`,
  `BOOL` ×3, the last for players of build 8193.31+). The animation tail
  is a path: `BYTE`, `WORD` count, and for a moving creature a flag with
  a float, then count × (x, y) points. Two corrections: the 0x40 block's
  leading `BOOL` is written for items only, and the lock `BOOL` of flag
  0x2 is creature-only. Flag 0x8000 is read before 0x800/0x1000/0x2000.
  An inexact bit buffer reports how many bits are left. +12 tests →
  298/298.

## 0.31.5 — 2026-12-29
- M3.5 WP5 (work package still open). The inventory slot add's item
  record is decoded, so the captured mask-0xFFFF appearance frame now
  parses in Nim up to the next command: base item, a body keyed by the
  base item's `ModelType` (the stock writer switches on that byte, which
  is not on the wire; only armor is verified on live bytes and an
  unknown base stops the parse), the visual-transform record, then the
  active item state (name, cost, flags, properties, ten trailing bytes).
  The equipment block (mask 0x100) was wrong: its count is the number of
  changed parts, nine or fewer go out as part + model and more as all 19
  models. The old `slot, model` reading only fit dummy-state emulation
  runs. Appearance bit 0x8000 is accepted as empty, as the live frame
  shows. +3 tests → 286/286.

## 0.31.4 — 2026-12-29
- M3.5 WP5 (work package still open). `parseGameObjUpdate` now decodes
  the creature `P` blocks that the captured mask-0xFFFF frame lays out
  byte-exactly, in the stock writer's emission order: 0x1 `WORD`;
  0x2/0x4/0x8/0x10/0x20/0x40/0x4000 `BYTE`; 0x80 `WORD`; 0x800/0x1000
  `DWORD`; 0x100 `BYTE n` + n × (slot, model); 0x2000 `WORD` + `INT`; and
  the 0x200 inventory list (`BYTE n`, then n entries opened by 'D' or
  'U'). An 'A' (slot add) entry stops at its item record, which is not
  decoded (+2 tests → 283/283). The harness decoder `capdec.py` works per
  flag bit now instead of sampling whole commands, which could not reach
  the live path through that many branches: block variants from
  single-bit runs, loops folded from call-site repeats, emission order
  from all-bits and pair runs, a backtracking walk with exact consumption.
  It reads `cap_0`'s 470 body bytes end to end; that frame's slot-add item
  record bits and `U` 0x4400 / `I` 0x2A00/0x2000 are still undecoded.

## 0.31.3 — 2026-12-29
- M3.5 WP5 (work package still open). Both "unexplained bytes" from
  0.31.2 are identified: the emulation harness now runs nested writers
  (`ObjectVisualTransformData::Write`, inventory-slot writers) and logs
  every write with its call site. The 8 bytes after the own PC's `A` are
  the visual-transform record (`INT n`, keys, `INT n` again, an entry
  per key on build 8193.35+ clients). The `U` flag 0x8000 "extra byte"
  was the bit buffer; that block is three `BOOL`s. `parseGameObjUpdate`
  decodes both (+2 tests → 281/281; `cap_6`/`cap_7` now decode to the
  exact end). Correction for the rest of the package: flag blocks go out
  in emission order, which is not call-site address order. New
  `order.py` derives it from multi-bit runs; the `P` creature order for
  mask 0xFFFF fits the capture and is recorded with a per-bit block
  decoder design in `formats/legacy-protocol.md` WP5.

## 0.31.2 — 2026-12-29
- M3.5 WP5 groundwork (work package still open). Previous segments
  tried to read the 8193.37.17 `GameObjUpdate` writers out of
  disassembly and stalled, so this adds
  `tools/legacy_spike/objupdate/`: the stock writer functions emulated
  in Unicorn with dummy objects, logging every `CNWMessage::Write*` call
  with its bit widths and constants, plus per-flag tables and a capture
  decoder (`setup.sh` makes the venv). Found this way: the command
  inventory (`A P U D I W`, `G`+panel, `M`+letter); update flag blocks
  go out in the writer's own test order, not ascending; orientation is
  a self-describing vector/facing pair. Landed
  `src/newnw/legacy_objupdate.nim` `parseGameObjUpdate`: framing for
  `A`/`P`/`U`/`D`/`I` (live-verified) and bodies for creature create,
  appearance names (mask 0x400), update flags 0x1 position / 0x2
  orientation / 0x4 creature block, player update flags 0x1; any other
  layout stops the parse with a reason. Whole captured frames still do
  not decode: nested writer helpers are stubbed by the harness and some
  bytes come from no logged `Write` call (`DEV_NOTES.md` #25). +6 tests
  (`tests/legacy_objupdate_tests.nim`, two captured live frames) →
  279/279. Docs `formats/legacy-protocol.md` WP5.

## 0.31.1 — 2026-12-29
- M3 gate soak fix. Attempt #3 failed at 5 h 16 m (37,902 cycles) with
  `move error: no_path` on both soak clients, each on the first move
  after an abrupt-drop reconnect. Cause: a `move` whose goal was the
  point the PC already stood on was answered `no_path`. After a drop
  there is no `bye`, so the PC keeps walking through the re-auth; when
  it reaches the target, the next cycle re-requests that same point.
  `world.moveRequest` now treats an at-goal move as an accepted no-op
  that cancels a move in progress, and a genuine rejection emits a
  `move_rejected` event with the requested goal and the PC position.
  Walkmesh ruled out on the real start area: every 5 mm stop on all 12
  soak move edges (2,442 positions) paths to every soak goal (29,304
  requests, none off-mesh). `formats/net-protocol.md` move/event text;
  `tests/worldserver_tests.nim` movement test now asserts the accepted
  no-op and the cancelled move. Attempt #3 output kept in
  `reports/soak-72h-attempt3-nopath/`; attempt #4 launched 2026-12-29
  05:31 EST as user unit `newnw-soak72` (due 2027-01-01 ~05:31 EST).

## 0.31.0 — 2026-12-29
- M3.5 WP4 legacy area payload decode + auxiliary handlers:
  `legacy_msg.parseAreaClientArea` now decodes the full
  `SendServerToPlayerArea_ClientArea` payload from `CNWSArea::
  PackAreaIntoMessage` — environment (moon/sun ambient/diffuse/fog colors,
  fog amounts, shadows/day-night, PvP, shadow opacity, fog distance,
  environment audio), ambient sound/music block, module time, tileset
  selector/dimensions/resref, extra node list, complete tile grid
  (Tile_ID/orientation/height/flags + main/source light bytes + anim loop
  bytes), area object list, map pins, sound objects
  (`CNWSSoundObject::PackIntoMessage`), placeable light lists, and trailing
  words. Added `GuiEvent_Disable` (0x35/0x02) builder/parser and
  `Device_EchoRequest`/`Device_EchoResponse` (0x36/0x02, 0x36/0x03)
  builder/parser. Live-verified against stock 8193.37.17 PRC8_Tester
  area001 (8x8, tileset `tno01`, 64 tiles, first Tile_ID 63 matching the
  ARE); +3 tests (`tests/legacy_tests.nim`); `legacy_probe` checks the
  area payload and parses device echo frames. Deferred to WP5: full
  GameObjUpdate 0x05/0x01 command stream (A/P/U/I/D field decode).

## 0.30.0 — 2026-12-29
- Grow natives on demand (PRC8_Tester load/round chain now runs 30 rounds
  with zero errors): `GetGameDifficulty` (513, default 2),
  `NWNXGetIsAvailable` (1151 -> 0), `FeetToMeters` (218), `AdjustAlignment`
  (201, `rules.nim`), `DestroyObject` (241, deferred to end of event-loop
  pass / sim-clock delay, `World.pendingDestroy`, protects module/area),
  `SetActionMode`/`GetActionMode` (736/735, `WorldObject.actionModes`),
  `GetMaster` (319), `GetAssociate` (364), `GetAssociateType` (748),
  `CreateObject` (243 via `space.createObjectFromTemplate`: creature/item/
  trigger/door/waypoint/placeable, fires creature OnSpawn), `CopyObject`
  (600: objects/items into owner inventory/new tag/optional locals),
  `GetNearestCreature`/`GetNearestCreatureToLocation` (38/226),
  `StoreCampaignObject`/`RetrieveCampaignObject` (602/603 JSON object
  records under campaign vtype 5, optional locals). `ExecuteScript` on a
  missing script is now a silent no-op; `fixture.nim` caches effective
  2DA sheet ids and cells (the `effective_twoda_sheets` view was ~0.13 s
  per lookup). 8 new tests; 270/270 pass; local fixture chain asserted
  error-free for 2 rounds in `world_tests.nim`. Deferred: reputation/
  perception criteria for GetNearestCreature (needs a faction model),
  CreateObject store/encounter/AOE/VFX types, CopyObject effects/contained
  items, campaign-object effects/action queues.

## 0.29.0 — 2026-12-29
- M3.5 WP3 in-world message handlers: added CExoLocString wire helpers to
  `src/newnw/legacy_cnw.nim`; `parseCharListResponse`,
  `parseAreaClientArea`, `inputDialog`, `parseDialogEntry` and
  `parseDialogReplies` in `src/newnw/legacy_msg.nim`; batched-datagram
  parsing plus persistent/fresh deflate streams in
  `src/newnw/legacy_frame.nim`; `requestCharacterList`, `enterModule` and
  the pinned BNVR build/rev version guard in
  `src/newnw/legacy_client.nim`. Live probe
  (`tools/legacy_spike/legacy_probe.nim`) reaches in-world play against
  stock `nwnxee/unified:build8193.37.17`: character select, enter
  area001, chat echo, dialog open on the shopkeeper + reply 0, and
  DriveControl movement (72,8 → 74,8). 9 new unit tests; 262/262 tests
  pass. Deferred: full Area_ClientArea tile/object decode, full
  GameObjUpdate command-stream parser, UI-config handlers, EE client ↔
  newnw server direction, relay/sign_pk.

## 0.28.0 — 2026-12-28
- M3.5 WP2 legacy transport crypto/frames + BNCS auth: vendored pinned
  LibHydrogen `471b749` (`vendor/libhydrogen/`) compiled into newnw;
  `src/newnw/legacy_crypto.nim` implements the XX handshake, `0x49` +
  conn-id secretbox envelope, the `pisd` zero-key platform identifier
  (correcting the old "H..." blob misread), and BNCS/BNCR/BNVS/BNVR
  builders/parsers; `src/newnw/legacy_frame.nim` implements the 12-byte
  frame header, raw-CRC16, ACK/NAK frames, 948-byte fragmentation and
  reassembly, and zlib compression (4-byte LE length prefix); +
  `src/newnw/legacy_client.nim` drives a live stock nwserver (handshake,
  login, framed char-list request/ACK). `tools/legacy_spike/legacy_probe.nim`
  passes live against `nwnxee/unified:build8193.37.17` (login ok build
  8193 rev 37 postfix 17; char-list response received). New
  `tests/legacy_transport_tests.nim` (10 tests); 253/253 tests pass.
  Deferred: char-list locstring parsing, select/enter/area snapshots
  (multi-frame response decode), dialog/UI-config/input live handlers.

## 0.27.0 — 2026-12-28
- M3.5 WP1 legacy protocol codec + message builders: implemented the
  stock 8193.37.17 CNWMessage two-stream codec in `src/newnw/legacy_cnw.nim`
  from the unstripped binaries (7-byte header with body-end offset, raw
  LE fixed-width fields, MSB-first trailing bit buffer with 3-bit header,
  unsigned/signed chunking for widths 1..64, float raw vs quantized,
  CExoString/CResRef/VOIDPtr/SHA1, 3-byte empty-message tags, bounds-checked
  reader). Added `src/newnw/legacy_msg.nim`: login requests/replies,
  char-list requests, module/area/play-module enter tags, walk-to-waypoint
  and drive-control input, chat talk/shout/whisper/tell/party/DM and
  server chat, and dialog reply builders with matching parsers.
  `tests/legacy_tests.nim` (23 tests, includes the documented chat frame
  byte-exact and hardcoded layouts); 243/243 tests pass. `formats/legacy-protocol.md`
  updated with the verified codec semantics and message table. Deferred:
  frame reassembly/compression, BNCS auth blob, CExoLocString/char-list
  response parsing, server dialog entry/replies.
- M3 gate soak: attempt #2 (tmux `soak72`, 0.26.0) was killed after 235 s
  (652 cycles, 0 errors) when segment #17's wrapper ended; relaunched
  attempt #3 in user systemd unit `newnw-soak72` (0.27.0) at 22:34 EST
  (`reports/soak-72h/`, due 2026-12-31 22:34 EST).

## 0.26.0 — 2026-12-28
- M3 soak client correlation fix: diagnosed the 53-min 72h-soak failure as
  a client race, not test-suite contention. `advance()` queues unsolicited
  area-delta `pkState` packets (no `accepted`) for in-world sessions, and
  `udpRequest` returned on the first packet whose kind was in `want`, so a
  delta arriving ahead of a move reply was mistaken for it. `Wire.request`
  now takes an `AcceptProc` matcher; move/chat exchanges keep reading past
  background deltas until the correlated reply (or timeout). Regression
  test in `tests/soak_tests.nim`; 220/220 tests.
- 72 h M3 gate soak relaunched clean in tmux `soak72` on lan-124
  (2026-12-28 22:08 EST, `reports/soak-72h/`); failed attempt #1 output
  kept in `reports/soak-72h-attempt1/`.

## 0.25.0 — 2026-12-28
- P0.6 legacy protocol spike against stock nwserver 8193.37.17 (local
  Docker, no NWNX): mapped the legacy transport in `formats/legacy-protocol.md`
  (old LibHydrogen XX handshake `BNK1`–`BNK4`, encrypted `0x49`+conn-id
  envelope with secretbox context `"player"`, 12-byte frame header with
  raw CRC-32 low-16/seq/ack/flags, CNWMessage major/minor bit-stream
  container, `BNCS`/`BNCR`/`BNVS`/`BNVR` login, legacy listing API).
  `tools/legacy_spike/` adds a spike client + pinned LibHydrogen build
  script (verified handshake, login accepted by stock server, and
  encrypted frame ACK/DATA exchange; BNCS auth blob still replayed from a
  reference capture). Verdict: **GO** for a scoped M3.5 minimal bridge;
  findings and open items in `reports/p0.6-legacy-protocol-spike.md`.
- M3 gate: 72 h soak launched in tmux session `soak72` on lan-124
  (`reports/soak-72h/`, ignored; healthy through 46 min / 4592 cycles),
  but terminated at ~53 min (3195 s, 5534 cycles) with failures
  `soak0/hero: move: no accepted state reply` and `soak1/hero: move: no
  accepted state reply` (`ok=false`; server metrics still showed 0 errors,
  inWorld 2 at last tick). Suspected contention from the full test suite
  running concurrently (test log written 21:55) or a soak move-reply
  timeout bug; relaunch after diagnosis. LAN co-op + final report open.

## 0.24.0 — 2026-12-28
- Oracle combat dual-run (M2.9 capture): `tests/fixtures/combat_probe/` holds
  the shared combat fixture (compiled NCS `nw_cp_main/attacked/damaged/death`,
  `nw_cp_duelist`/`nw_cp_target` UTC templates, `nw_cp_sword` UTI, `nw_cp.git`:
  8 duelist pairs with Fighter 5 / STR 20 / short sword, 5000 HP, plus a
  12-HP kill pair). `tools/oracle/combat_probe.sh` builds a minimal module
  from the PRC8_Tester seed (`combat_probe_build.py`), runs the pinned nwnxee
  image, normalizes and filters `NWNCOMBAT` events (`filter_events.py`) to
  `tests/corpus/PRC8_Tester/oracle_combat_probe.jsonl` (baseline: 18 rounds,
  291 attacks, 281 hits, 1 kill, 150 XP, 280 damage samples, 27 identifiable
  crits). `tests/stats_tests.nim` rebuilds the oracle `CombatStats` from the
  events, runs the same scripts/templates/GIT in a newnw world, and compares
  summaries with `combat_annotations.jsonl` tolerances (rounds/kills/XP
  exact; hit/crit counts and damage/round-damage distributions annotated for
  independent-PRNG sampling noise and the killing blow missing from oracle
  OnDamaged). The fixture script's `GetTotalDamageDealt` log is cross-checked
  against newnw `CombatStats` samples; strict comparison without annotations
  is verified to fail.
- Creature sheet/equipment loading from GIT/.utc: `applyCreatureSheet`
  (`space.nim`, shared with `spawnCreatureTemplateAt`) reads abilities,
  alignment, feats, class levels, race size (`Rules.sizeCategoryForRace`
  from `appearance.2da`), `HitPoints`/`CurrentHitPoints` (fallback
  `HP`/`CurrentHP`) and `Equip_ItemList` (`.uti` via `createItemFromUti`,
  equipped into the struct-id bit slot, feeding combat/AC aggregates).
  Creature GIT positions now read `XPosition/YPosition/ZPosition` +
  orientation vector (with `X/Y/Z`/`Bearing` fallback); `loadAreaObjects`
  takes `rules`.
- Fixed `GetDamageDealtByType` / `GetTotalDamageDealt` (combat natives
  344/345) to report the triggering damage event's applied damage (oracle
  OnDamaged semantics) via transient `CombatState.lastDamageTaken` /
  `lastDamageTotal`, instead of lifetime totals. Docs:
  `formats/oracle-log.md` (combat dual-run section), `formats/space.md`,
  `formats/combat.md`.

## 0.23.0 — 2026-12-28
- M3.3 soak harness + metrics/logs baseline:
  `src/newnw/metrics.nim` defines `ServerMetrics` counters and JSONL
  serializers (`metricsJson` snapshot incl. `rssKb`, `eventLine`). `GameServer`
  (`worldserver.nim`) counts packets in/out/malformed, sessions opened,
  auth ok/fail, enters, resumes, byes, disconnects, char creates, world
  messages (move/chat/DM), errors, send errors, world ticks/sim ms, PC
  saves/fails, and emits structured events (`auth_ok`, `auth_fail`,
  `char_create`, `enter`, `enter_failed`, `leave`, `bye`, `pc_save`,
  `malformed`, `send_error`, `recv_error`, `log`) via `onEvent`.
  `newnw server` gains `--metrics-file <path>`, `--metrics-interval <sec>`
  (default 60; startup + periodic + SIGINT/SIGTERM flush), `--log-file
  <path>` (JSONL events) and `--log-json` (JSONL stderr); clean shutdown on
  SIGINT/SIGTERM. Fixed a latent outbox cursor bug in `flushOutbox` (`let o =
  outbox[i]` dangled after `delete`) via `move` before delete.
  `src/newnw/soak.nim` adds the transport-agnostic soak client/driver: co-op
  phase (all clients in world, cross-client chat delivery + moves) and
  per-client connect/list/create/enter/move/chat/bye cycles with periodic
  abrupt-drop reconnect-resume cycles and area-snapshot checks; in-process
  router for tests, real UDP transport for CLI. `newnw soak --url ...
  --client account:password[:slot]` repeatable, `--cycles`/`--duration-s`
  (total budget split across clients), `--moves`, `--chats`,
  `--reconnect-every`, `--gap-ms`, `--timeout-ms`, `--no-create`,
  `--progress`; prints a `soak_report` JSON (exit 0/1/2).
  `tools/soak/run_soak.sh` provisions two soak accounts in a fresh state DB,
  runs server + client with metrics/log/progress files, and stops the server
  cleanly. Docs: `formats/net-protocol.md`, `formats/cli.md`. Baseline
  report `reports/soak-baseline.md` (30 s local loopback, PRC8_Tester, 71
  cycles, 0 errors/timeouts, flat RSS). Tests `tests/soak_tests.nim` (5);
  217/217 total. Deferred: 72 h wall-clock run + LAN co-op gate run.

## 0.22.0 — 2026-12-28
- M3.2 login/char select-create + world replication over the M3.1 protocol:
  `src/newnw/worldserver.nim` (`GameServer`) binds in-world sessions to a
  `World`: `selectChar` spawns a PC from the vault (`saveCharacter`/
  `importCharacter` in `save.nim`, new versioned `newnw-character` JSON
  vault document round-tripping sheet/combat/effects/inventory/items/
  properties/gold/locals/locations/quest log with handle remapping and
  walkmesh-snapped placement), `createChar` builds level-1 PCs via
  `Rules.newCharacter`+`addClassLevel` into the vault, `enter` carries the
  PC summary. Protocol kinds 14–22: `move` (walkmesh path intent),
  `state` (move ack, chunked area deltas, resume payload), `chat`/
  `chatMsg` (same-area say + forwarded world script logs), `dm`/`dmResult`
  (`where`, `goto`, `spawn`, `announce`, `heal`; dm/admin role gate),
  `area` (chunked area snapshot under the 1182-byte payload cap),
  `createChar`/`charCreated`. Disconnect/reconnect: `bye` saves+removes the
  PC; idle timeout saves and keeps the PC for the resume window; auth
  resume carries the binding and pushes state; `selectChar` reattaches the
  kept object or re-imports the vault doc. `GetPCPublicCDKey` native (369)
  exposes the presented CD-key public part from `EngineCtx.pcPublicKeys`.
  CLI `newnw server` gains `--root`, repeatable `--hak`, `--module-file`,
  `--user-dir`, `--speed` and the `pollWorldOnce` world-advancing UDP loop.
  Headless deploy: root `Dockerfile` (named `nwn-vendor` build context),
  `docker-compose.yml`, `docker/entrypoint.sh`; image build + container
  CLI/auth-only server startup verified. Specs synced:
  `formats/net-protocol.md`, `formats/accounts.md`, `formats/cli.md`; tests
  `tests/worldserver_tests.nim` (12) — 212/212 total. Deferred: inventory/
  equipment/dialogue/use intents from clients, module OnClientEnter/PC
  spawn hooks, visual-event/dialogue replication, generic payload
  fragmentation, transport crypto/rate limiting, `GetPCPlayerName`/
  `GetPCIPAddress`, periodic live-session PC saves.

## 0.21.0 — 2026-12-28
- M3.1 server loop, sessions, protocol and accounts:
  `src/newnw/cdkey.nim` ports the legacy EE `cdkey.ini` layout and nwserver
  `CDUtil` key scheme (alphabet, 8-char public part, base-26 CRC-32 check
  code, duplicate `#`-disabled entries, first-active-wins rule, SHA-1
  fingerprint) with reference vectors.
  `src/newnw/accounts.nim` adds the server-state SQLite DB (schema v1:
  `server_meta`, `accounts`, `identities`, `key_bans`, `vault`),
  PBKDF2-HMAC-SHA256 verifiers with calibrated iterations, salted
  challenge/proof login (HMAC transcript bound to session id, both nonces
  and account, constant-time proof compare, dummy challenge for unknown
  accounts), account/key bans enforced before credentials, vault slots,
  identity import/relink, and pluggable auth providers (`LocalAuth`,
  `ExternalAuth` with `required`/`fallback`).
  `src/newnw/protocol.nim` implements the newnw UDP control protocol v1
  (18-byte header + JSON payload, 1200-byte datagram cap, typed packet
  kinds and validation).
  `src/newnw/server.nim` implements the session state machine
  (`challenged → authenticated → in_world`) with hello/challenge/auth,
  char list/select (vault-backed), ping/pong, bye, per-session seq
  dedupe and endpoint binding, challenge TTL/idle timeouts, one session
  per account and reconnect resume of an in-world slot inside the resume
  window, plus the single-threaded poll loop (`pollOnce`/`openUdpServer`).
  CLI: `newnw account create|list|passwd|set-role|ban|unban|delete`,
  `newnw cdkey import|list|ban|unban`, `newnw server`.
  Specs: `formats/accounts.md`, `formats/net-protocol.md`;
  tests: `tests/cdkey_tests.nim`, `tests/accounts_tests.nim`,
  `tests/server_tests.nim`; `checksums` dependency added.
  Deferred: payload fragmentation, transport crypto, world attach and
  area replication (M3.2), `GetPCPublicCDKey` script visibility. 200/200
  tests.

## 0.20.0 — 2026-12-28
- M2.9 oracle stat comparison: `src/newnw/stats.nim` adds `CombatStats`
  (combat rounds, attacks/hits/misses/crits, kills, applied-damage samples,
  damage by type, per-round damage, XP deltas), `newnw-stats-v1` JSON
  round-trip, distribution summaries (mean, population stdDev, min/max,
  nearest-rank p10..p90, histogram bucket shares), annotated-tolerance JSONL
  parsing (`metric`/`abs`/`rel`/`side`/`reason`, prefix wildcards) and
  `compareSummaries`/`compareHistograms` with OK/FAIL per-metric reports.
  Wired into `World.stats` from `performAttack`/`combatTurn`/`applyDamage`,
  `EngineCtx.onXpGained` (GiveXPToCreature/SetXP) and journal final-entry XP;
  CLI `newnw stats compare`.
- Oracle dice probe dual-run: `tests/fixtures/stats_probe.nss/.ncs` (same
  compiled NCS in nwnxee oracle and newnw VM; 2000-sample d20 and 1d6+3
  distributions), `tools/oracle/stats_probe.sh` capture script,
  `tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl` baseline and
  `stats_annotations.jsonl` tolerances; `tests/stats_tests.nim` also covers
  the deterministic scripted combat fixture (ActionAttack/OnDamaged/OnDeath
  scripts, XP award, round/damage stats, seed reproducibility);
  `tests/rules_tests.nim` checks PRC8 Archivist (class 190) levels 1→20
  against BAB/save/HP/skill/feat/spell 2DA rows. `formats/oracle-log.md`
  documents the stats schema, tolerance format and probe workflow.
  162/162 tests.

## 0.19.0 — 2026-12-28
- M2.8 interaction: `src/newnw/interact.nim` parses DLG (`StartingList`,
  entries/replies, link conditions, node action/condition scripts, action
  params, EE `Quest`/`QuestEntry` hooks, `EndConversation`/`EndConverAbort`)
  and JRL (`module.jrl` categories/entries/`End` flag) GFF resources, with
  journal state helpers (quest states, override rules, final-entry XP once).
- World integration: dialogue runtime (`World.convs`, `chooseReply`,
  condition/action scripts as speaker with `GetPCSpeaker`, pause/resume,
  abort/end scripts, transcript + `lastConversation`, dialogue journal
  hooks), journal natives (`Add/RemoveJournalQuestEntry`,
  `GetJournalQuestExperience`), rest (`ActionRest` with 6 s schedule,
  `ForceRest`, effect stripping, `GetIsResting`, `GetLastPCRested`,
  `GetLastRestEventType`, module `Mod_OnPlrRest`), death/respawn (unified
  `handleCreatureDeath` via combat/effect kills, `Mod_OnPlrDying`/
  `Mod_OnPlrDeath`/`Mod_OnPlrRespawn`, `respawnPC`, `GetLastPlayerDied`,
  `GetLastRespawnButtonPresser`), henchmen/companions/familiars/summons
  (`Add/Remove/GetHenchman`, `Get/SetMaxHenchmen`, `SummonAnimalCompanion`,
  `SummonFamiliar` from `.utc` templates, `RemoveSummonedAssociate`),
  followers (`ActionForceFollowObject`, event-loop follower phase), plot
  flags (`SetPlotFlag`/`GetPlotFlag`) and speak natives; `loadModule` loads
  module player-event scripts and `module.jrl` and keeps the resource
  resolver; save/load persists quest logs, associate links, plot flags,
  `maxHenchmen` and module event slots. `formats/interact.md` added;
  `formats/world.md`, `formats/save.md` synced; `tests/interact_tests.nim`;
  148/148 tests.

## 0.18.0 — 2026-12-28
- M2.7 space: `src/newnw/space.nim` adds ASCII WOK/PWK/DWK walkmesh parsing
  (binary `BMC ` rejected), tileset `.set` parsing, area walkmesh composition
  from the ARE tile grid (10 m tiles, orientation, height, collinear-overlap
  adjacency across tile seams), A* pathfinding over walkable walkmesh faces
  with line-of-sight simplification, and GIT object loading for triggers,
  doors, placeables, waypoints and creatures (instance-over-template field
  merge, `.gic` static objects skipped, transition tag resolution).
- World integration: `World.spaces/cmdQueues/moves/triggersInside`, module
  load builds area spaces, loads `.git` objects, registers area heartbeats and
  records `Mod_Entry_*` as the start location; event loop adds space command
  queues and 100 ms movement ticks; movement (`ActionMoveTo*`, jump, facing),
  triggers (polygon enter/exit, `evTriggerEnter`/`evTriggerExit`, auto
  transitions), doors (open/close/lock/key/`OnFailToOpen`/`OnOpen`/`OnClosed`,
  `DoDoorAction`, `GetIsDoorActionPossible`, `GetBlockingDoor`),
  placeables (`Useable`, `ActionInteractObject`, `DoPlaceableObjectAction`,
  `OnUsed`), transitions (`Get/SetTransitionTarget`, `GetWaypointByTag`),
  area queries (`GetIsAreaInterior/Natural/AboveGround`, `GetAreaSize`,
  `GetStartingLocation`) and nearest-object queries. `formats/space.md`,
  `formats/world.md`, `formats/save.md` synced; save/load persists the new
  object space fields and start location (walkmesh spaces and movement/queue
  state remain derived/transient); `tests/space_tests.nim`; 134/134 tests.

## 0.17.0 — 2026-12-28
- M2.6 script bridge + save/BIC: `campaign.nim` adds the SQLite server-state
  campaign variable DB (int/float/string/location/JSON, delete/destroy,
  file or in-memory store, natives 589-601/1002-1003); locals complete
  (`DeleteLocal*`, location locals, JSON locals); location handles and
  position/facing/distance natives; user-defined events
  (`EventUserDefined`, `SignalEvent`, `GetUserDefinedEventNumber`,
  `GetCurrentlyRunningEvent`, `Get/SetEventScript`, `onUserDefined` slot).
- `save.nim` adds the versioned JSON save/load format (`newnw-save` v1)
  covering clock, objects, locals, characters, combat, effects, items,
  properties, inventory, gold, stores, locations and in-memory campaign
  snapshot (transient actions/queues excluded), plus `.bic` GFF character
  import into the runtime model with items/equipment/gold and CLI
  `newnw bic import`. `formats/save.md`, `formats/world.md`, `formats/cli.md`;
  fixtures `tests/fixtures/save_v1.json`, `tests/fixtures/char_sample.bic`;
  `tests/bridge_tests.nim`, `tests/save_tests.nim`; 118/118 tests.

## 0.16.0 — 2026-12-28
- M2.5 items/inventory: `src/newnw/items.nim` adds item sheets, inventory
  and equipment slots (`INVENTORY_SLOT_*`), `.uti` GFF template creation
  (`CreateItemOnObject` via the world resources resolver), item properties
  (`ItemProperty` six-field model, VM `vkItemProperty` for
  `ENGINE_STRUCTURE_4`, constructors/queries/Add/Remove/Tag, template
  binding vs copying, temporary expiry on the world event loop), equipment
  validation from `baseitems.2da` (`EquipableSlots`, BaseAC, cost, weight,
  stacking, weapon profiles) and equipment aggregates feeding combat/rules
  (AC, attack, damage, weapon enhancement/keen/haste, abilities, skills,
  saves, feats, immunity mask, resistance, immunity, DR).
- Stores/merchants and gold: gold natives, `OpenStore`/`GetStoreGold`/
  `SetStoreGold`/`SetStoreMaxBuyPrice`, `.utm` pricing defaults, markup/
  markdown buy/sell pricing with store inventory transfer, store gold and
  max-buy-price limits; item weight/value, stack/charge/flag natives,
  last-equipped/unequipped tracking, `GetWeaponRanged` uses the equipped
  weapon. `formats/items.md`; `formats/world.md`, `formats/combat.md`,
  `formats/characters.md` synced; `tests/items_tests.nim`; 102/102 tests.

## 0.15.0 — 2026-12-28
- M2.4 effects system: `src/newnw/effects.nim` adds script-visible effect
  handles (`vkEffect`/`nkEffect`/`nrEffect` VM value type for
  `ENGINE_STRUCTURE_0`), template constructors and applied instances,
  durations (instant/temporary/permanent, sim-time expiry), regeneration
  ticks, stacking keys with subtype priority (Unyielding > Extraordinary >
  Supernatural > Magical), linked effect groups with shared link ids,
  subtype persistence helpers (rest removes Magical+Extraordinary, dispel
  removes Magical), `effecticons.2da` icon resolution, and the EE effect
  natives (constructors, modifiers, `ApplyEffectToObject`/
  `ApplyEffectAtLocation`, `RemoveEffect`, iteration and queries through
  `GetEffectType(effect, bAllTypes)` etc.).
- Stat integration: `EngineCtx` derived effect aggregates feed `CombatState`/
  `Character` (AC, attack, damage, saves, ability/skill bonuses, immunity
  mask and gating, per-type resistance/immunity, DR, temporary hit points);
  instant damage/heal/death/resurrection/visual outcomes execute through
  combat helpers; event loop processes effect expiries/ticks between combat
  and heartbeats (and stops at effect event times). `formats/effects.md`;
  `tests/effects_tests.nim`; 92/92 tests.

## 0.14.0 — 2026-12-28
- M2.3 combat core: `src/newnw/combat.nim` adds deterministic SplitMix64 RNG
  (`Random`, `d2`..`d100`), BAB/STR-or-DEX/size attack bonus, AC with armor/
  shield/natural/deflection/dodge/misc + capped DEX, attack resolution
  (natural 1/20, crit range/confirmation/multiplier), iterative attacks by
  BAB, saving throws (natural 1/20, immunity returns 2), skill checks,
  damage mitigation (percent immunity, per-type resistance, physical DR
  bypassed by weapon power), death/heal bookkeeping and `baseitems.2da`
  weapon profiles. `CombatState`/weapon/AC/effect-hook types and combat
  event script slots (`onAttacked/onDamaged/onDeath`) live in `natives.nim`;
  `World` owns the deterministic RNG and runs combat turns in the event loop
  (delayed -> actions -> combat -> heartbeats), with initiative order,
  target death ending combat, retaliation and event scripts; `startCombat`/
  `endCombat` exposed.
- Combat natives: `Random`, `d2`..`d100`, `ActionAttack`,
  `FortitudeSave`/`ReflexSave`/`WillSave`, `GetAC`, `GetIsImmune`,
  `GetAttackTarget`, `GetIsInCombat`, `GetAttemptedAttackTarget`,
  `GetDamageDealtByType`, `GetTotalDamageDealt`, `GetLastDamager`,
  `GetLastKiller`, `GetIsWeaponEffective`, `GetWeaponRanged` (0 stub),
  `GetChallengeRating`, `GetCurrentAction`, `GetIsSkillSuccessful`,
  `SetBaseAttackBonus`, `SetIsDestroyable`; HP/death/BAB natives now consult
  combat state. `formats/combat.md`; `tests/combat_tests.nim`; 81/81 tests.

## 0.13.0 — 2026-12-28
- M2.2 characters/classes: `src/newnw/rules.nim` loads races, classes,
  skills, feats and spells from 2DA sheets through the live resman stack
  (base + haks + module + override; no baked tables, no class-count or
  class-id caps — PRC8's 255-row classes.2da and prestige spell columns work
  as-is). Character sheets live in `EngineCtx.chars`; deterministic
  level-up (`addClassLevel`) applies HP, skill points, skill/feat picks,
  feat slots (normal, racial first-level, class bonus tables), auto-granted
  racial/class feats, ability increases every 4th level, and spell
  gain/known tables; XP thresholds `500*L*(L-1)` with `levelForXp`.
- Character natives (IDs/arg counts from base nwscript.nss): hit points,
  racial type/subrace/size, abilities/modifiers, alignment, class/level
  queries, feats/skills, BAB and saves, XP, gender, death,
  SetCurrentHitPoints; neutral defaults for sheet-less creatures.
  `World` installs them with a `Rules` instance and the fixture runner
  builds rules from its resman stack. `formats/characters.md`;
  `tests/rules_tests.nim` (70/70 total).

## 0.12.0 — 2026-12-28
- M2.1 world/time foundation: `src/newnw/world.nim` (game clock with
  module.ifo calendar/dawn/dusk/rate, rounds of 6 s, deterministic event loop
  with delayed commands, per-object action queues and heartbeats, sim clock
  injected into VM and object model, module/area load from `module.ifo`),
  world object model additions in `natives.nim` (area residency and tag
  indexes, destroy/move, commandable action queues, area iteration,
  GetFirst/NextObjectInArea, GetObjectByTag fix, invalid-object raw fix),
  clock/time natives (SetCalendar/SetTime/GetTime*/GetIsDay/Night/Dawn/Dusk)
  and DelayCommand (#7), AssignCommand (#6), ActionDoCommand (#294),
  Set/GetCommandable (#162/#163).
- VM actions now match the official compiler: `STORE_STATE` does not push a
  value on the stack; it saves the action frame in the VM and the native
  with an `nkAction` parameter consumes it (`compile-time` action params
  "aren't stored on the stack"). Nested `ActionDoCommand(DelayCommand(...))`
  and capture-time locals verified against official-compiler bytecode
  (`tests/fixtures/compiler_actions.ncs`).
- Fixture runner loads the module and advances `--rounds N`; real PRC8_Tester
  module loads 21 areas and ticks two rounds. `formats/world.md` documents
  the newnw-defined event-loop order. Tests: `tests/world_tests.nim`
  (59/59 total).

## 0.11.1 — 2026-12-28
- Ported cyber_game scripted-session scheduling to `Tools/`:
  `session_chain.sh`, `session_due.sh`, `session_run.sh`, `session_stop.sh`,
  `session_lib.sh`, `session_usage.py`, `zai_quota.sh`, `segment_gate.sh`,
  `segment_prompt.md`, `newnw-sessions.{service,timer}`; **5-min gap**
  (`SESSION_GAP_S=300`), Z.ai lane first when quota GO/off-peak, OpenCode Go
  (deepseek-v4.1-flash) lane during Z.ai peak/closed within its meters;
  backstop hourly timer; state in gitignored `Saved/`.
- TODO converted to checkbox open-items consumed by the scheduler; DEV_NOTES
  documents the procedure. Removed the earlier 30-minute ZCode automation
  (CronCreate cannot chain scheduled work).

## 0.11.0 — 2026-12-28
- M1.5 fixture assertions: `src/newnw/host.nim` (ScriptHost with resource
  `ExecuteScript`, logging native WriteTimestampedLogEntry=560, no-ops for
  SendMessageToPC/FloatingTextStringOnCreature, 2DA lookup hook via content
  DB, graceful stop at unimplemented natives), `src/newnw/fixture.nim`
  (assertions loader, PRC8 hak path helper, script resolver, fixture run),
  `tests/corpus/PRC8_Tester/assertions.json` (entry `hif_onmoduleload`,
  covered event `PersonalSwitch Running`).
- CLI: `newnw fixture run --assertions <json> [--root] [--hak-dir]
  [--module] [--entry] [--two-da-db] [--oracle-log] [--jsonl]`; filters both
  sides to covered_events and diff status clean/DIFF.
- Verified: OnModuleLoad chain `hif_onmoduleload -> ExecuteScript(prc_onmodload)
  -> WriteTimestampedLogEntry` produces `PersonalSwitch Running`; oracle
  smoke log covered diff clean (oracle=1 newnw=1, exit 0); stops next at
  DelayCommand (#7) — next native on demand. Tests (`tests/fixture_tests.nim`)
  env-gated; 38/38 total. M1 complete (5/5).

## 0.10.0 — 2026-12-27
- M1.4 oracle harness: `src/newnw/oracle.nim` (NWNX redirector log
  normalization mirroring normalize.py, JSONL annotations
  `{contains,side,reason}`, LCS event diff), `src/newnw/runner.nim`
  (`runNcs*` with default module/area + V1 natives, `eventsJsonl`).
- CLI: `newnw script run <file.ncs> [--jsonl]` and
  `newnw verify --ncs <file.ncs> --oracle-log <path> [--annotations <path>]`
  (status clean/DIFF, exit 0/1/2).
- Verified: synthetic clean verifies exit 0; mismatch reports `- oracle:`/
  `+ newnw:` and exit 1; annotations filter tolerated diffs; normalized
  real oracle smoke log diff shown. Tests (`tests/oracle_tests.nim`):
  normalization, annotations, diff, runner end-to-end. 37/37 total.

## 0.9.0 — 2026-12-27
- M1.3 native surface v1 (`src/newnw/natives.nim`): `EngineCtx` object
  registry (module/area/creature/placeable/door/trigger/waypoint/item),
  event context + `runEvent`, 31 builtin natives keyed by nwscript.nss IDs:
  PrintString/Float/Integer/Object logging, GetArea/GetModule/GetTag/GetName/
  GetResRef/GetIsPC/GetIsObjectValid/GetObjectType/GetFirstPC/GetNextPC,
  GetEntering/Exiting/SpellTarget/PCSpeaker/LastAttacker/LastOpenedBy/
  ClosedBy, object locals (int/float/string/object get/set), IntToString/
  StringToInt.
- M1.3 builtin miner (`tools/miner/mine_builtins.nim` →
  `reports/builtin-frequency.csv`): scans 44,608 corpus `.ncs` + 4,573 PRC8
  hak `.ncs` (49,181 files, 0 failures), 14,774,293 ACTION calls, 975 distinct
  builtins; top: GetHasFeat, GetLevelByClass, IntToString, GetLocalInt,
  SetLocalInt; logging natives: PrintString #246, PrintInteger #936.
- Tests (`tests/natives_tests.nim`): logging natives, object queries, locals
  get/set/defaults, event dispatch + event-arg natives, conversions. 33/33.

## 0.8.0 — 2026-12-27
- M1.2 NWScript VM core (`src/newnw/nwvm.nim`): 4-byte-slot stack with
  SP/BP relative offsets, values (int/float/string/object/location/vector),
  full opcode execution (arithmetic/comparison/logic/shifts, stack
  copy/assign/MOVSP/INC/DEC/SAVEBP/RESTOREBP/DESTRUCT, jumps/JSR/RET,
  STORE_STATE, ACTION dispatch), globals/locals script state, entry-offset
  execution, injected engine clock, explicit native registry (arg kinds /
  return kinds), and sandbox resource limits (step/stack/call-depth).
- Tests (`tests/vm_tests.nim`): arithmetic/logic/shifts, stack ops,
  branches/subroutines, native dispatch + return kinds + injected clock,
  limit enforcement, state globals/locals/STORE_STATE, and a real compiled
  script (`clickforgold.ncs`) running against stub natives. 28/28 tests.

## 0.7.0 — 2026-12-27
- M1.1 NCS bytecode loader + typed instruction decode (`src/newnw/ncs.nim`):
  `loadNcs`/`loadNcsFile` frame instructions via neverwinter `nwasm` (optional
  `NCS V1.0` header, 13-byte body offset), decode every opcode into `NcsOp`
  (constants I/F/S/O/ENGST2/ENGST7, jumps, STORE_STATE, MOVSP, ACTION command
  + param, stack copy/assign, INC/DEC, DESTRUCT, struct-compare, simple ops);
  truncation raises `ValueError`.
- Tests (`tests/ncs_tests.nim`): synthetic per-opcode coverage over all 45
  opcodes, constants/control/stack/struct operand checks, header/truncation
  errors, and all 51 `.ncs` from the local PRC8_Tester extract load cleanly.
  20/20 tests total.

## 0.6.0 — 2026-12-27
- M0.6 corpus prep + full-corpus import + feature audit; **M0 complete**.
- Fixed manifest Windows-path regex (URLs were counted; real count 10 cfg
  files, not 47); manifest adds `has_src`, `mod_targets`, `buildable`.
- `tools/corpus/build_modules.py` → `reports/corpus-build.json`: 61 modules
  built from 41 projects (1,505.5 MB), 10 nasher.cfg Windows include paths
  patched to the local PRC8 include dir, 4 source failures (missing
  `Mod_StartArea`: Alangara, Ancordia, AOC, BeyondTheCage).
- `tools/corpus/import_corpus.py` → `reports/corpus-import.json`:
  63 modules imported (61 built + HoS_PRC8 + Underworld 2), 0 failures,
  0 resource errors. `data/db/corpus.sqlite`: 324,022 resources, 96,032 GFF
  objects, 42,677 TLK strings, 601 2DA sheets (base), integrity ok.
- PRC8 fixture gate DB `data/db/prc8.sqlite`: 128,494 resources, 18,905 GFF,
  26,431 TLK strings, 0 errors; 255 classes (matches `nwn`), Hexblade
  hit die 10 / BAB 1..6 from `v_classes_bab` (`reports/m0-gate-prc8.md`).
- `tools/corpus/feature_audit.py` → `reports/corpus-feature-audit.{md,json}`:
  136,435 nss; NUI in 50 projects (94,672 refs), NWNX_* 55, Get2DAString 63;
  corpus assets 60,809 mdl / 26,136 tga / 6,284 dds / 3,378 plt / 2,022 wav /
  44 bmu. Findings in `reports/import-report.md`.

## 0.5.0 — 2026-12-26
- M0.5 CLI + query surface (`src/newnw/dbcli.nim`, `formats/cli.md`):
  `query`, `db info`, `layers list|show|enable|disable`, `dump
  twoda|tlk|gff`; `import --rebuild` alias; session-effective dump views.
- Tests (`tests/dbcli_tests.nim`): layer ref resolution, counts, 2DA TSV
  reconstruction with `****`, disabled-layer exclusion (15/15 total).
- Verified on base+module DB and TLK DB: schema 1/integrity ok, 100,149
  resources / 6,787 GFF, v_classes query, 2DA dump matches nwn, TLK strref
  12336 text, GFF JSON dump, enable/disable session toggle.

## 0.4.0 — 2026-12-26
- M0.4 importers (`src/newnw/importer.nim`): `importStack` fills resources,
  `twoda_sheets`/`twoda_cells`, `tlk_strings`, `gff_objects` + typed core
  rows; per-layer signature skip/replace; transactions; per-resource errors.
- `twoda_sheets.default_value` added; empty/`****` cells stored NULL.
- CLI: `newnw import --root … [--userdir] [--hak] [--module] [--dirs]
  [--db] [--force]`.
- `readTwoDASafe` fallback for neverwinter 2.1.1 crash on all-empty 2DAs.
- Verified: base import 99,857 resources / 6,599 GFF / 601 2DA sheets /
  280,123 cells / 0 errors / ~17 s; re-import skips unchanged; PRC8_Tester
  module 292 resources / 188 GFF / 0 errors; custom `prc8_consortium.tlk`
  26,431 strings; GFF JSON equals `nwn gff` output; `v_classes_bab` returns
  Barbarian BAB 1–5 from base data. Report:
  `reports/import-check-2026-12-26.md`.

## 0.3.0 — 2026-12-26
- M0.3 content DB schema v0 (`src/newnw/contentdb.nim`, `formats/content-db.md`):
  SQLite with WAL/foreign_keys, `schema_version = 1`, `content_layers`,
  `resources`, `gff_objects` + typed core tables (`module_ifo`, `area_are`,
  `area_git`, `utc`, `uti`, `utp`, `utd`, `utm`, `ute`, `uts`, `utw`, `dlg`,
  `jrl`, `fac`), `twoda_sheets`/`twoda_cells` keeping original row indices and
  column names, `tlk_strings`, `session_layers`.
- Session views: `effective_resources`, `effective_twoda_sheets`,
  `v_classes`, `v_classes_bab` (highest-priority enabled layer wins).
- Tests (`tests/contentdb_tests.nim`): init/integrity/version mismatch,
  classes→`cls_atk_1` BAB join, override priority + session toggle, GFF
  typed/TLK roundtrip, cascade deletes.

## 0.2.0 — 2026-12-26
- M0.2 layered resman stack (`src/newnw/layers.nim`): base key/bif, haks
  (listed order, later wins), module, system ovr (root + lang), user
  override, development; priority order + per-layer SHA-1 content signature
  and source date (`formats/resman.md`).
- `newnw resman stats` now builds the stack: new options `--userdir`,
  `--hak`, `--module`, `--no-sysovr`; `--dirs`/`--erfs` map to override dirs
  and hak layers; prints layers before counts.
- Tests: priority (later hak wins, override beats hak), signature stability
  and content sensitivity, user override shadows `data/base classes.2da`.
- Verified: base parity 99,857; base + 10 PRC8 haks + `PRC8_Tester.mod` =
  126,289 resources.

## 0.1.0 — 2026-12-26
- Project skeleton: `newnw.nimble`, `nim.cfg`, `src/newnw.nim` CLI with
  `resman stats --root <dir>` (total, per-extension histogram, containers).
- Verified parity with `../nwn/bin/nwn resman grep --all` on `data/base`:
  99,857 resources, 25 types (histogram identical after CR strip).
- Tests: `tests/all.nim` (synthetic resman fixture + `data/base` parity).
- Tools: `tools/corpus/manifest.py` → `reports/corpus-manifest.json`
  (77 corpus dirs classified: 4 built_mod, 46 nasher_project, 26 source_only,
  1 prc8-source; 10 Windows include paths — earlier count of 47 was a regex
  false-positive on URLs, fixed in 0.6.0; 57 READMEs mention CEP).
- Reports: `reports/fixture-check.md` — `PRC8_Tester.mod` deps verified
  (10 PRC8 haks + `prc8_consortium.tlk` present in local EE user data).
- `tools/corpus/prc8_artifacts.py` → `reports/prc8-artifacts.json`: 11/11
  required PRC8 artifacts present (787.5 MB, sha256 recorded) + 13 extra
  PRC8 merge haks present.
- `reports/asset-census.md`: data/base = 236 MB, art present, no
  audio/movies/SEF/VIS; local GOG EE archive fails resman load (key/bif
  mismatch on tileset_tcm02.bif) → consistent full EE data set required
  before V0.
- Oracle (P0.5): `formats/oracle-log.md`, `tools/oracle/normalize.py`,
  `tools/oracle/run_smoke.sh`; pinned `nwnxee/unified:build8193.37.17`
  (digest 47bc9e7e…); `PRC8_Tester` boots headless in container, two runs
  normalize to an identical 4-event stream.
