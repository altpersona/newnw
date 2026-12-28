## Interaction format/state definitions (M2.8): dialogue (`.dlg`) and
## journal (`.jrl`) GFF parsing, conversation state and per-creature quest
## log state. Runtime integration (scripts, natives, rest/death/respawn,
## associates) lives in `world.nim`; file formats are specified in
## `formats/interact.md`.

import std/[options, streams, strutils, tables]

import neverwinter/gff

const
  # Rest completion delay in sim ms (new engine constant, see formats).
  RestMs* = 6_000'i64
  # REST_EVENTTYPE_* values (nwscript.nss).
  RestEventStarted* = 0
  RestEventFinished* = 1
  RestEventCancelled* = 2
  RestEventInvalid* = 3
  # Associate kinds stored on WorldObject.associateType.
  AssocNone* = 0
  AssocHenchman* = 1
  AssocAnimalCompanion* = 2
  AssocFamiliar* = 3
  AssocSummoned* = 4

type
  DialogueLink* = object
    index*: int32
    active*: string      # condition script resref ("" = always true)

  DialogueNode* = object
    text*: string
    script*: string      # action script resref
    active*: string      # condition script resref
    speaker*: string
    links*: seq[DialogueLink]
    quest*: string       # EE journal hook: plot id
    questEntry*: int32   # EE journal hook: entry state
    params*: seq[tuple[key, value: string]]  # ActionParams

  Dialogue* = object
    entries*: seq[DialogueNode]
    replies*: seq[DialogueNode]
    start*: seq[DialogueLink]
    endConversation*: string
    endConverAbort*: string

  ConvLine* = object
    speakerId*: uint32
    text*: string
    isReply*: bool

  ConvState* = object
    active*: bool
    speakerId*: uint32      # dialog owner (OBJECT_SELF inside node scripts)
    pcId*: uint32           # PC speaker (GetPCSpeaker)
    dlgResref*: string
    inReply*: bool          # current node is a reply
    waitingChoice*: bool    # waiting for the PC to pick a reply
    paused*: bool
    currentNode*: int32
    replies*: seq[int32]    # selectable reply indices, in link order
    pendingEntry*: int32    # -2 none, -1 end, >=0 entry to present on resume
    lines*: seq[ConvLine]

  JournalEntry* = object
    id*: int32
    text*: string
    endFlag*: bool

  JournalCategory* = object
    name*: string
    priority*: int32
    xp*: int32
    entries*: seq[JournalEntry]

  Journal* = object
    categories*: seq[JournalCategory]

  QuestLog* = object
    states*: Table[string, int32]   # plot id -> current journal state
    xpAwarded*: seq[string]         # plot ids whose XP was awarded

# ---- GFF helpers ----

proc locText*(s: GffCExoLocString): string =
  ## Stored English text; TLK strrefs resolve empty without a talk table.
  if s.isNil or s.entries.isNil: "" else: s.entries.getOrDefault(0, "")

proc optStr(s: GffStruct, label: string): string =
  if s.hasField(label, GffCExoString): return s[label, GffCExoString]
  if s.hasField(label, GffResRef): return $s[label, GffResRef]
  ""

proc optLoc(s: GffStruct, label: string): string =
  if s.hasField(label, GffCExoLocString):
    return locText(s[label, GffCExoLocString])
  if s.hasField(label, GffCExoString): return s[label, GffCExoString]
  ""

proc optInt(s: GffStruct, label: string, default: int32 = 0): int32 =
  if s.hasField(label, GffDword): return int32(s[label, GffDword])
  if s.hasField(label, GffInt): return s[label, GffInt]
  if s.hasField(label, GffWord): return int32(s[label, GffWord])
  if s.hasField(label, GffShort): return int32(s[label, GffShort])
  if s.hasField(label, GffByte): return int32(s[label, GffByte])
  if s.hasField(label, GffChar): return int32(s[label, GffChar])
  default

proc parseLinks(list: GffList): seq[DialogueLink] =
  for ls in list:
    result.add DialogueLink(index: optInt(ls, "Index", -1),
                            active: optStr(ls, "Active").toLowerAscii)

proc parseParams(s: GffStruct): seq[tuple[key, value: string]] =
  if not s.hasField("ActionParams", GffList): return
  for p in s["ActionParams", GffList]:
    result.add (optStr(p, "Key"), optStr(p, "Value"))

proc parseNode(s: GffStruct, linksLabel: string): DialogueNode =
  result.text = optLoc(s, "Text")
  result.script = optStr(s, "Script").toLowerAscii
  result.active = optStr(s, "Active").toLowerAscii
  result.speaker = optStr(s, "Speaker")
  result.quest = optStr(s, "Quest")
  result.questEntry = optInt(s, "QuestEntry", -1)
  result.params = parseParams(s)
  if s.hasField(linksLabel, GffList):
    result.links = parseLinks(s[linksLabel, GffList])

proc parseDlg*(data: string): Dialogue =
  ## Parses a DLG GFF document: starting links, entries, replies, node
  ## condition/action script resrefs, action params and end scripts.
  let root = readGffRoot(newStringStream(data), lazyLoad = false)
  if root.isNil: return
  result.endConversation = optStr(root, "EndConversation").toLowerAscii
  result.endConverAbort = optStr(root, "EndConverAbort").toLowerAscii
  if root.hasField("StartingList", GffList):
    result.start = parseLinks(root["StartingList", GffList])
  if root.hasField("EntryList", GffList):
    for s in root["EntryList", GffList]:
      result.entries.add parseNode(s, "RepliesList")
  if root.hasField("ReplyList", GffList):
    for s in root["ReplyList", GffList]:
      result.replies.add parseNode(s, "EntriesList")

proc parseJournal*(data: string): Journal =
  ## Parses a JRL GFF document (`module.jrl` categories, entries and flags).
  let root = readGffRoot(newStringStream(data), lazyLoad = false)
  if root.isNil: return
  if not root.hasField("Categories", GffList): return
  for cs in root["Categories", GffList]:
    var cat = JournalCategory(name: optStr(cs, "Name"),
                              priority: optInt(cs, "Priority"),
                              xp: optInt(cs, "XP"))
    if cat.name.len == 0: cat.name = optLoc(cs, "Name")
    if cs.hasField("EntryList", GffList):
      for es in cs["EntryList", GffList]:
        cat.entries.add JournalEntry(id: optInt(es, "ID"),
          text: optLoc(es, "Text"), endFlag: optInt(es, "End") != 0)
    result.categories.add cat

# ---- journal definition/state helpers ----

proc findCategoryIndex*(j: Journal, plotId: string): int =
  for i, c in j.categories:
    if c.name == plotId: return i
  -1

proc findCategory*(j: Journal, plotId: string): Option[JournalCategory] =
  let i = j.findCategoryIndex(plotId)
  if i >= 0: some(j.categories[i]) else: none(JournalCategory)

proc findEntryIndex*(cat: JournalCategory, state: int32): int =
  for i, e in cat.entries:
    if e.id == state: return i
  -1

proc isFinalEntry*(cat: JournalCategory, state: int32): bool =
  ## A state awards quest XP when it is the entry flagged `End`; when no
  ## entry carries the flag, the highest entry ID is treated as final.
  let idx = cat.findEntryIndex(state)
  if idx < 0: return false
  if cat.entries[idx].endFlag: return true
  var anyEnd = false
  var maxId = low(int32)
  for e in cat.entries:
    if e.endFlag: anyEnd = true
    if e.id > maxId: maxId = e.id
  if anyEnd: return false
  state == maxId

proc addQuestState*(log: var QuestLog, cat: JournalCategory, state: int32,
                    allowOverrideHigher: bool): tuple[changed: bool,
                                                       xp: int32] =
  ## Applies AddJournalQuestEntry rules to one creature's quest log.
  ## Lower states never override a higher state unless allowed; XP for the
  ## final entry is awarded at most once per plot.
  if cat.findEntryIndex(state) < 0: return
  let has = log.states.hasKey(cat.name)
  let prev = if has: log.states[cat.name] else: low(int32)
  if has and state < prev and not allowOverrideHigher:
    return
  if has and state == prev:
    return
  log.states[cat.name] = state
  result.changed = true
  if cat.isFinalEntry(state) and cat.name notin log.xpAwarded and cat.xp != 0:
    log.xpAwarded.add cat.name
    result.xp = cat.xp

proc removeQuestState*(log: var QuestLog, plotId: string): bool =
  if log.states.hasKey(plotId):
    log.states.del plotId
    return true
