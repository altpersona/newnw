import std/[base64, json, net, options, strutils, tables, unittest]

import newnw/[accounts, combat, effects, interact, items, natives, nwvm, protocol, rules, save,
              server, world, worldserver]

const
  TestIterations = 1000
  Pass = "password-one"
  RemoteA = "127.0.0.1:40000"
  RemoteB = "127.0.0.1:40001"
  RemoteDm = "127.0.0.1:40002"

# ---- synthetic rules tables (minimal: one class, human race) ----

proc mk2da(cols: openArray[string], rows: openArray[seq[string]]): string =
  result = "2DA V2.0\n\n" & cols.join(" ") & "\n"
  for i, row in rows:
    result.add $i
    for j in 0 ..< cols.len:
      let v = if j < row.len and row[j].len > 0: row[j] else: "****"
      result.add " " & v
    result.add "\n"

proc synthTables(): Table[string, string] =
  result = initTable[string, string]()
  let classCols = ["Label", "HitDie", "AttackBonusTable", "FeatsTable",
    "SavingThrowTable", "SkillsTable", "BonusFeatsTable", "SkillPointBase",
    "SpellGainTable", "SpellKnownTable", "PlayerClass", "SpellCaster",
    "PrimaryAbil"]
  var classRows: seq[seq[string]] = @[]
  classRows.add @["Fighter", "10", "cls_atk_1", "", "cls_sav_1", "", "", "2",
                  "", "", "1", "0", "STR"]
  classRows.add @["Wizard", "4", "cls_atk_1", "", "cls_sav_1", "", "", "2",
                  "", "", "1", "1", "INT"]
  result["classes"] = mk2da(classCols, classRows)
  let raceCols = ["Label", "Appearance", "StrAdjust", "DexAdjust", "ConAdjust",
    "IntAdjust", "WisAdjust", "ChaAdjust", "FeatsTable",
    "ExtraFeatsAtFirstLevel", "ExtraSkillPointsPerLevel",
    "FirstLevelSkillPointsMultiplier", "NormalFeatEveryNthLevel",
    "NumberNormalFeatsEveryNthLevel", "SkillPointModifierAbility"]
  var raceRows: seq[seq[string]] = @[]
  for i in 0 .. 6:
    raceRows.add @[(if i == 6: "Human" else: "Race" & $i), "0", "0", "0", "0",
                   "0", "0", "0", "", "0", "0", "4", "3", "1", "INT"]
  result["racialtypes"] = mk2da(raceCols, raceRows)

proc newTestWorld(): World =
  let tables = synthTables()
  let rules = newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))
  result = newWorld(proc (name: string): Option[string] = none(string),
                    moduleName = "Test Module", rules = rules)
  let ctx = result.host.ctx
  let area = ctx.addObject(okArea, "area1", "Test Area", "area1")
  ctx.startLocation = Location(areaId: area, x: 1.0'f32, y: 2.0'f32,
                               z: 0.0'f32, facing: 0.0'f32)
  let guard = ctx.addObject(okCreature, "guard", "Guard", "guard",
                            areaId = area)
  var go = ctx.objects[guard]
  go.posX = 4.0'f32
  go.posY = 2.0'f32
  ctx.objects[guard] = go
  ctx.chars[guard] = Character(race: 0,
    baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](),
    itemSkills: initTable[int32, int32](), maxHp: 20, currentHp: 20)

# ---- protocol/auth helpers ----

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = c.ord.byte

proc b64(data: openArray[byte]): string = base64.encode(data)

proc packet(kind: PacketKind; sessionId, seq: uint32;
            payload: JsonNode = nil): string =
  encodePacket(kind, sessionId, seq, payload)

proc decoded(replies: seq[string]): seq[Packet] =
  for r in replies:
    let p = decodePacket(r)
    if p.isSome: result.add p.get

proc challengeFrom(sessionId: uint32; seq: uint32;
                   replies: seq[string]): Challenge =
  let ps = decoded(replies)
  check ps.len == 1
  check ps[0].kind == pkChallenge
  Challenge(sessionId: uint64(sessionId),
    salt: toBytes(base64.decode(ps[0].payload["salt"].getStr)),
    iterations: ps[0].payload["iterations"].getInt,
    serverNonce: toBytes(base64.decode(ps[0].payload["serverNonce"].getStr)))

proc authPayload(account: string; ch: Challenge; password = Pass;
                 keys: seq[string] = @[]): JsonNode =
  let nonce = randomBytes(32)
  let proof = passwordProof(password, account, ch, nonce)
  %*{"account": account, "clientNonce": b64(nonce), "proof": b64(proof),
     "keys": keys}

proc makeStore(): AccountStore =
  result = openAccountStore("")
  discard createAccount(result, "ada", Pass, iterations = TestIterations)
  discard createAccount(result, "bob", Pass, iterations = TestIterations)
  discard createAccount(result, "dmaster", Pass, iterations = TestIterations,
                        role = "dm")

type ClockBox = ref object
  v: int64

proc newGame(store: AccountStore; world: World; clock: ClockBox;
             useClock = false): GameServer =
  if useClock:
    newGameServer(store, world, nowMs = proc (): int64 = clock.v)
  else:
    newGameServer(store, world)

proc authenticate(gs: var GameServer; account: string; remote: string;
                  seq: var uint32; keys: seq[string] = @[]): uint32 =
  inc seq
  let r0 = gs.handleDatagram(
    packet(pkHello, 0, seq, %*{"account": account}), remote)
  let chPkt = decoded(r0)[0]
  check chPkt.kind == pkChallenge
  let ch = challengeFrom(chPkt.sessionId, seq, r0)
  inc seq
  let r1 = gs.handleDatagram(
    packet(pkAuth, chPkt.sessionId, seq, authPayload(account, ch, keys = keys)),
    remote)
  let authP = decoded(r1)
  check authP.len >= 1
  check authP[0].kind == pkAuthResult
  check authP[0].payload["ok"].getBool
  chPkt.sessionId

proc createChar(gs: var GameServer; sid: uint32; slot, name: string;
                remote: string; seq: var uint32; race = 6; cls = 0): Packet =
  inc seq
  let r = gs.handleDatagram(packet(pkCreateChar, sid, seq,
    %*{"slot": slot, "name": name, "race": race, "class": cls}), remote)
  decoded(r)[0]

proc enterWorld(gs: var GameServer; sid: uint32; slot: string; remote: string;
                seq: var uint32): tuple[enter: Packet, areas: seq[Packet]] =
  inc seq
  let r = gs.handleDatagram(
    packet(pkSelectChar, sid, seq, %*{"slot": slot}), remote)
  let ps = decoded(r)
  for p in ps:
    if p.kind == pkEnter: result.enter = p
    elif p.kind == pkArea: result.areas.add p

proc hasOutboxKind(gs: GameServer; kind: PacketKind; text = ""): bool =
  for o in gs.outbox:
    let p = decodePacket(o.data)
    if p.isSome and p.get.kind == kind:
      if text.len == 0 or
         (p.get.payload.hasKey("text") and
          p.get.payload["text"].getStr.contains(text)):
        return true
  false

proc grabOutbox(gs: var GameServer): seq[Packet] =
  for o in gs.outbox:
    let p = decodePacket(o.data)
    if p.isSome: result.add p.get
  gs.outbox.setLen(0)

suite "M3.2 world attach and replication":
  test "char create, enter world, area snapshot and public CD key":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq, keys = @["UANPXTFW"])
    let created = createChar(gs, sid, "hero", "Aria", RemoteA, seq)
    check created.kind == pkCharCreated
    check created.payload["ok"].getBool
    check created.payload["slot"].getStr == "hero"
    check created.payload["level"].getInt == 1
    check created.payload["hp"].getInt == 10
    check store.vaultGet(gs.core.sessions[sid].accountId, "hero").isSome
    let ent = enterWorld(gs, sid, "hero", RemoteA, seq)
    check ent.enter.kind == pkEnter
    check ent.enter.payload["slot"].getStr == "hero"
    check ent.enter.payload["state"].getStr == "in_world"
    let pc = ent.enter.payload["pc"]
    check pc["name"].getStr == "Aria"
    let pcId = uint32(pc["id"].getInt)
    check pcId != 0
    check pc["hp"].getInt == 10
    check pc["maxHp"].getInt == 10
    check gs.bindings[sid].pcId == pcId
    check gs.core.sessions[sid].state == ssInWorld
    # area snapshot includes the PC and the guard NPC, all within the cap
    check ent.areas.len >= 1
    var seen: seq[int64] = @[]
    for part in ent.areas:
      check part.payload["area"]["resref"].getStr == "area1"
      for obj in part.payload["objects"]:
        seen.add obj["id"].getInt
    check pcId.int64 in seen
    # GetPCPublicCDKey native sees the presented key
    check w.host.ctx.pcPublicKeys[pcId] == "UANPXTFW"
    let vm = w.host.vm
    let res = vm.natives[369'u16].handler(vm, @[vmObject(pcId), vmInt(0)])
    check res.strVal == "UANPXTFW"

  test "area snapshot chunks stay within the datagram cap":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    for i in 0 ..< 80:
      let id = ctx.addObject(okCreature, "npc" & $i, "Long Name NPC " & $i,
                             "npc" & $i, areaId = area)
      var o = ctx.objects[id]
      o.posX = float32(i)
      o.posY = float32(i mod 10)
      ctx.objects[id] = o
      ctx.chars[id] = Character(maxHp: 5, currentHp: 5, race: 0,
        baseSkills: initTable[int32, int32](),
        effectSkills: initTable[int32, int32](),
        itemSkills: initTable[int32, int32]())
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq)
    check createChar(gs, sid, "hero", "Aria", RemoteA, seq).payload["ok"].getBool
    inc seq
    let rawReplies = gs.handleDatagram(
      packet(pkSelectChar, sid, seq, %*{"slot": "hero"}), RemoteA)
    var parts: seq[Packet] = @[]
    for raw in rawReplies:
      check raw.len <= MaxDatagram
      let p = decodePacket(raw)
      check p.isSome
      if p.get.kind == pkArea: parts.add p.get
    check parts.len > 1
    let total = parts[0].payload["total"].getInt
    check total == parts.len
    var count = 0
    for i, p in parts:
      check p.payload["part"].getInt == i
      check p.payload["total"].getInt == total
      count += p.payload["objects"].len
    check count >= 82            # 80 NPCs + guard + PC

  test "movement intent path-moves the PC and broadcasts state deltas":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    gs.simSpeed = 1.0'f32
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq)
    discard createChar(gs, sid, "hero", "Aria", RemoteA, seq)
    let ent = enterWorld(gs, sid, "hero", RemoteA, seq)
    let pcId = uint32(ent.enter.payload["pc"]["id"].getInt)
    discard gs.grabOutbox()
    inc seq
    let reply = gs.handleDatagram(packet(pkMove, sid, seq,
      %*{"x": 5.0, "y": 2.0, "run": false}), RemoteA)
    let rp = decoded(reply)
    check rp.len == 1
    check rp[0].kind == pkState
    check rp[0].payload["accepted"].getInt == pcId.int64
    # start position is unchanged until sim time advances
    check w.host.ctx.objects[pcId].posX == 1.0'f32
    gs.advance(3000)
    let moved = w.host.ctx.objects[pcId]
    check abs(moved.posX - 5.0'f32) < 0.05'f32
    check abs(moved.posY - 2.0'f32) < 0.05'f32
    # state delta with the new position was queued for the client
    let outs = gs.grabOutbox()
    var sawMove = false
    for p in outs:
      if p.kind == pkState and p.payload.hasKey("updates"):
        for u in p.payload["updates"]:
          if u["id"].getInt == pcId.int64 and
             abs(u["x"].getFloat - 5.0) < 0.05:
            sawMove = true
    check sawMove
    # re-sending the destination the PC already stands on (a client that
    # re-requests its last goal after a reconnect) is an accepted no-op that
    # cancels a move in progress, not a no_path error
    discard gs.grabOutbox()
    inc seq
    let away = decoded(gs.handleDatagram(packet(pkMove, sid, seq,
      %*{"x": 2.0, "y": 2.0}), RemoteA))
    check away[0].kind == pkState
    inc seq
    let same = decoded(gs.handleDatagram(packet(pkMove, sid, seq,
      %*{"x": 5.0, "y": 2.0}), RemoteA))
    check same.len == 1
    check same[0].kind == pkState
    check same[0].payload["accepted"].getInt == pcId.int64
    gs.advance(2000)
    let still = w.host.ctx.objects[pcId]
    check abs(still.posX - 5.0'f32) < 0.05'f32
    check abs(still.posY - 2.0'f32) < 0.05'f32
    # malformed move
    inc seq
    let bad = decoded(gs.handleDatagram(packet(pkMove, sid, seq,
      %*{"x": "nope"}), RemoteA))
    check bad[0].payload["code"].getStr == "bad_request"

  test "chat reaches same-area sessions; script lines are forwarded":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    var seqA = 0'u32
    var seqB = 0'u32
    let sidA = authenticate(gs, "ada", RemoteA, seqA)
    let sidB = authenticate(gs, "bob", RemoteB, seqB)
    discard createChar(gs, sidA, "hero", "Aria", RemoteA, seqA)
    discard createChar(gs, sidB, "hero", "Borin", RemoteB, seqB)
    discard enterWorld(gs, sidA, "hero", RemoteA, seqA)
    discard enterWorld(gs, sidB, "hero", RemoteB, seqB)
    discard gs.grabOutbox()
    inc seqA
    let r = gs.handleDatagram(packet(pkChat, sidA, seqA,
      %*{"text": "hello there"}), RemoteA)
    let own = decoded(r)
    check own.len == 1
    check own[0].kind == pkChatMsg
    check own[0].payload["text"].getStr == "hello there"
    check own[0].payload["name"].getStr == "Aria"
    check gs.outbox.len == 1            # other player in the same area
    let other = decodePacket(gs.outbox[0].data).get
    check other.kind == pkChatMsg
    check other.payload["text"].getStr == "hello there"
    check gs.outbox[0].remote == RemoteB
    discard gs.grabOutbox()
    check "Aria: hello there" in w.host.ctx.logs
    # script output (sayLine / PrintString) is forwarded on advance
    w.host.ctx.logs.add "Guard: Halt!"
    gs.advance(0)
    let msgs = gs.grabOutbox()
    var forwards = 0
    for p in msgs:
      if p.kind == pkChatMsg and p.payload["text"].getStr == "Guard: Halt!":
        forwards += 1
    check forwards == 2
    # empty or oversized chat is rejected
    inc seqA
    let empty = decoded(gs.handleDatagram(packet(pkChat, sidA, seqA,
      %*{"text": "   "}), RemoteA))
    check empty[0].kind == pkError
    inc seqA
    let long = decoded(gs.handleDatagram(packet(pkChat, sidA, seqA,
      %*{"text": repeat('x', 300)}), RemoteA))
    check long[0].kind == pkError

  test "DM commands: role gate, announce, goto, heal, where, spawn":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    var seqP = 0'u32
    var seqD = 0'u32
    let sidP = authenticate(gs, "ada", RemoteA, seqP)
    let sidD = authenticate(gs, "dmaster", RemoteDm, seqD)
    discard createChar(gs, sidP, "hero", "Aria", RemoteA, seqP)
    discard createChar(gs, sidD, "hero", "DM One", RemoteDm, seqD)
    discard enterWorld(gs, sidP, "hero", RemoteA, seqP)
    let entD = enterWorld(gs, sidD, "hero", RemoteDm, seqD)
    let dmPc = uint32(entD.enter.payload["pc"]["id"].getInt)
    discard gs.grabOutbox()
    # player role is refused
    inc seqP
    let denied = decoded(gs.handleDatagram(packet(pkDm, sidP, seqP,
      %*{"cmd": "announce", "text": "hi"}), RemoteA))
    check denied[0].kind == pkError
    check denied[0].payload["code"].getStr == "forbidden"
    # announce reaches both
    inc seqD
    let ann = decoded(gs.handleDatagram(packet(pkDm, sidD, seqD,
      %*{"cmd": "announce", "text": "event soon"}), RemoteDm))
    check ann[0].kind == pkDmResult
    check ann[0].payload["ok"].getBool
    check hasOutboxKind(gs, pkChatMsg, "event soon")
    discard gs.grabOutbox()
    # goto jumps the DM's PC
    inc seqD
    let go = decoded(gs.handleDatagram(packet(pkDm, sidD, seqD,
      %*{"cmd": "goto", "x": 6.0, "y": 3.0}), RemoteDm))
    check go[0].payload["ok"].getBool
    check abs(w.host.ctx.objects[dmPc].posX - 6.0'f32) < 0.01'f32
    check abs(w.host.ctx.objects[dmPc].posY - 3.0'f32) < 0.01'f32
    # heal restores HP
    w.host.ctx.chars[dmPc].currentHp = 2
    inc seqD
    let heal = decoded(gs.handleDatagram(packet(pkDm, sidD, seqD,
      %*{"cmd": "heal"}), RemoteDm))
    check heal[0].payload["ok"].getBool
    check w.host.ctx.chars[dmPc].currentHp == w.host.ctx.chars[dmPc].maxHp
    # where reports the position
    inc seqD
    let where = decoded(gs.handleDatagram(packet(pkDm, sidD, seqD,
      %*{"cmd": "where"}), RemoteDm))
    check where[0].payload["data"]["area"].getInt == w.host.ctx.areas[0].int64
    # spawn failure surfaces the error code; unknown command is reported
    inc seqD
    let spawn = decoded(gs.handleDatagram(packet(pkDm, sidD, seqD,
      %*{"cmd": "spawn", "resref": "missing"}), RemoteDm))
    check spawn[0].kind == pkDmResult
    check not spawn[0].payload["ok"].getBool
    check spawn[0].payload["code"].getStr == "spawn_failed"
    inc seqD
    let unk = decoded(gs.handleDatagram(packet(pkDm, sidD, seqD,
      %*{"cmd": "nope"}), RemoteDm))
    check unk[0].payload["code"].getStr == "unknown_cmd"

  test "char create validation and slot conflicts":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq)
    inc seq
    let badSlot = decoded(gs.handleDatagram(packet(pkCreateChar, sid, seq,
      %*{"slot": "../evil", "name": "X"}), RemoteA))
    check badSlot[0].payload["code"].getStr == "bad_request"
    inc seq
    let badClass = decoded(gs.handleDatagram(packet(pkCreateChar, sid, seq,
      %*{"slot": "ok", "name": "X", "class": 99}), RemoteA))
    check badClass[0].payload["code"].getStr == "bad_request"
    let ok = createChar(gs, sid, "fighter", "Fighter One", RemoteA, seq,
                        race = 6, cls = 0)
    check ok.kind == pkCharCreated
    let dup = createChar(gs, sid, "fighter", "Other", RemoteA, seq)
    check dup.kind == pkError
    check dup.payload["code"].getStr == "slot_exists"
    # created doc is a valid character document with the class level
    let payload = store.vaultGet(gs.core.sessions[sid].accountId, "fighter").get
    let doc = parseJson(payload)
    check doc["format"].getStr == CharacterFormat
    check doc["version"].getInt == CharacterVersion

  test "bye saves and removes the PC; re-entering restores state":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq)
    discard createChar(gs, sid, "hero", "Aria", RemoteA, seq)
    let ent = enterWorld(gs, sid, "hero", RemoteA, seq)
    let pcId = uint32(ent.enter.payload["pc"]["id"].getInt)
    let ctx = w.host.ctx
    # mutate state: gold, local, position
    ctx.gold[pcId] = 77
    ctx.locals.mgetOrPut(pcId, initTable[string, VmValue]())["flag"] = vmInt(9)
    var o = ctx.objects[pcId]
    o.posX = 7.0'f32
    o.posY = 8.0'f32
    ctx.objects[pcId] = o
    discard gs.grabOutbox()
    inc seq
    let bye = decoded(gs.handleDatagram(packet(pkBye, sid, seq, %*{}), RemoteA))
    check bye[0].kind == pkByeAck
    check not gs.bindings.hasKey(sid)
    check not ctx.objects.hasKey(pcId)       # removed from the world
    # vault now has the updated state
    let saved = store.vaultGet(store.findAccount("ada").get.id, "hero").get
    check parseJson(saved)["gold"].len == 1
    # fresh login + select restores the same state at the saved position
    var seq2 = 0'u32
    let sid2 = authenticate(gs, "ada", RemoteA, seq2)
    let ent2 = enterWorld(gs, sid2, "hero", RemoteA, seq2)
    let pc2 = uint32(ent2.enter.payload["pc"]["id"].getInt)
    check pc2 != pcId
    check ctx.gold[pc2] == 77
    check ctx.locals[pc2]["flag"].intVal == 9
    check abs(ctx.objects[pc2].posX - 7.0'f32) < 0.01'f32
    check abs(ctx.objects[pc2].posY - 8.0'f32) < 0.01'f32

  test "idle disconnect keeps PC for resume; reconnect reattaches same object":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock, useClock = true)
    gs.core.config.idleTimeoutMs = 120_000
    gs.core.config.resumeWindowMs = 60_000
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq)
    discard createChar(gs, sid, "hero", "Aria", RemoteA, seq)
    let ent = enterWorld(gs, sid, "hero", RemoteA, seq)
    let pcId = uint32(ent.enter.payload["pc"]["id"].getInt)
    let ctx = w.host.ctx
    ctx.gold[pcId] = 42
    # idle timeout: core drops the session, PC stays alive in the world
    clock.v += 120_001
    gs.tick()
    check not gs.core.sessions.hasKey(sid)
    check not gs.bindings.hasKey(sid)
    check ctx.objects.hasKey(pcId)
    check gs.resumable.len == 1
    # reconnect inside the resume window reattaches the same PC object
    var seq2 = 0'u32
    let sid2 = authenticate(gs, "ada", RemoteA, seq2)
    let ent2 = enterWorld(gs, sid2, "hero", RemoteA, seq2)
    let pc2 = uint32(ent2.enter.payload["pc"]["id"].getInt)
    check pc2 == pcId
    check ctx.gold[pc2] == 42
    # after the window expires the kept PC is cleaned up
    discard gs.grabOutbox()
    inc seq2
    discard gs.handleDatagram(packet(pkBye, sid2, seq2, %*{}), RemoteA)
    check not ctx.objects.hasKey(pcId)     # bye is deliberate: removed
    check gs.resumable.len == 0

  test "auth resume inside window carries the binding and pushes state":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock, useClock = true)
    gs.core.config.resumeWindowMs = 60_000
    var seq = 0'u32
    let sid = authenticate(gs, "ada", RemoteA, seq)
    discard createChar(gs, sid, "hero", "Aria", RemoteA, seq)
    let ent = enterWorld(gs, sid, "hero", RemoteA, seq)
    let pcId = uint32(ent.enter.payload["pc"]["id"].getInt)
    discard gs.grabOutbox()
    # reconnect 10 s later while the old session is still alive
    clock.v += 10_000
    var seq2 = 0'u32
    inc seq2
    let r0 = gs.handleDatagram(
      packet(pkHello, 0, seq2, %*{"account": "ada"}), RemoteA)
    let chPkt = decoded(r0)[0]
    let ch = challengeFrom(chPkt.sessionId, seq2, r0)
    inc seq2
    let r1 = decoded(gs.handleDatagram(
      packet(pkAuth, chPkt.sessionId, seq2, authPayload("ada", ch)), RemoteA))
    check r1.len >= 2
    check r1[0].kind == pkAuthResult
    check r1[0].payload["resumed"].getBool
    check r1[0].payload["state"].getStr == "in_world"
    var sawState = false
    var areaParts = 0
    for p in r1[1 .. ^1]:
      if p.kind == pkState:
        sawState = true
        check uint32(p.payload["pc"]["id"].getInt) == pcId
      elif p.kind == pkArea: inc areaParts
    check sawState
    check areaParts >= 1
    check not gs.bindings.hasKey(sid)
    check gs.bindings.hasKey(chPkt.sessionId)
    check gs.bindings[chPkt.sessionId].pcId == pcId
    # the old endpoint is no longer bound; the new one can move the PC
    inc seq2
    let mv = decoded(gs.handleDatagram(packet(pkMove, chPkt.sessionId, seq2,
      %*{"x": 3.0, "y": 2.0}), RemoteA))
    check mv[0].kind == pkState

  test "UDP loop world handshake over real sockets":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let clock = ClockBox(v: 1_000_000'i64)
    var gs = newGame(store, w, clock)
    let srvSock = openUdpServer("127.0.0.1", Port(0))
    defer: srvSock.close()
    let (host, port) = srvSock.getLocalAddr()
    let cli = newSocket(Domain.AF_INET, SockType.SOCK_DGRAM,
                        Protocol.IPPROTO_UDP, buffered = false)
    defer: cli.close()
    var buf = newString(2048)
    var rip: IpAddress
    var rport: Port
    cli.sendTo(host, port, packet(pkHello, 0, 1, %*{"account": "ada"}))
    check pollWorldOnce(srvSock, gs, 500)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    let chPkt = decodePacket(buf).get
    check chPkt.kind == pkChallenge
    let ch = challengeFrom(chPkt.sessionId, 1, @[buf])
    cli.sendTo(host, port, packet(pkAuth, chPkt.sessionId, 2,
      authPayload("ada", ch)))
    check pollWorldOnce(srvSock, gs, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    check decodePacket(buf).get.kind == pkAuthResult
    cli.sendTo(host, port, packet(pkCreateChar, chPkt.sessionId, 3,
      %*{"slot": "hero", "name": "Aria", "class": 0}))
    check pollWorldOnce(srvSock, gs, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    check decodePacket(buf).get.kind == pkCharCreated
    cli.sendTo(host, port, packet(pkSelectChar, chPkt.sessionId, 4,
      %*{"slot": "hero"}))
    check pollWorldOnce(srvSock, gs, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    let enter = decodePacket(buf).get
    check enter.kind == pkEnter
    check enter.payload["pc"]["name"].getStr == "Aria"
    # the area snapshot follows as a second datagram
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    check decodePacket(buf).get.kind == pkArea
    cli.sendTo(host, port, packet(pkChat, chPkt.sessionId, 5,
      %*{"text": "loopback"}))
    check pollWorldOnce(srvSock, gs, 500)
    buf = newString(2048)
    discard cli.recvFrom(buf, buf.len, rip, rport)
    let chatMsg = decodePacket(buf).get
    check chatMsg.kind == pkChatMsg
    check chatMsg.payload["text"].getStr == "loopback"

suite "M3.2 character vault documents":
  test "saveCharacter/importCharacter round-trips sheet, items, effects, locals":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    let ctx = w.host.ctx
    let area = ctx.areas[0]
    let rules = w.rules
    var ch = rules.newCharacter(6, [15'i32, 12, 14, 10, 10, 8])
    discard rules.addClassLevel(ch, 0)
    let oldPc = ctx.addObject(okCreature, "hero", "Aria", "pc",
                              areaId = area, isPC = true)
    var o = ctx.objects[oldPc]
    o.posX = 3.0'f32
    o.posY = 4.0'f32
    o.facing = 1.0'f32
    ctx.objects[oldPc] = o
    ctx.chars[oldPc] = ch
    ctx.stateFor(oldPc).hp = ch.currentHp
    ctx.stateFor(oldPc).maxHp = ch.maxHp
    ctx.gold[oldPc] = 123
    # item with a property, in inventory and equipped
    let sword = newItem(ctx, 1, resref = "sword", tag = "sword", name = "Sword")
    let ip = createProperty(ctx, 1, 0, 0, 0, 0, 0)
    discard addItemProperty(ctx, sword, ip, -1, 0, w.simMs)
    doAssert addItemToInventory(ctx, sword, oldPc)
    let oldItem = sword
    # applied effect
    let tplId = ctx.nextEffectId
    inc ctx.nextEffectId
    ctx.effects[tplId] = Effect(id: tplId, effectType: EffectTypeDamageResistance,
      subtype: SubtypeMagical, durationType: -1, creator: 0,
      vsRace: -1, vsLawChaos: -1, vsGoodEvil: -1, ints: @[1'i32, 5'i32],
      floats: @[], strings: @[], objects: @[], links: @[], children: @[],
      expireMs: high(int64), nextTickMs: high(int64))
    let effH = applyEffect(ctx, tplId, oldPc, DurationTypePermanent, 0)
    check effH != 0
    let oldEff = effH
    # locals: int, string, object, location
    let loc = ctx.newLocationHandle(Location(areaId: area, x: 9.0'f32,
                                             y: 8.0'f32, z: 0.0'f32))
    var tbl = initTable[string, VmValue]()
    tbl["n"] = vmInt(7)
    tbl["s"] = vmString("keep")
    tbl["selfref"] = vmObject(oldPc)
    tbl["where"] = vmLocation(loc)
    ctx.locals[oldPc] = tbl
    w.questLogs[oldPc] = QuestLog(states: {"q1": 2'i32}.toTable,
                                  xpAwarded: @["q1"])

    let doc = saveCharacter(w, oldPc)
    check parseJson(doc)["format"].getStr == CharacterFormat
    # destroy original, then import into the same world
    discard ctx.destroyObject(oldPc)
    let newPc = importCharacter(w, doc)
    check newPc != 0
    check newPc != oldPc
    check ctx.chars[newPc].maxHp == ch.maxHp
    check ctx.chars[newPc].classes.len == 1
    check ctx.chars[newPc].classes[0].classId == 0
    check ctx.chars[newPc].classes[0].level == 1
    check ctx.gold[newPc] == 123
    check not ctx.gold.hasKey(oldPc)
    # inventory/item/property remapped to fresh handles
    let inv = ctx.inventory[newPc]
    check inv.len == 1
    let newItemId = inv[0]
    check newItemId != oldItem
    check ctx.items.hasKey(newItemId)
    check ctx.items[newItemId].resref == "sword"
    check ctx.items[newItemId].possessor == newPc
    check ctx.items[newItemId].properties.len == 1
    let newProp = ctx.items[newItemId].properties[0]
    check ctx.itemProps.hasKey(newProp)
    check ctx.itemProps[newProp].attachedItem == newItemId
    check ctx.itemProps[newProp].propType == 1
    # effect remapped and resistance intact
    check ctx.appliedEffects.hasKey(newPc)
    check ctx.appliedEffects[newPc].len == 1
    let newEff = ctx.appliedEffects[newPc][0]
    check newEff != oldEff
    check ctx.effects.hasKey(newEff)
    check ctx.effects[newEff].effectType == EffectTypeDamageResistance
    check ctx.effects[newEff].appliedTo == newPc
    check ctx.stateFor(newPc).effectResistance.getOrDefault(1, 0) == 5
    # locals remapped: object -> new PC, location handle valid
    check ctx.locals[newPc]["n"].intVal == 7
    check ctx.locals[newPc]["s"].strVal == "keep"
    check ctx.locals[newPc]["selfref"].objVal == newPc
    let nl = ctx.locals[newPc]["where"].locVal
    check nl != 0
    check ctx.locations.hasKey(nl)
    check ctx.locations[nl].areaId == area
    check ctx.locations[nl].x == 9.0'f32
    # quest log carried
    check w.questLogs[newPc].states["q1"] == 2
    check "q1" in w.questLogs[newPc].xpAwarded
    # position preserved (same area resref)
    check ctx.objects[newPc].areaId == area
    check abs(ctx.objects[newPc].posX - 3.0'f32) < 0.01'f32

  test "invalid character documents are rejected":
    let store = makeStore()
    defer: closeAccountStore(store)
    let w = newTestWorld()
    expect ValueError:
      discard importCharacter(w, "not json")
    expect ValueError:
      discard importCharacter(w, "{\"format\":\"other\",\"version\":1}")
    expect ValueError:
      discard importCharacter(w, "{\"format\":\"newnw-character\",\"version\":99}")
    expect ValueError:
      discard importCharacter(w,
        "{\"format\":\"newnw-character\",\"version\":1,\"objects\":[]}")
