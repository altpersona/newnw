import std/[options, streams, strutils, tables, unittest]

import neverwinter/nwscript/nwasm
import neverwinter/gff
import newnw/[ncs, nwvm, natives, world, interact, save, combat]

proc u16be(v: uint16): string =
  result = newString(2)
  result[0] = char(v shr 8)
  result[1] = char(v and 0xff)

proc i32be(v: int32): string =
  let u = cast[uint32](v)
  u16be(uint16(u shr 16)) & u16be(uint16(u and 0xffff))

proc f32be(v: float32): string = i32be(cast[int32](v))

type Asm = object
  bytes: string

proc emit(a: var Asm, op: Opcode, aux: Auxcode = Auxcode.NONE,
          extra = ""): int =
  result = a.bytes.len
  a.bytes.add chr(ord(op)) & chr(ord(aux)) & extra

proc cI(a: var Asm, v: int32) = discard a.emit(CONSTANT, TYPE_INTEGER, i32be(v))
proc cF(a: var Asm, v: float32) = discard a.emit(CONSTANT, TYPE_FLOAT, f32be(v))
proc cS(a: var Asm, s: string) =
  discard a.emit(CONSTANT, TYPE_STRING, u16be(uint16(s.len)) & s)
proc cO(a: var Asm, id: uint32) =
  discard a.emit(CONSTANT, TYPE_OBJECT, i32be(cast[int32](id)))
proc act(a: var Asm, cmd: uint16, argc: uint8) =
  discard a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))
proc ret(a: var Asm) = discard a.emit(RET)

proc gffBytes(root: GffRoot): string =
  let io = newStringStream("")
  write(io, root)
  io.data

proc printBody(s: string): string =
  var b: Asm
  b.cS(s); b.act(1, 1); b.ret
  b.bytes

proc retIntBody(n: int32): string =
  var b: Asm
  b.cI(n); b.ret
  b.bytes

proc pcSpeakerTagBody(): string =
  var b: Asm
  b.act(238, 0)   # GetPCSpeaker
  b.act(168, 1)   # GetTag
  b.act(1, 1)     # PrintString
  b.ret
  b.bytes

proc pauseBody(): string =
  var b: Asm
  b.act(205, 0)   # ActionPauseConversation
  b.ret
  b.bytes

proc modRestBody(): string =
  ## Prints "rest", GetTag(GetLastPCRested()), GetLastRestEventType().
  var b: Asm
  b.cS("rest"); b.act(1, 1)
  b.act(506, 0); b.act(168, 1); b.act(1, 1)
  b.act(508, 0); b.act(4, 1)
  b.ret
  b.bytes

proc modDeadBody(): string =
  ## Prints GetTag(GetLastPlayerDied()) then "dead".
  var b: Asm
  b.act(291, 0); b.act(168, 1); b.act(1, 1)
  b.cS("dead"); b.act(1, 1)
  b.ret
  b.bytes

proc modRespawnBody(): string =
  ## Prints "respawn" then GetTag(GetLastRespawnButtonPresser()).
  var b: Asm
  b.cS("respawn"); b.act(1, 1)
  b.act(419, 0); b.act(168, 1); b.act(1, 1)
  b.ret
  b.bytes

proc resolverWith(files: Table[string, string]): ResourceResolver =
  proc get(resref, ext: string): Option[string] =
    if files.hasKey(resref & "." & ext): some(files[resref & "." & ext])
    else: none(string)
  get

proc scriptResolverWith(files: Table[string, string]):
    proc (name: string): Option[string] =
  proc get(name: string): Option[string] =
    if files.hasKey(name & ".ncs"): some(files[name & ".ncs"])
    else: none(string)
  get

proc noneScript(): proc (name: string): Option[string] =
  proc get(name: string): Option[string] = none(string)
  get

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

proc findTag(w: World, tag: string): uint32 =
  for id, o in w.host.ctx.objects:
    if o.tag == tag: return id
  0'u32

proc setState(ctx: EngineCtx, id: uint32, mutate: proc (st: var CombatState)) =
  var st = ctx.stateOf(id)
  mutate(st)
  ctx.combat[id] = st

# ---- GFF fixture builders ----

proc link(index: int32, active = ""): GffStruct =
  result = newGffStruct()
  result.putValue("Index", GffDword, GffDword(uint32(index)))
  if active.len > 0:
    result.putValue("Active", GffResRef, GffResRef(active))

proc mkLinks(items: seq[GffStruct]): GffList =
  result = newGffList()
  for s in items: result.add s

proc textLoc(s: string): GffCExoLocString =
  result = newCExoLocString()
  result.entries[0] = s

proc nodeStruct(text, script, active: string, links: seq[GffStruct],
                linksField: string, quest = "",
                questEntry = -1): GffStruct =
  result = newGffStruct()
  result.putValue("Text", GffCExoLocString, textLoc(text))
  if script.len > 0:
    result.putValue("Script", GffResRef, GffResRef(script))
  if active.len > 0:
    result.putValue("Active", GffResRef, GffResRef(active))
  result.putValue(linksField, GffList, mkLinks(links))
  if quest.len > 0:
    result.putValue("Quest", GffCExoString, GffCExoString(quest))
    result.putValue("QuestEntry", GffInt, GffInt(int32(questEntry)))

proc dlgRoot(start: seq[GffStruct], entries: seq[GffStruct],
             replies: seq[GffStruct], endConv = "", endAbort = ""): GffRoot =
  result = newGffRoot("DLG ")
  result.putValue("NumEntries", GffDword, GffDword(uint32(entries.len)))
  result.putValue("NumReplies", GffDword, GffDword(uint32(replies.len)))
  result.putValue("StartingList", GffList, mkLinks(start))
  result.putValue("EntryList", GffList, mkLinks(entries))
  result.putValue("ReplyList", GffList, mkLinks(replies))
  if endConv.len > 0:
    result.putValue("EndConversation", GffResRef, GffResRef(endConv))
  if endAbort.len > 0:
    result.putValue("EndConverAbort", GffResRef, GffResRef(endAbort))

proc jrlCat(name: string, priority, xp: int32,
            entries: seq[tuple[id: int32, text: string, endFlag: bool]]):
            GffStruct =
  result = newGffStruct()
  result.putValue("Name", GffCExoString, GffCExoString(name))
  result.putValue("Priority", GffDword, GffDword(uint32(priority)))
  result.putValue("XP", GffDword, GffDword(uint32(xp)))
  var el = newGffList()
  for e in entries:
    let s = newGffStruct()
    s.putValue("ID", GffDword, GffDword(uint32(e.id)))
    s.putValue("Text", GffCExoLocString, textLoc(e.text))
    s.putValue("End", GffByte, if e.endFlag: 1'u8 else: 0'u8)
    el.add s
  result.putValue("EntryList", GffList, el)

proc jrlRoot(cats: seq[GffStruct]): GffRoot =
  result = newGffRoot("JRL ")
  var cl = newGffList()
  for c in cats: cl.add c
  result.putValue("Categories", GffList, cl)

proc areRoot(tag, name: string): GffRoot =
  result = newGffRoot("ARE ")
  result.putValue("Tag", GffCExoString, GffCExoString(tag))
  result.putValue("Name", GffCExoLocString, textLoc(name))

proc moduleIfo(areas: seq[string], entryArea = "area01",
               entryX = 0.0'f32, entryY = 0.0'f32,
               onPlrDeath = "", onPlrDying = "", onPlrRest = "",
               onPlrRespawn = ""): GffRoot =
  result = newGffRoot("IFO ")
  result.putValue("Mod_Name", GffCExoLocString, textLoc("Interact Module"))
  result.putValue("Mod_Tag", GffCExoString, GffCExoString("INTERACT"))
  var al = newGffList()
  for a in areas:
    let s = newGffStruct()
    s.putValue("Area_Name", GffResRef, GffResRef(a))
    al.add s
  result.putValue("Mod_Area_list", GffList, al)
  if entryArea.len > 0:
    result.putValue("Mod_Entry_Area", GffResRef, GffResRef(entryArea))
    result.putValue("Mod_Entry_X", GffFloat, entryX)
    result.putValue("Mod_Entry_Y", GffFloat, entryY)
    result.putValue("Mod_Entry_Z", GffFloat, 0.0'f32)
    result.putValue("Mod_Entry_Dir_X", GffFloat, 1.0'f32)
    result.putValue("Mod_Entry_Dir_Y", GffFloat, 0.0'f32)
  if onPlrDeath.len > 0:
    result.putValue("Mod_OnPlrDeath", GffResRef, GffResRef(onPlrDeath))
  if onPlrDying.len > 0:
    result.putValue("Mod_OnPlrDying", GffResRef, GffResRef(onPlrDying))
  if onPlrRest.len > 0:
    result.putValue("Mod_OnPlrRest", GffResRef, GffResRef(onPlrRest))
  if onPlrRespawn.len > 0:
    result.putValue("Mod_OnPlrRespawn", GffResRef, GffResRef(onPlrRespawn))

proc addHero(w: World, areaId: uint32, tag = "hero", hp: int32 = 20,
             posX = 0.0'f32, posY = 0.0'f32): uint32 =
  let ctx = w.host.ctx
  result = ctx.addObject(okCreature, tag, tag, tag, areaId = areaId,
                         isPC = true)
  var o = ctx.objects[result]
  o.posX = posX
  o.posY = posY
  ctx.objects[result] = o
  ctx.chars[result] = Character(race: 6, baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](),
    itemSkills: initTable[int32, int32](), maxHp: hp, currentHp: hp)

proc addCreature(w: World, areaId: uint32, tag: string,
                 posX = 0.0'f32, posY = 0.0'f32, hp: int32 = 10): uint32 =
  let ctx = w.host.ctx
  result = ctx.addObject(okCreature, tag, tag, tag, areaId = areaId)
  var o = ctx.objects[result]
  o.posX = posX
  o.posY = posY
  ctx.objects[result] = o
  ctx.chars[result] = Character(race: 6, baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](),
    itemSkills: initTable[int32, int32](), maxHp: hp, currentHp: hp)

# ---- tests ----

suite "dialogue and journal parsers (M2.8)":
  test "parses DLG nodes, links, scripts, text and journal hooks":
    let root = dlgRoot(
      start = @[link(0, "c0"), link(1, "c1")],
      entries = @[
        nodeStruct("Hello", "act", "", @[link(1, "rc")], "RepliesList",
                   quest = "q1", questEntry = 10),
        nodeStruct("Bye", "", "", @[], "RepliesList")],
      replies = @[nodeStruct("Pick", "ract", "cond", @[link(0, "")],
                             "EntriesList")],
      endConv = "e_norm", endAbort = "e_abort")
    let dlg = parseDlg(gffBytes(root))
    check dlg.entries.len == 2
    check dlg.replies.len == 1
    check dlg.start.len == 2
    check dlg.start[0].index == 0 and dlg.start[0].active == "c0"
    check dlg.start[1].index == 1 and dlg.start[1].active == "c1"
    check dlg.entries[0].text == "Hello"
    check dlg.entries[0].script == "act"
    check dlg.entries[0].quest == "q1" and dlg.entries[0].questEntry == 10
    check dlg.entries[0].links.len == 1
    check dlg.entries[0].links[0].index == 1
    check dlg.entries[0].links[0].active == "rc"
    check dlg.replies[0].text == "Pick"
    check dlg.replies[0].script == "ract"
    check dlg.replies[0].active == "cond"
    check dlg.replies[0].links[0].index == 0
    check dlg.endConversation == "e_norm"
    check dlg.endConverAbort == "e_abort"

  test "parses JRL categories and computes final entries":
    let j = parseJournal(gffBytes(jrlRoot(@[
      jrlCat("q1", 1, 100, @[(10'i32, "start", false), (20'i32, "done", true)]),
      jrlCat("q2", 2, 50, @[(1'i32, "a", false), (2'i32, "b", false)])])))
    check j.categories.len == 2
    check j.categories[0].name == "q1"
    check j.categories[0].xp == 100
    check j.categories[0].entries.len == 2
    check j.categories[0].entries[1].endFlag
    check j.categories[0].findEntryIndex(10) == 0
    check j.categories[0].findEntryIndex(99) == -1
    check j.categories[0].isFinalEntry(20)
    check not j.categories[0].isFinalEntry(10)
    check j.categories[1].isFinalEntry(2)      # no End flag: highest ID
    check not j.categories[1].isFinalEntry(1)
    check j.findCategory("q2").isSome
    check j.findCategory("nope").isNone

suite "journal natives":
  test "Add/Remove/GetJournalQuestExperience, override and party flags":
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"]))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    files["module.jrl"] = gffBytes(jrlRoot(@[
      jrlCat("q1", 1, 100, @[(10'i32, "start", false), (20'i32, "done", true)]),
      jrlCat("q2", 2, 50, @[(1'i32, "a", false), (2'i32, "b", false)])]))
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let h1 = addHero(w, area, "h1")
    let h2 = addHero(w, area, "h2")
    check call(w, 384, vmString("q1")).intVal == 100
    check call(w, 384, vmString("nope")).intVal == 0
    # State 10: no XP yet.
    discard call(w, 367, vmString("q1"), vmInt(10), vmObject(h1), vmInt(0),
                 vmInt(0), vmInt(0))
    check w.questLogs[h1].states["q1"] == 10
    check ctx.chars[h1].xp == 0
    # Final entry awards category XP once.
    discard call(w, 367, vmString("q1"), vmInt(20), vmObject(h1), vmInt(0),
                 vmInt(0), vmInt(0))
    check w.questLogs[h1].states["q1"] == 20
    check ctx.chars[h1].xp == 100
    # Lower state blocked unless override allowed; XP never re-awarded.
    discard call(w, 367, vmString("q1"), vmInt(10), vmObject(h1), vmInt(0),
                 vmInt(0), vmInt(0))
    check w.questLogs[h1].states["q1"] == 20
    discard call(w, 367, vmString("q1"), vmInt(10), vmObject(h1), vmInt(1),
                 vmInt(0), vmInt(0))
    check w.questLogs[h1].states["q1"] == 10
    check ctx.chars[h1].xp == 100
    # q2 has no End flag: highest ID is final.
    discard call(w, 367, vmString("q2"), vmInt(1), vmObject(h1), vmInt(0),
                 vmInt(0), vmInt(0))
    check ctx.chars[h1].xp == 100
    discard call(w, 367, vmString("q2"), vmInt(2), vmObject(h1), vmInt(0),
                 vmInt(0), vmInt(0))
    check ctx.chars[h1].xp == 150
    # bAllPartyMembers includes other PCs but not twice.
    discard call(w, 367, vmString("q1"), vmInt(20), vmObject(h1), vmInt(0),
                 vmInt(1), vmInt(0))
    check w.questLogs[h2].states["q1"] == 20
    check ctx.chars[h2].xp == 100
    # Remove: state gone; re-adding final does not double-award XP.
    discard call(w, 368, vmString("q2"), vmObject(h1), vmInt(0), vmInt(0))
    check not w.questLogs[h1].states.hasKey("q2")
    discard call(w, 367, vmString("q2"), vmInt(2), vmObject(h1), vmInt(0),
                 vmInt(0), vmInt(0))
    check w.questLogs[h1].states["q2"] == 2
    check ctx.chars[h1].xp == 150

suite "conversation runtime":
  proc convWorld(): World =
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"]))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    files["module.jrl"] = gffBytes(jrlRoot(@[
      jrlCat("q1", 1, 20, @[(10'i32, "start", false),
                            (20'i32, "done", true)])]))
    files["c_no.ncs"] = retIntBody(0)
    files["c_yes.ncs"] = retIntBody(1)
    files["act_entry.ncs"] = printBody("entry")
    files["act_reply.ncs"] = printBody("reply")
    files["act_next.ncs"] = printBody("next")
    files["act_end.ncs"] = printBody("end")
    files["act_abort.ncs"] = printBody("abort")
    files["spk.ncs"] = pcSpeakerTagBody()
    files["pause.ncs"] = pauseBody()
    files["npc_dlg.dlg"] = gffBytes(dlgRoot(
      start = @[link(0, "c_no"), link(1, "c_yes")],
      entries = @[
        nodeStruct("E0", "", "", @[], "RepliesList"),
        nodeStruct("Hello", "act_entry", "",
                   @[link(0, "c_no"), link(1, "c_yes")], "RepliesList",
                   quest = "q1", questEntry = 10),
        nodeStruct("Next", "act_next", "", @[], "RepliesList")],
      replies = @[
        nodeStruct("R0", "", "c_no", @[link(0, "")], "EntriesList"),
        nodeStruct("R1", "act_reply", "c_yes", @[link(2, "c_yes")],
                   "EntriesList")],
      endConv = "act_end", endAbort = "act_abort"))
    files["one_dlg.dlg"] = gffBytes(dlgRoot(
      start = @[link(0)], entries = @[nodeStruct("Hi", "spk", "", @[],
        "RepliesList")], replies = @[], endConv = "act_end"))
    files["pause_dlg.dlg"] = gffBytes(dlgRoot(
      start = @[link(0)], entries = @[nodeStruct("P", "pause", "", @[],
        "RepliesList")], replies = @[], endConv = "act_end"))
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    w

  test "condition links, reply selection, journal hook and end script":
    let w = convWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero")
    let npc = addCreature(w, area, "npc", 1.0'f32, 1.0'f32)
    ctx.objects[npc].onConversation = "npc_dlg"
    ctx.events.selfId = npc
    discard call(w, 204, vmObject(hero), vmString(""), vmInt(0), vmInt(0))
    check ctx.logs == @["entry"]
    check w.convs.hasKey(hero)
    check w.convs[hero].currentNode == 1
    check w.convs[hero].replies == @[1'i32]
    check w.convs[hero].waitingChoice
    check call(w, 445, vmObject(hero)).intVal == 1
    check call(w, 445, vmObject(npc)).intVal == 1
    check w.lastSpeakerId == npc
    check w.questLogs[hero].states["q1"] == 10
    # Pick the only available reply (R1) -> advances to entry 2 and ends.
    check w.chooseReply(hero, 0)
    check ctx.logs == @["entry", "reply", "next", "end"]
    check not w.convs.hasKey(hero)
    check call(w, 445, vmObject(hero)).intVal == 0
    check w.lastConversation.lines.len == 3
    check w.lastConversation.lines[0].text == "Hello"
    check not w.lastConversation.lines[0].isReply
    check w.lastConversation.lines[1].text == "R1"
    check w.lastConversation.lines[1].isReply
    check w.lastConversation.lines[2].text == "Next"
    # Journal hook on reply nodes / state override: q1 still 10.
    check ctx.chars[hero].xp == 0

  test "BeginConversation, GetPCSpeaker, ignoreStartNode and abort":
    let w = convWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero")
    let npc = addCreature(w, area, "npc")
    ctx.objects[npc].onConversation = "npc_dlg"
    ctx.events.selfId = npc
    # BeginConversation with explicit dialog and PC object.
    discard call(w, 255, vmString("one_dlg"), vmObject(hero))
    check ctx.logs == @["hero", "end"]
    check not w.convs.hasKey(hero)
    # Start at the first link condition normally, then again with abort.
    ctx.logs.setLen(0)
    discard call(w, 204, vmObject(hero), vmString(""), vmInt(0), vmInt(0))
    check w.convs.hasKey(hero) and w.convs[hero].currentNode == 1
    discard call(w, 204, vmObject(hero), vmString(""), vmInt(0), vmInt(0))
    check ctx.logs == @["entry", "abort", "entry"]
    # ignoreStartNode = TRUE starts at entry 0 regardless of conditions.
    ctx.logs.setLen(0)
    discard call(w, 204, vmObject(hero), vmString(""), vmInt(0), vmInt(1))
    check ctx.logs == @["abort", "end"]
    check not w.convs.hasKey(hero)

  test "pause and resume suspend ending; speak natives log lines":
    let w = convWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero")
    let npc = addCreature(w, area, "npc")
    ctx.events.selfId = npc
    discard call(w, 255, vmString("pause_dlg"), vmObject(hero))
    check w.convs.hasKey(hero)
    check w.convs[hero].paused
    check w.convs[hero].pendingEntry == -1
    check ctx.logs.len == 0
    # Not accepting replies while paused.
    check not w.chooseReply(hero, 0)
    ctx.events.selfId = npc
    discard call(w, 206)   # ActionResumeConversation
    check ctx.logs == @["end"]
    check not w.convs.hasKey(hero)
    # SpeakString / SpeakStringByStrRef.
    ctx.logs.setLen(0)
    ctx.events.selfId = hero
    discard call(w, 221, vmString("hi"), vmInt(0))
    discard call(w, 39, vmString("yo"), vmInt(1))
    discard call(w, 691, vmInt(42), vmInt(-1))
    discard call(w, 240, vmInt(43), vmInt(-1))
    check ctx.logs == @["hero: hi", "hero: yo", "hero: #42", "hero: #43"]
    check call(w, 238).objVal == ctx.events.speakerId

  test "SpeakOneLinerConversation starts a one-line dialog":
    let w = convWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero")
    let npc = addCreature(w, area, "npc")
    ctx.events.selfId = npc
    discard call(w, 417, vmString("one_dlg"), vmObject(hero))
    check ctx.logs == @["hero", "end"]

suite "rest, death and respawn (M2.8)":
  proc eventWorld(): World =
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"],
      entryX = 5.0'f32, entryY = 6.0'f32, onPlrDeath = "m_dead",
      onPlrDying = "m_dying", onPlrRest = "m_rest",
      onPlrRespawn = "m_respawn"))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    files["m_rest.ncs"] = modRestBody()
    files["m_dying.ncs"] = printBody("dying")
    files["m_dead.ncs"] = modDeadBody()
    files["m_respawn.ncs"] = modRespawnBody()
    files["c_dead.ncs"] = printBody("creature_dead")
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    w

  proc addEffect(w: World, target: uint32, constructor: uint16,
                 args: varargs[VmValue]): uint32 =
    let e = call(w, constructor, args)
    check e.kind == vkEffect
    discard call(w, 220'u16, vmInt(1), e, vmObject(target), vmFloat(60.0'f32))
    e.effectVal

  proc addSupernatural(w: World, target: uint32, constructor: uint16,
                       args: varargs[VmValue]): uint32 =
    let e = call(w, constructor, args)
    check e.kind == vkEffect
    let s = call(w, 113'u16, e)
    discard call(w, 220'u16, vmInt(1), s, vmObject(target), vmFloat(60.0'f32))
    s.effectVal

  test "ActionRest heals, strips magical effects and fires OnPlayerRest":
    let w = eventWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero", hp = 30)
    ctx.chars[hero].currentHp = 5
    discard addEffect(w, hero, 164'u16, vmInt(1), vmFloat(3.0'f32))
    discard addSupernatural(w, hero, 959'u16, vmInt(2))
    check ctx.appliedEffects[hero].len == 2
    check w.lastRestEventType == RestEventInvalid
    ctx.events.selfId = hero
    discard call(w, 402, vmInt(0))   # ActionRest(bInterrupt = FALSE)
    check w.restDue.hasKey(hero)
    check call(w, 505, vmObject(hero)).intVal == 1
    check w.lastRestEventType == RestEventStarted
    check w.lastPCRested == hero
    check ctx.logs == @["rest", "hero", "0"]
    check ctx.chars[hero].currentHp == 5
    w.advance(RestMs)
    check not w.restDue.hasKey(hero)
    check ctx.chars[hero].currentHp == 30
    check ctx.appliedEffects[hero].len == 1   # supernatural persists
    check w.lastRestEventType == RestEventFinished
    check ctx.logs == @["rest", "hero", "0", "rest", "hero", "1"]
    # Resting in combat with bInterrupt=TRUE is cancelled immediately.
    ctx.setState(hero, proc (st: var CombatState) = st.inCombat = true)
    ctx.logs.setLen(0)
    discard call(w, 402, vmInt(1))
    check not w.restDue.hasKey(hero)
    check w.lastRestEventType == RestEventCancelled
    check ctx.logs == @["rest", "hero", "2"]
    # ForceRest completes immediately even in combat.
    ctx.chars[hero].currentHp = 2
    discard addEffect(w, hero, 164'u16, vmInt(1), vmFloat(3.0'f32))
    ctx.logs.setLen(0)
    ctx.events.selfId = hero
    discard call(w, 775, vmObject(hero))
    check ctx.chars[hero].currentHp == 30
    check w.lastRestEventType == RestEventFinished
    check ctx.logs == @["rest", "hero", "1"]

  test "PC death fires creature and module hooks; respawnPC revives at start":
    let w = eventWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero", hp = 10, posX = 1.0'f32, posY = 2.0'f32)
    ctx.objects[hero].onDeath = "c_dead"
    check call(w, 291).objVal == ObjInvalidRaw2
    check call(w, 419).objVal == ObjInvalidRaw2
    # Kill via instant EffectDeath (exercises the effect death callback).
    let e = call(w, 133'u16, vmInt(0), vmInt(0))
    discard call(w, 220'u16, vmInt(0), e, vmObject(hero), vmFloat(0.0'f32))
    check ctx.creatureDead(hero)
    check ctx.logs == @["creature_dead", "dying", "hero", "dead"]
    check w.lastPlayerDied == hero
    check call(w, 291).objVal == hero
    # Respawn: full HP, start location, module OnPlayerRespawn.
    ctx.logs.setLen(0)
    check w.respawnPC(hero)
    check not ctx.creatureDead(hero)
    check ctx.chars[hero].currentHp == 10
    check ctx.objects[hero].posX == 5.0'f32
    check ctx.objects[hero].posY == 6.0'f32
    check w.lastRespawnPresser == hero
    check call(w, 419).objVal == hero
    check ctx.logs == @["respawn", "hero"]
    check not w.respawnPC(hero)          # already alive

suite "associates, followers and plot flags (M2.8)":
  proc assocWorld(): World =
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"]))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    let utc = newGffRoot("UTC ")
    utc.putValue("Tag", GffCExoString, GffCExoString("WOLF"))
    utc.putValue("LocName", GffCExoLocString, textLoc("Wolf"))
    utc.putValue("Race", GffDword, GffDword(6))
    utc.putValue("HP", GffShort, GffShort(12))
    utc.putValue("CurrentHP", GffShort, GffShort(12))
    var cl = newGffList()
    let cs = newGffStruct()
    cs.putValue("Class", GffInt, GffInt(0))
    cs.putValue("ClassLevel", GffInt, GffInt(2))
    cl.add cs
    utc.putValue("ClassList", GffList, cl)
    files["wolf_t.utc"] = gffBytes(utc)
    let cat = newGffRoot("UTC ")
    cat.putValue("Tag", GffCExoString, GffCExoString("CAT"))
    cat.putValue("LocName", GffCExoLocString, textLoc("Cat"))
    cat.putValue("HP", GffShort, GffShort(5))
    files["cat_t.utc"] = gffBytes(cat)
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    w

  test "henchmen add/remove/enumerate and max henchmen":
    let w = assocWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let master = addHero(w, area, "master")
    let h1 = addCreature(w, area, "h1", 2.0'f32, 0.0'f32)
    let h2 = addCreature(w, area, "h2", 3.0'f32, 0.0'f32)
    check call(w, 747).intVal == 1
    discard call(w, 746, vmInt(3))
    check call(w, 747).intVal == 3
    discard call(w, 365, vmObject(master), vmObject(h1))
    discard call(w, 365, vmObject(master), vmObject(h2))
    check ctx.objects[h1].masterId == master
    check ctx.objects[h1].associateType == AssocHenchman
    check ctx.objects[h2].associateType == AssocHenchman
    check call(w, 354, vmObject(master), vmInt(1)).objVal == h1
    check call(w, 354, vmObject(master), vmInt(2)).objVal == h2
    check call(w, 354, vmObject(master), vmInt(3)).objVal == ObjInvalidRaw2
    check w.followers.hasKey(h1)
    discard call(w, 366, vmObject(master), vmObject(h1))
    check ctx.objects[h1].masterId == 0'u32
    check ctx.objects[h1].associateType == AssocNone
    check not w.followers.hasKey(h1)
    check call(w, 354, vmObject(master), vmInt(1)).objVal == h2

  test "SummonAnimalCompanion/SummonFamiliar and RemoveSummonedAssociate":
    let w = assocWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let master = addHero(w, area, "master", posX = 4.0'f32, posY = 5.0'f32)
    ctx.locals[master] = {"newnw_animal_companion": vmString("wolf_t"),
                          "newnw_familiar": vmString("cat_t")}.toTable
    discard call(w, 334, vmObject(master))
    var wolf = 0'u32
    for id, o in ctx.objects:
      if o.tag == "WOLF": wolf = id
    check wolf != 0'u32
    check ctx.objects[wolf].masterId == master
    check ctx.objects[wolf].associateType == AssocAnimalCompanion
    check ctx.objects[wolf].name == "Wolf"
    check ctx.objects[wolf].posX == 5.0'f32
    check ctx.chars[wolf].maxHp == 12
    check ctx.chars[wolf].classes.len == 1 and
          ctx.chars[wolf].classes[0].level == 2
    check w.followers[wolf].target == master
    # Summoning again replaces the old companion.
    discard call(w, 334, vmObject(master))
    check not ctx.objects.hasKey(wolf)
    discard call(w, 335, vmObject(master))
    var cat = 0'u32
    for id, o in ctx.objects:
      if o.tag == "CAT": cat = id
    check cat != 0'u32
    check ctx.objects[cat].associateType == AssocFamiliar
    discard call(w, 503, vmObject(master), vmObject(cat))
    check not ctx.objects.hasKey(cat)
    # Missing template records an error and summons nothing.
    ctx.locals[master]["newnw_familiar"] = vmString("missing_t")
    w.host.errors.setLen(0)
    discard call(w, 335, vmObject(master))
    check w.host.errors.len == 1
    check w.host.errors[0].contains("missing_t")

  test "ActionForceFollowObject walks an idle follower toward its target":
    let w = assocWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let master = addHero(w, area, "master", posX = 10.0'f32, posY = 0.0'f32)
    let pet = addCreature(w, area, "pet", 0.0'f32, 0.0'f32)
    ctx.events.selfId = pet
    discard call(w, 167, vmObject(master), vmFloat(1.0'f32))
    check w.followers[pet].target == master
    w.advance(100)
    check w.moves.hasKey(pet)
    w.advance(4000)
    check ctx.objects[pet].posX > 1.0'f32
    check ctx.objects[pet].posX <= 10.0'f32

  test "SetPlotFlag and GetPlotFlag":
    let w = assocWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero")
    check call(w, 455, vmObject(hero)).intVal == 0
    discard call(w, 456, vmObject(hero), vmInt(1))
    check ctx.objects[hero].plot
    check call(w, 455, vmObject(hero)).intVal == 1
    discard call(w, 456, vmObject(hero), vmInt(0))
    check not ctx.objects[hero].plot

suite "interaction save/load (M2.8)":
  test "quest logs, associates, plot flags and module events round-trip":
    let w = newWorld(noneScript())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "area", "Area", "area")
    let hero = addHero(w, area, "hero")
    let pet = addCreature(w, area, "pet", 1.0'f32, 1.0'f32)
    w.journal = parseJournal(gffBytes(jrlRoot(@[
      jrlCat("q1", 1, 75, @[(1'i32, "a", false), (2'i32, "done", true)])])))
    discard call(w, 367, vmString("q1"), vmInt(2), vmObject(hero), vmInt(0),
                 vmInt(0), vmInt(0))
    check ctx.chars[hero].xp == 75
    discard call(w, 456, vmObject(hero), vmInt(1))
    discard call(w, 365, vmObject(hero), vmObject(pet))
    discard call(w, 736, vmObject(pet), vmInt(1), vmInt(1))  # action mode bit
    discard call(w, 746, vmInt(4))
    w.modOnPlrRest = "m_rest"
    w.modOnPlrDeath = "m_dead"
    let doc1 = saveWorld(w)
    let w2 = loadWorld(noneScript(), doc1)
    let c2 = w2.host.ctx
    let hero2 = findTag(w2, "hero")
    let pet2 = findTag(w2, "pet")
    check w2.questLogs[hero2].states["q1"] == 2
    check w2.questLogs[hero2].xpAwarded == @["q1"]
    check c2.chars[hero2].xp == 75
    check c2.objects[hero2].plot
    check c2.objects[pet2].masterId == hero2
    check c2.objects[pet2].associateType == AssocHenchman
    check c2.objects[pet2].actionModes == 2
    check w2.maxHenchmen == 4
    check w2.modOnPlrRest == "m_rest"
    check w2.modOnPlrDeath == "m_dead"
    let doc2 = saveWorld(w2)
    check doc2 == doc1

suite "world object natives (on-demand growth)":
  proc objWorld(): World =
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"]))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    w

  proc lifecycleWorld(): World =
    var files = initTable[string, string]()
    files["module.ifo"] = gffBytes(moduleIfo(@["area01"]))
    files["area01.are"] = gffBytes(areRoot("AreaA", "Area A"))
    let wolf = newGffRoot("UTC ")
    wolf.putValue("Tag", GffCExoString, GffCExoString("WOLF"))
    wolf.putValue("LocName", GffCExoLocString, textLoc("Wolf"))
    wolf.putValue("Race", GffDword, GffDword(6))
    wolf.putValue("HP", GffShort, GffShort(12))
    wolf.putValue("CurrentHP", GffShort, GffShort(12))
    wolf.putValue("ScriptSpawn", GffResRef, GffResRef("spawned"))
    files["wolf_t.utc"] = gffBytes(wolf)
    let crate = newGffRoot("UTP ")
    crate.putValue("Tag", GffCExoString, GffCExoString("CRATE"))
    crate.putValue("LocName", GffCExoLocString, textLoc("Crate"))
    crate.putValue("Appearance", GffDword, GffDword(5))
    files["crate_t.utp"] = gffBytes(crate)
    let gem = newGffRoot("UTI ")
    gem.putValue("TemplateResRef", GffResRef, GffResRef("gem_t"))
    gem.putValue("Tag", GffCExoString, GffCExoString("GEM"))
    gem.putValue("LocalizedName", GffCExoLocString, textLoc("Gem"))
    gem.putValue("BaseItem", GffDword, GffDword(24))
    gem.putValue("StackSize", GffWord, GffWord(1))
    files["gem_t.uti"] = gffBytes(gem)
    files["spawned.ncs"] = printBody("spawned")
    let w = newWorld(scriptResolverWith(files))
    check loadModule(w, resolverWith(files))
    w

  test "GetMaster, GetAssociate and GetAssociateType":
    let w = objWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let master = addHero(w, area, "master")
    let h1 = addCreature(w, area, "h1", 2.0'f32, 0.0'f32)
    let h2 = addCreature(w, area, "h2", 3.0'f32, 0.0'f32)
    discard call(w, 365, vmObject(master), vmObject(h1))
    discard call(w, 365, vmObject(master), vmObject(h2))
    check call(w, 319, vmObject(h1)).objVal == master
    check call(w, 319, vmObject(master)).objVal == ObjInvalidRaw2
    ctx.events.selfId = h1
    check call(w, 319, vmObject(ObjSelfRaw)).objVal == master
    check call(w, 748, vmObject(h1)).intVal == 1
    check call(w, 748, vmObject(master)).intVal == 0
    check call(w, 364, vmInt(1), vmObject(master), vmInt(1)).objVal == h1
    check call(w, 364, vmInt(1), vmObject(master), vmInt(2)).objVal == h2
    check call(w, 364, vmInt(1), vmObject(master), vmInt(3)).objVal ==
      ObjInvalidRaw2
    check call(w, 364, vmInt(4), vmObject(master), vmInt(1)).objVal ==
      ObjInvalidRaw2
    discard call(w, 366, vmObject(master), vmObject(h1))
    check call(w, 319, vmObject(h1)).objVal == ObjInvalidRaw2
    check call(w, 748, vmObject(h1)).intVal == 0
    check call(w, 364, vmInt(1), vmObject(master), vmInt(1)).objVal == h2

  test "SetActionMode and GetActionMode bitmask":
    let w = objWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let hero = addHero(w, area, "hero")
    check call(w, 735, vmObject(hero), vmInt(1)).intVal == 0
    discard call(w, 736, vmObject(hero), vmInt(1), vmInt(1))
    check call(w, 735, vmObject(hero), vmInt(1)).intVal == 1
    check call(w, 735, vmObject(hero), vmInt(0)).intVal == 0
    discard call(w, 736, vmObject(hero), vmInt(3), vmInt(1))
    check ctx.objects[hero].actionModes == 0b1010
    discard call(w, 736, vmObject(hero), vmInt(1), vmInt(0))
    check call(w, 735, vmObject(hero), vmInt(1)).intVal == 0
    check call(w, 735, vmObject(hero), vmInt(3)).intVal == 1
    discard call(w, 736, vmObject(hero), vmInt(-1), vmInt(1))
    discard call(w, 736, vmObject(hero), vmInt(99), vmInt(1))
    check call(w, 735, vmObject(hero), vmInt(99)).intVal == 0
    check ctx.objects[hero].actionModes == 0b1000

  test "DestroyObject defers to end of pass, honors delay, protects areas":
    let w = objWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let npc = addCreature(w, area, "npc")
    discard call(w, 241, vmObject(npc), vmFloat(0.0'f32))
    check ctx.objects.hasKey(npc)        # valid during the same script
    w.advance(0)
    check not ctx.objects.hasKey(npc)
    let npc2 = addCreature(w, area, "npc2")
    discard call(w, 241, vmObject(npc2), vmFloat(0.5'f32))
    w.advance(400)
    check ctx.objects.hasKey(npc2)
    w.advance(200)
    check not ctx.objects.hasKey(npc2)
    discard call(w, 241, vmObject(area), vmFloat(0.0'f32))
    w.advance(0)
    check ctx.objects.hasKey(area)
    discard call(w, 241, vmObject(ObjInvalidRaw2), vmFloat(0.0'f32))

  test "CreateObject, CopyObject and GetNearestCreature":
    let w = lifecycleWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let loc = call(w, 215, vmVector(10.0'f32, 20.0'f32, 0.0'f32),
                   vmObject(area), vmFloat(0.5'f32))
    let wolf = call(w, 243, vmInt(1), vmString("wolf_t"), loc, vmInt(0),
                    vmString("CACHE"))
    let wid = wolf.objVal
    check wid != 0'u32
    check ctx.objects[wid].kind == okCreature
    check ctx.objects[wid].tag == "CACHE"
    check ctx.objects[wid].resref == "wolf_t"
    check ctx.objects[wid].posX == 10.0'f32
    check ctx.objects[wid].posY == 20.0'f32
    check ctx.chars[wid].maxHp == 12
    check ctx.logs == @["spawned"]      # CreateObject runs OnSpawn
    let crate = call(w, 243, vmInt(64), vmString("crate_t"), loc, vmInt(0),
                     vmString("BOX"))
    check ctx.objects[crate.objVal].kind == okPlaceable
    check ctx.objects[crate.objVal].tag == "BOX"
    check ctx.objects[crate.objVal].appearance == 5
    let gem = call(w, 243, vmInt(2), vmString("gem_t"), loc, vmInt(0),
                   vmString("GEM1"))
    check ctx.objects[gem.objVal].kind == okItem
    check ctx.items[gem.objVal].baseItem == 24
    check call(w, 243, vmInt(128), vmString("x"), loc, vmInt(0),
               vmString("")).objVal == ObjInvalidRaw2
    check call(w, 243, vmInt(1), vmString("nope"), loc, vmInt(0),
               vmString("")).objVal == ObjInvalidRaw2

    # CopyObject: creature copy with tag and optional local state.
    discard call(w, 55, wolf, vmString("k"), vmInt(7))
    let copy = call(w, 600, wolf, loc, vmObject(ObjInvalidRaw2),
                    vmString("COPY"), vmInt(1))
    check copy.objVal != 0'u32 and copy.objVal != wid
    check ctx.objects[copy.objVal].tag == "COPY"
    check ctx.chars[copy.objVal].maxHp == 12
    check ctx.locals[copy.objVal]["k"].intVal == 7
    let copy2 = call(w, 600, wolf, loc, vmObject(ObjInvalidRaw2),
                     vmString(""), vmInt(0))
    check ctx.objects[copy2.objVal].tag == "CACHE"
    check not ctx.locals.hasKey(copy2.objVal)
    # CopyObject: item into an owner's inventory.
    let hero = addHero(w, area, "hero")
    ctx.chars[hero].race = 1
    let itemCopy = call(w, 600, gem, loc, vmObject(hero), vmString("GEM2"),
                        vmInt(0))
    check itemCopy.objVal != 0'u32
    check ctx.items[itemCopy.objVal].possessor == hero
    check ctx.inventory[hero] == @[itemCopy.objVal]
    check ctx.items[itemCopy.objVal].baseItem == 24
    check ctx.objects[itemCopy.objVal].tag == "GEM2"

    # GetNearestCreature: criteria pairs, distance order and nth.
    ctx.objects[wid].posX = 0.0'f32
    ctx.objects[wid].posY = 0.0'f32
    ctx.objects[copy.objVal].posX = 3.0'f32
    ctx.objects[copy.objVal].posY = 4.0'f32
    check call(w, 38, vmInt(0), vmInt(6), vmObject(wid), vmInt(1),
               vmInt(4), vmInt(1), vmInt(-1), vmInt(-1)).objVal == wid
    check call(w, 38, vmInt(0), vmInt(6), vmObject(wid), vmInt(2),
               vmInt(4), vmInt(1), vmInt(-1), vmInt(-1)).objVal == copy.objVal
    check call(w, 38, vmInt(1), vmInt(1), vmObject(wid), vmInt(1),
               vmInt(-1), vmInt(-1), vmInt(-1), vmInt(-1)).objVal == hero
    check call(w, 38, vmInt(4), vmInt(0), vmObject(wid), vmInt(1),
               vmInt(-1), vmInt(-1), vmInt(-1), vmInt(-1)).objVal ==
      ObjInvalidRaw2
    check call(w, 38, vmInt(3), vmInt(1), vmObject(wid), vmInt(1),
               vmInt(-1), vmInt(-1), vmInt(-1), vmInt(-1)).objVal ==
      ObjInvalidRaw2
    check call(w, 38, vmInt(0), vmInt(6), vmObject(wid), vmInt(0),
               vmInt(-1), vmInt(-1), vmInt(-1), vmInt(-1)).objVal ==
      ObjInvalidRaw2
    let nearLoc = call(w, 215, vmVector(3.0'f32, 4.0'f32, 0.0'f32),
                       vmObject(area), vmFloat(0.0'f32))
    check call(w, 226, vmInt(0), vmInt(6), nearLoc, vmInt(1),
               vmInt(-1), vmInt(-1), vmInt(-1), vmInt(-1)).objVal == copy.objVal

  test "StoreCampaignObject and RetrieveCampaignObject round-trip":
    let w = lifecycleWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let loc = call(w, 215, vmVector(10.0'f32, 20.0'f32, 0.0'f32),
                   vmObject(area), vmFloat(0.5'f32))
    let wolf = call(w, 243, vmInt(1), vmString("wolf_t"), loc, vmInt(0),
                    vmString("CACHE"))
    let wid = wolf.objVal
    discard call(w, 55, wolf, vmString("k"), vmInt(7))
    check call(w, 602, vmString("camp"), vmString("cache"), wolf,
               vmObject(ObjInvalidRaw2), vmInt(1)).intVal == 1
    let loc2 = call(w, 215, vmVector(1.0'f32, 2.0'f32, 0.0'f32),
                    vmObject(area), vmFloat(0.0'f32))
    let back = call(w, 603, vmString("camp"), vmString("cache"), loc2,
                    vmObject(ObjInvalidRaw2), vmObject(ObjInvalidRaw2),
                    vmInt(1))
    check back.objVal != 0'u32 and back.objVal != wid
    check ctx.objects[back.objVal].tag == "CACHE"
    check ctx.objects[back.objVal].posX == 1.0'f32
    check ctx.objects[back.objVal].posY == 2.0'f32
    check ctx.chars[back.objVal].maxHp == 12
    check call(w, 51, back, vmString("k")).intVal == 7
    let back2 = call(w, 603, vmString("camp"), vmString("cache"), loc2,
                     vmObject(ObjInvalidRaw2), vmObject(ObjInvalidRaw2),
                     vmInt(0))
    check back2.objVal != 0'u32
    check call(w, 51, back2, vmString("k")).intVal == 0
    check call(w, 603, vmString("camp"), vmString("nope"), loc2,
               vmObject(ObjInvalidRaw2), vmObject(ObjInvalidRaw2),
               vmInt(0)).objVal == ObjInvalidRaw2
    check call(w, 602, vmString("camp"), vmString("bad"),
               vmObject(ObjInvalidRaw2), vmObject(ObjInvalidRaw2),
               vmInt(0)).intVal == 0
