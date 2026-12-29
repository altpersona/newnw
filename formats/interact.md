# newnw interaction model (M2.8)

Dialogue (`DLG `), journal (`JRL `), rest, death/respawn, henchmen,
familiars/summons and followers. Implementation: `src/newnw/interact.nim`
(parsers + state helpers), `src/newnw/world.nim` (runtime + natives),
`src/newnw/effects.nim` (death callback for effect kills),
`src/newnw/save.nim` (persistence). Tests: `tests/interact_tests.nim`.

## Format parsing (`interact.nim`)

### DLG (`parseDlg`)

GFF file type `DLG `. Parsed fields:

- Top level: `EndConversation` (resref, run on normal end), `EndConverAbort`
  (resref, run when aborted), `StartingList` (links), `EntryList` (entries),
  `ReplyList` (replies).
- Link structs (`StartingList`, entry `RepliesList`, reply `EntriesList`):
  `Index` (dword into EntryList/ReplyList), `Active` (condition script
  resref; empty = always true).
- Entry/reply nodes: `Text` (CExoLocString stored text), `Script` (action
  script resref), `Active` (condition script resref), `Speaker` (entries),
  `ActionParams` (list of `Key`/`Value` strings), and EE journal hooks
  `Quest` (plot id, CExoString) + `QuestEntry` (int).
- Script resrefs are lowercased. TLK strrefs resolve empty without a talk
  table (same as the rest of the runtime).

### JRL (`parseJournal`)

GFF file type `JRL ` (module resource `module.jrl`). Fields: `Categories`
list of `{Name (plot id), Priority, XP, EntryList}` where each entry is
`{ID, Text (CExoLocString), End (byte/word)}`. `module.jrl` is read during
`loadModule` into `World.journal`; the per-creature quest state is separate
(`World.questLogs`).

## Conversation runtime

- State: `World.convs[pcId] = ConvState` (one active conversation per PC);
  the most recently ended conversation is kept in
  `World.lastConversation` (including its `lines` transcript). Parsed DLGs
  are cached in `World.dlgCache` and loaded through `World.resources`
  (`<resref>.dlg`).
- **new engine semantics**: node progression is explicit rather than UI
  driven. `startConversation` / `ActionStartConversation` /
  `BeginConversation` present the first passing entry; when an entry has
  selectable replies the state waits with `waitingChoice = true` and the
  embedding (client/test) calls `World.chooseReply(pcId, choice)` with the
  0-based index in `ConvState.replies` (reply indices in link order).
- Scripts run with `OBJECT_SELF` = dialog owner (`speakerId`),
  `GetPCSpeaker()` = the PC, and event kind `evConversation`; they are
  charged against the event burst budget. A missing condition script
  records a host error and reads false; a missing action script records an
  error and is skipped; a missing dialogue records `dialog not found` and
  fails the start.
- Entry presentation: run node `Script`, apply `Quest`/`QuestEntry`
  (journal state on the PC, override allowed), append the non-empty text to
  `lines` as the speaker, then evaluate entry `RepliesList` links in order
  (link `Active` and reply node `Active` must both pass when non-empty).
  With no selectable replies the conversation ends normally.
- `chooseReply`: run reply `Script`, apply reply journal hook, append the
  reply line as the PC, then evaluate the reply's `EntriesList` links in
  order; the first passing entry is presented, none ends the conversation.
- `endConversation(pcId, abort)`: removes the state, runs `EndConverAbort`
  or `EndConversation` as the speaker/PC, and stores `lastConversation`.
- Starting a new conversation for a PC already in one aborts the old one
  (`EndConverAbort`) first. Starting from two PCs swaps to the first as PC,
  the second as speaker; without any PC the start fails.
- `ActionPauseConversation` sets `paused`; no-available-reply ending is
  deferred (`pendingEntry = -1`) and a reply's next entry is stored in
  `pendingEntry`. `ActionResumeConversation` clears `paused` and continues
  the pending end or entry. Replies cannot be chosen while paused.
- Dialogue ignored start (`ActionStartConversation(..., bIgnoreStartNode)`
  or explicit `startConversation(..., ignoreStart = true)`) presents entry 0
  without evaluating starting-link conditions.

| ID | Native | Notes |
|---:|---|---|
| 204 | `ActionStartConversation` | (oObjectToConverseWith, sDialogResRef, bPrivateConversation ignored, bIgnoreStartNode); empty resref uses the speaker's `onConversation` (UTC/GIT `Conversation` field) |
| 255 | `BeginConversation` | (sResRef, oObject); speaker = OBJECT_SELF, target = oObject (self = first PC when oObject is self/OBJECT_SELF) |
| 205 / 206 | `ActionPauseConversation` / `ActionResumeConversation` | pause/resume the actor's conversation |
| 445 | `IsInConversation` | true for either participant of an active conversation |
| 238 / 254 | `GetPCSpeaker` / `GetLastSpeaker` | last speaker = most recent line's speaker object |
| 417 | `SpeakOneLinerConversation` | starts a conversation on self with oTarget (first PC if invalid) |
| 221 / 39 | `SpeakString` / `ActionSpeakString` | log `<tag>: <text>` (tag falls back to name/resref) |
| 691 / 240 | `SpeakStringByStrRef` / `ActionSpeakStringByStrRef` | log `<tag>: #<strref>` (no talk table at runtime) |

## Journal and quests

- `World.questLogs[creatureId] = QuestLog{states: plotId -> state,
  xpAwarded: seq[plotId]}`; `World.journal` holds the `module.jrl`
  categories.
- `AddJournalQuestEntry` (367, 6 args: plotID, state, oCreature,
  bAllowOverrideHigher, bAllPartyMembers, bAllPlayers): requires a matching
  category and entry ID. Lower states do not override higher states unless
  allowed; re-adding the same state is a no-op. Targets are oCreature
  (OBJECT_SELF default, creatures only) plus all PCs when either party flag
  is true (no separate party model — all PCs).
- Quest XP: the category `XP` is awarded to the target's `Character.xp`
  once per plot when the state is the final entry. A final entry is one
  flagged `End`; if no entry in the category has the flag, the highest
  entry ID is final. `xpAwarded` prevents double awards across overrides
  and removals.
- `RemoveJournalQuestEntry` (368, 4 args) deletes the state (targets as
  above); `xpAwarded` is retained.
- `GetJournalQuestExperience` (384) returns the category XP from
  `World.journal`, 0 when unknown.

## Rest

- `RestMs = 6000` sim ms (new engine constant). `ActionRest(bInterrupt)`
  starts a rest: a PC/creature in combat with interrupt = TRUE is cancelled
  immediately (`RestEventCancelled` = 2); otherwise completion is scheduled
  at `simMs + RestMs` (`RestEventStarted` = 0, recorded in
  `World.restDue`).
- Completion (`processRests` in the event loop pass, and an advance stop
  time): dead or in-combat creatures are cancelled (2); otherwise
  `removeEffectsForRest` strips magical/extraordinary effects, negative HP
  is healed to max, and `RestEventFinished` = 1 fires.
- Module event scripts `Mod_OnPlrRest` run for PCs with
  `evPlayerRest`, module as OBJECT_SELF, charged to the burst budget;
  `World.lastPCRested` is the PC, `World.lastRestEventType` the last event
  type (`RestEventInvalid` = 3 before any event).
- `ForceRest(oObject)` completes immediately (ignores combat), removes
  pending rest, strips magical/extraordinary effects, heals to max and
  fires `RestEventFinished` for PCs.
- `GetIsResting` (505), `GetLastPCRested` (506), `GetLastRestEventType`
  (508).

## Death and respawn

- Death notification: `EngineCtx.onCreatureDied` is invoked by effect
  kills (`EffectDamage`, `EffectDeath`, negative regeneration ticks) and
  `performAttack` calls the same handler directly after `OnDamaged`, so
  hook order stays `attacked -> damaged -> death`.
- `handleCreatureDeath`: deletes pending rest/follow state, runs the
  creature's `onDeath` script with `evCreatureDeath` (killer as other
  object), and for a PC records `World.lastPlayerDied`, runs module
  `Mod_OnPlrDying` (`evPlayerDying`), then, if still dead, `Mod_OnPlrDeath`
  (`evPlayerDeath`). Module scripts run with the module as OBJECT_SELF;
  `GetLastPlayerDied` (291) returns the PC.
- `respawnPC(pcId)` (engine API, used by future client respawn button):
  only for a dead PC; records `World.lastRespawnPresser`, raises to full
  HP, jumps to `EngineCtx.startLocation` (firing area/trigger hooks) and
  runs `Mod_OnPlrRespawn` (`evPlayerRespawn`). `GetLastRespawnButtonPresser`
  (419) returns the PC.
- Module script slots are read from `module.ifo`: `Mod_OnPlrDeath`,
  `Mod_OnPlrDying`, `Mod_OnPlrRest`, `Mod_OnPlrRespawn`.

## Henchmen, companions, followers and plot flags

- Associate link lives on the object: `WorldObject.masterId` and
  `WorldObject.associateType` (`AssocNone` 0, `AssocHenchman` 1,
  `AssocAnimalCompanion` 2, `AssocFamiliar` 3, `AssocSummoned` 4).
- `AddHenchman(oMaster, oHenchman)` (365) links (and sets a follow rule at
  2 m); `RemoveHenchman` (366) clears; `GetHenchman(oMaster, nNth)` (354)
  returns the nth henchman in object-id order; `GetMaxHenchmen` (747) /
  `SetMaxHenchmen` (746) read/write `World.maxHenchmen` (default 1, advisory
  — `AddHenchman` does not enforce it).
- `SummonAnimalCompanion` (334) / `SummonFamiliar` (335) resolve the
  template resref from the master's string local `newnw_animal_companion` /
  `newnw_familiar`, replace any existing associate of the same kind, spawn
  `<resref>.utc` 1 m east of the master with tag/name/HP/race/classes and
  script slots from the template (`HP`, `CurrentHP`, `ClassList` with
  `Class`/`ClassLevel`), and attach a 2 m follow rule toward the master.
  Missing/invalid templates record a host error and summon nothing.
- `RemoveSummonedAssociate(oMaster, oAssociate)` (503) destroys the
  associate when its master matches. `GetIsPossessedFamiliar` (714) returns
  0 and `UnpossessFamiliar` (715) is a no-op (no possession system).
- `ActionForceFollowObject(oFollow, fFollowDistance)` (167) sets a follow
  rule; the event loop's follower phase (`processFollowers`) starts a walk
  toward a target in the same area for an idle follower farther than
  `max(followDistance, 1.0)` m. Missing targets are dropped.
- `SetPlotFlag(oObject, n)` (456) / `GetPlotFlag(oObject)` (455) set/read
  `WorldObject.plot`.
- `GetMaster(oAssociate)` (319) returns the associate's `masterId` when that
  master still exists, else `OBJECT_INVALID`; defaults to `OBJECT_SELF`.
  `GetAssociateType(oCreature)` (748) returns `associateType` when the
  creature has a master, else `ASSOCIATE_TYPE_NONE` (0).
  `GetAssociate(nType, oMaster, nTh)` (364) returns the nth (1-based)
  creature with that `associateType` and master in object-id order.

## Persistence

`saveWorld`/`loadWorld` persist the object `plot`, `masterId` and
`associateType` fields, `questLogs` (`states` map + `xpAwarded` list),
`maxHenchmen`, and the module player-event script slots (`moduleEvents`).
Active conversations, transcripts, pending rests and follow rules are
transient; the `module.jrl` definitions (`World.journal`) are derived from
the module resource.
