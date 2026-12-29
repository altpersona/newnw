## Game server binding (M3.2): attaches in-world sessions to a World, spawns
## PCs from vault documents, replicates area state, handles movement, chat,
## DM commands and character creation, and preserves PC state across
## disconnects. Spec: formats/net-protocol.md.

import std/[algorithm, json, net, options, posix, sequtils, strutils, tables,
            times]

import newnw/[accounts, combat, metrics, natives, protocol, rules, save,
              server, space, world]

const
  MaxChatLength* = 256
  MaxSlotLength* = 32

proc js(v: SomeInteger): JsonNode = %BiggestInt(v)
proc js(v: uint64): JsonNode = %cast[int64](v)
proc js(v: float32): JsonNode = %float64(v)
proc js(v: bool): JsonNode = %v
proc js(v: string): JsonNode = %v

type
  Binding* = object
    sessionId*: uint32
    pcId*: uint32
    accountId*: int64
    accountName*: string
    slot*: string
    role*: string
    remote*: string
    areaId*: uint32

  Outbound* = object
    remote*: string
    data*: string

  ResumablePc = object
    pcId: uint32
    atMs: int64

  GameServer* = ref object
    core*: ServerCore
    world*: World
    bindings*: Table[uint32, Binding]       # sessionId -> bound PC
    resumable*: Table[string, ResumablePc]  # "accountId/slot" -> kept PC
    pendingKeys: Table[uint32, string]      # sessionId -> presented public key
    areaState*: Table[uint32, Table[uint32, string]]  # area -> object state
    outbox*: seq[Outbound]
    logsCursor*: int
    simSpeed*: float32
    lastRealMs*: int64
    metrics*: ServerMetrics
    onEvent*: proc (event: string; fields: JsonNode)

proc newGameServer*(store: AccountStore; world: World;
                    config = defaultServerConfig();
                    auth: AuthProvider = nil;
                    nowMs: proc (): int64 = nil): GameServer =
  result = GameServer(core: newServerCore(store, auth, config, nowMs),
    world: world,
    bindings: initTable[uint32, Binding](),
    resumable: initTable[string, ResumablePc](),
    pendingKeys: initTable[uint32, string](),
    areaState: initTable[uint32, Table[uint32, string]](),
    outbox: @[],
    logsCursor: if world != nil: world.host.ctx.logs.len else: 0,
    simSpeed: 1.0'f32,
    lastRealMs: 0,
    metrics: newServerMetrics(),
    onEvent: nil)

proc emitEvent(gs: GameServer; event: string; fields: JsonNode = nil) =
  if gs.onEvent != nil: gs.onEvent(event, fields)

proc metricsSnapshot*(gs: GameServer): JsonNode =
  ## Structured metrics record for the live server state (counters + gauges).
  var objs = 0
  var areas = 0
  if gs.world != nil:
    objs = gs.world.host.ctx.objects.len
    areas = gs.world.host.ctx.areas.len
  metricsJson(gs.metrics, wallNowMs(), gs.core.sessions.len, gs.bindings.len,
              objs, areas)

proc jstr(p: JsonNode; key: string; default = ""): string =
  if p.kind == JObject and p.hasKey(key) and p[key].kind == JString:
    p[key].getStr
  else:
    default

proc lastSeqOf(gs: GameServer; sid: uint32): uint32 =
  if gs.core.sessions.hasKey(sid): gs.core.sessions[sid].lastSeq else: 0'u32

proc errReply(sid, seq: uint32; code: string, message = ""): string =
  encodePacket(pkError, sid, seq, %*{"code": code, "message": message},
               FlagReply)

proc dmResult(pkt: Packet; cmd: string; data: JsonNode = nil): string =
  var p = %*{"ok": true, "cmd": cmd}
  if data != nil: p["data"] = data
  encodePacket(pkDmResult, pkt.sessionId, pkt.seq, p, FlagReply)

proc dmErr(pkt: Packet; code, message: string): string =
  encodePacket(pkDmResult, pkt.sessionId, pkt.seq,
               %*{"ok": false, "code": code, "message": message}, FlagReply)

# ---- area snapshot and dynamic state replication ----

proc snapshotObject(ctx: EngineCtx; id: uint32): JsonNode =
  let o = ctx.objects[id]
  result = %*{"id": js(id), "kind": js($o.kind), "tag": js(o.tag),
    "name": js(o.name), "resref": js(o.resref),
    "x": js(o.posX), "y": js(o.posY), "z": js(o.posZ),
    "facing": js(o.facing)}
  case o.kind
  of okCreature:
    result["pc"] = js(o.isPC)
    result["appearance"] = js(o.appearance)
    if ctx.chars.hasKey(id):
      result["hp"] = js(ctx.chars[id].currentHp)
      result["maxHp"] = js(ctx.chars[id].maxHp)
    elif ctx.combat.hasKey(id):
      result["hp"] = js(ctx.combat[id].hp)
      result["maxHp"] = js(ctx.combat[id].maxHp)
  of okDoor:
    result["open"] = js(o.doorOpen)
    result["locked"] = js(o.locked)
    result["useable"] = js(o.useable)
  of okPlaceable:
    result["appearance"] = js(o.appearance)
    result["locked"] = js(o.locked)
    result["useable"] = js(o.useable)
  of okTrigger:
    var poly = newJArray()
    for p in o.triggerPoly:
      poly.add %*[js(p[0]), js(p[1])]
    result["poly"] = poly
    result["type"] = js(o.triggerType)
  else: discard

proc areaSnapshotPayloads*(gs: GameServer; areaId: uint32): seq[JsonNode] =
  ## Splits an area's object snapshot into `pkArea` payloads that each fit
  ## the datagram cap. Part 0..total-1 reassemble in order.
  if gs.world.isNil: return @[]
  let ctx = gs.world.host.ctx
  if areaId == 0 or not ctx.objects.hasKey(areaId): return @[]
  let area = ctx.objects[areaId]
  let header = %*{"id": js(areaId), "resref": js(area.resref),
    "tag": js(area.tag), "name": js(area.name)}
  var ids: seq[uint32] = @[]
  if ctx.residents.hasKey(areaId):
    for id in ctx.residents[areaId]:
      if id != areaId and ctx.objects.hasKey(id): ids.add id
  ids.sort()
  var parts: seq[JsonNode] = @[]
  var cur = newJArray()
  template probeSize(oarr: JsonNode): int =
    ($(%*{"area": header, "part": 99, "total": 99,
          "simMs": js(9_999_999_999'i64), "round": js(9_999_999'i64),
          "time": js("9999/12/31 23:59:59.999"),
          "objects": oarr})).len
  for id in ids:
    let obj = snapshotObject(ctx, id)
    var test = newJArray()
    for x in cur: test.add x
    test.add obj
    if cur.len > 0 and probeSize(test) > MaxPayload:
      parts.add cur
      cur = newJArray()
      cur.add obj
    else:
      cur = test
  parts.add cur
  let total = parts.len
  for i, p in parts:
    result.add %*{"area": header, "part": js(i), "total": js(total),
      "simMs": js(gs.world.simMs), "round": js(gs.world.round),
      "time": js($gs.world.clock.parts), "objects": p}

proc dynamicState(ctx: EngineCtx; id: uint32): string =
  let o = ctx.objects[id]
  var d = %*{"id": js(id), "x": js(o.posX), "y": js(o.posY),
    "z": js(o.posZ), "facing": js(o.facing),
    "open": js(o.doorOpen), "locked": js(o.locked)}
  if o.kind == okCreature:
    var hp = 0'i32
    var maxHp = 0'i32
    var dead = false
    if ctx.chars.hasKey(id):
      hp = ctx.chars[id].currentHp
      maxHp = ctx.chars[id].maxHp
      dead = hp <= 0
    elif ctx.combat.hasKey(id):
      hp = ctx.combat[id].hp
      maxHp = ctx.combat[id].maxHp
      dead = ctx.combat[id].dead
    d["hp"] = js(hp)
    d["maxHp"] = js(maxHp)
    d["dead"] = js(dead)
  $d

proc syncArea(gs: GameServer; areaId: uint32; skipSid = 0'u32) =
  ## Diffs an area's dynamic object state against what was last sent and
  ## queues `pkState` deltas for every bound session in that area.
  if gs.world.isNil or areaId == 0: return
  let ctx = gs.world.host.ctx
  if not ctx.objects.hasKey(areaId): return
  var current = initTable[uint32, string]()
  var ids: seq[uint32] = @[]
  if ctx.residents.hasKey(areaId):
    for id in ctx.residents[areaId]:
      if id != areaId and ctx.objects.hasKey(id): ids.add id
  ids.sort()
  for id in ids: current[id] = dynamicState(ctx, id)
  let old = gs.areaState.getOrDefault(areaId)
  var updates = newJArray()
  for id in ids:
    if not old.hasKey(id) or old[id] != current[id]:
      updates.add parseJson(current[id])
  for id in old.keys:
    if not current.hasKey(id):
      updates.add %*{"id": js(id), "removed": true}
  gs.areaState[areaId] = current
  if updates.len == 0: return
  var chunks: seq[JsonNode] = @[]
  var cur = newJArray()
  for u in updates:
    var test = newJArray()
    for x in cur: test.add x
    test.add u
    if cur.len > 0 and
       ($(%*{"simMs": js(9_999_999_999'i64), "round": js(9_999_999'i64),
             "time": js("9999/12/31 23:59:59.999"),
             "updates": test})).len > MaxPayload:
      chunks.add cur
      cur = newJArray()
      cur.add u
    else:
      cur = test
  chunks.add cur
  for ch in chunks:
    let p = %*{"simMs": js(gs.world.simMs), "round": js(gs.world.round),
      "time": js($gs.world.clock.parts), "updates": ch}
    for sid, b in gs.bindings.pairs:
      if b.areaId != areaId or sid == skipSid: continue
      gs.outbox.add Outbound(remote: b.remote,
        data: encodePacket(pkState, sid, lastSeqOf(gs, sid), p, FlagReply))

proc pumpLogs(gs: GameServer) =
  ## Forwards new World script output (SayString/PrintString) as chat lines
  ## to every in-world session.
  if gs.world.isNil: return
  let logs = gs.world.host.ctx.logs
  if gs.logsCursor > logs.len: gs.logsCursor = logs.len
  while gs.logsCursor < logs.len:
    let line = logs[gs.logsCursor]
    inc gs.logsCursor
    let payload = %*{"channel": "say", "from": js(0), "name": "",
                     "text": js(line)}
    for sid, b in gs.bindings.pairs:
      gs.outbox.add Outbound(remote: b.remote,
        data: encodePacket(pkChatMsg, sid, lastSeqOf(gs, sid), payload,
                           FlagReply))

proc cleanupResumable(gs: GameServer) =
  let now = gs.core.nowMs()
  var expired: seq[string] = @[]
  for key, r in gs.resumable.pairs:
    if now - r.atMs > gs.core.config.resumeWindowMs:
      expired.add key
  for key in expired:
    let r = gs.resumable[key]
    gs.resumable.del(key)
    let ctx = gs.world.host.ctx
    if ctx.objects.hasKey(r.pcId): discard ctx.destroyObject(r.pcId)

proc advance*(gs: var GameServer; elapsedMs: int64) =
  ## Advances the world sim clock (scaled by `simSpeed`), forwards new script
  ## output, refreshes area deltas/snapshots and prunes expired resumable PCs.
  if not gs.world.isNil and elapsedMs > 0:
    let simDelta = int64(float64(elapsedMs) * float64(gs.simSpeed))
    if simDelta > 0:
      gs.world.advance(simDelta)
      gs.metrics.worldSimMs += uint64(simDelta)
      inc gs.metrics.worldTicks
  gs.pumpLogs()
  if gs.world.isNil: return
  let ctx = gs.world.host.ctx
  gs.cleanupResumable()
  var active: Table[uint32, bool] = initTable[uint32, bool]()
  for sid in gs.bindings.keys.toSeq:
    if not gs.bindings.hasKey(sid): continue
    let b = gs.bindings[sid]
    if not ctx.objects.hasKey(b.pcId): continue
    let o = ctx.objects[b.pcId]
    if o.areaId != b.areaId:
      let oldArea = b.areaId
      gs.bindings[sid].areaId = o.areaId
      if oldArea != 0: active[oldArea] = true
      active[o.areaId] = true
      for part in gs.areaSnapshotPayloads(o.areaId):
        gs.outbox.add Outbound(remote: b.remote,
          data: encodePacket(pkArea, sid, lastSeqOf(gs, sid), part, FlagReply))
    else:
      active[b.areaId] = true
  for aid in active.keys:
    gs.syncArea(aid)

# ---- PC attach, save and disconnect ----

proc pcInfoJson(ctx: EngineCtx; pcId: uint32): JsonNode =
  let o = ctx.objects.getOrDefault(pcId)
  var hp = 0'i32
  var maxHp = 0'i32
  if ctx.chars.hasKey(pcId):
    hp = ctx.chars[pcId].currentHp
    maxHp = ctx.chars[pcId].maxHp
  %*{"id": js(pcId), "name": js(o.name), "tag": js(o.tag),
     "area": js(o.areaId), "x": js(o.posX), "y": js(o.posY), "z": js(o.posZ),
     "facing": js(o.facing), "hp": js(hp), "maxHp": js(maxHp)}

proc attachPc(gs: var GameServer; sid: uint32; slot: string):
    tuple[ok: bool, pcId: uint32, detail: string] =
  if gs.bindings.hasKey(sid):
    return (true, gs.bindings[sid].pcId, "")
  if gs.world.isNil: return (false, 0'u32, "no_world")
  if not gs.core.sessions.hasKey(sid):
    return (false, 0'u32, "unknown_session")
  let sess = gs.core.sessions[sid]
  let ctx = gs.world.host.ctx
  let key = $sess.accountId & "/" & slot
  var pcId = 0'u32
  if gs.resumable.hasKey(key):
    let r = gs.resumable[key]
    if gs.core.nowMs() - r.atMs <= gs.core.config.resumeWindowMs and
       ctx.objects.hasKey(r.pcId) and ctx.objects[r.pcId].isPC:
      pcId = r.pcId
    gs.resumable.del(key)
  if pcId == 0:
    let payloadOpt = gs.core.store.vaultGet(sess.accountId, slot)
    if payloadOpt.isNone: return (false, 0'u32, "no_such_char")
    try:
      pcId = importCharacter(gs.world, payloadOpt.get())
    except CatchableError as e:
      return (false, 0'u32, e.msg)
    if pcId == 0: return (false, 0'u32, "bad_save")
  let o = ctx.objects[pcId]
  ctx.pcPublicKeys[pcId] = gs.pendingKeys.getOrDefault(sid, "")
  gs.bindings[sid] = Binding(sessionId: sid, pcId: pcId,
    accountId: sess.accountId, accountName: sess.accountName, slot: slot,
    role: sess.role, remote: sess.remote, areaId: o.areaId)
  (true, pcId, "")

proc savePcToVault(gs: GameServer; b: Binding; pcId: uint32): bool =
  if gs.world.isNil or not gs.world.host.ctx.objects.hasKey(pcId): return false
  try:
    let payload = saveCharacter(gs.world, pcId)
    gs.core.store.vaultPut(b.accountId, b.slot, payload)
    inc gs.metrics.pcSaves
    true
  except CatchableError as e:
    inc gs.metrics.pcSaveFails
    gs.emitEvent("pc_save", %*{"ok": false, "pcId": js(pcId),
      "slot": js(b.slot), "error": js(e.msg)})
    false

proc detachSession(gs: var GameServer; sid: uint32; deliberate: bool) =
  if not gs.bindings.hasKey(sid): return
  let b = gs.bindings[sid]
  gs.bindings.del sid
  gs.emitEvent("leave", %*{"sid": js(sid), "pcId": js(b.pcId),
    "account": js(b.accountName), "slot": js(b.slot),
    "area": js(b.areaId), "deliberate": js(deliberate)})
  if not deliberate: inc gs.metrics.disconnects
  if gs.world.isNil: return
  let ctx = gs.world.host.ctx
  if not ctx.objects.hasKey(b.pcId): return
  discard gs.savePcToVault(b, b.pcId)
  if deliberate:
    discard ctx.destroyObject(b.pcId)
    ctx.pcPublicKeys.del(b.pcId)
  else:
    let key = $b.accountId & "/" & b.slot
    gs.resumable[key] = ResumablePc(pcId: b.pcId, atMs: gs.core.nowMs())

proc tick*(gs: var GameServer) =
  ## Core session expiry plus detaching any binding whose session vanished
  ## (idle timeout): the PC is saved and kept in the world for the resume
  ## window.
  gs.core.tick()
  var gone: seq[uint32] = @[]
  for sid in gs.bindings.keys:
    if not gs.core.sessions.hasKey(sid): gone.add sid
  for sid in gone:
    gs.detachSession(sid, deliberate = false)

# ---- world intents ----

proc handleMove(gs: var GameServer; pkt: Packet): seq[string] =
  let b = gs.bindings[pkt.sessionId]
  if gs.world.isNil or not gs.world.host.ctx.objects.hasKey(b.pcId):
    return @[errReply(pkt.sessionId, pkt.seq, "bad_state")]
  let p = pkt.payload
  if not p.hasKey("x") or p["x"].kind notin {JInt, JFloat} or
     not p.hasKey("y") or p["y"].kind notin {JInt, JFloat}:
    return @[errReply(pkt.sessionId, pkt.seq, "bad_request", "x and y required")]
  let x = float32(p["x"].getFloat())
  let y = float32(p["y"].getFloat())
  let run = p.hasKey("run") and p["run"].kind == JBool and p["run"].getBool
  let ctx = gs.world.host.ctx
  if not gs.world.moveRequest(b.pcId, x, y, run):
    let at = ctx.objects[b.pcId]
    gs.emitEvent("move_rejected", %*{"pcId": js(b.pcId),
      "account": js(b.accountName), "area": js(b.areaId),
      "x": js(x), "y": js(y),
      "px": js(at.posX), "py": js(at.posY), "pz": js(at.posZ)})
    return @[errReply(pkt.sessionId, pkt.seq, "no_path")]
  let o = ctx.objects[b.pcId]
  let payload = %*{"simMs": js(gs.world.simMs), "round": js(gs.world.round),
    "time": js($gs.world.clock.parts), "accepted": js(b.pcId),
    "x": js(o.posX), "y": js(o.posY), "z": js(o.posZ)}
  @[encodePacket(pkState, pkt.sessionId, pkt.seq, payload, FlagReply)]

proc handleChat(gs: var GameServer; pkt: Packet): seq[string] =
  let b = gs.bindings[pkt.sessionId]
  let text = jstr(pkt.payload, "text").strip
  if text.len == 0 or text.len > MaxChatLength:
    return @[errReply(pkt.sessionId, pkt.seq, "bad_request",
                      "text length 1.." & $MaxChatLength)]
  let ctx = gs.world.host.ctx
  let name = if ctx.objects.hasKey(b.pcId): ctx.objects[b.pcId].name
             else: b.accountName
  ctx.logs.add name & ": " & text
  if gs.logsCursor < ctx.logs.len: gs.logsCursor = ctx.logs.len
  let payload = %*{"channel": "say", "from": js(b.pcId), "name": js(name),
    "text": js(text), "area": js(b.areaId)}
  for sid, other in gs.bindings.pairs:
    if other.areaId != b.areaId: continue
    if sid == pkt.sessionId:
      result.add encodePacket(pkChatMsg, sid, pkt.seq, payload, FlagReply)
    else:
      gs.outbox.add Outbound(remote: other.remote,
        data: encodePacket(pkChatMsg, sid, lastSeqOf(gs, sid), payload,
                           FlagReply))

proc dmAllowed(role: string): bool = role in ["dm", "admin"]

proc handleDm(gs: var GameServer; pkt: Packet): seq[string] =
  let b = gs.bindings[pkt.sessionId]
  if not dmAllowed(b.role):
    return @[errReply(pkt.sessionId, pkt.seq, "forbidden", "dm role required")]
  let cmd = jstr(pkt.payload, "cmd").toLowerAscii
  let p = pkt.payload
  let ctx = gs.world.host.ctx
  case cmd
  of "where":
    if not ctx.objects.hasKey(b.pcId): return @[dmErr(pkt, "bad_state", "")]
    let o = ctx.objects[b.pcId]
    let data = %*{"id": js(b.pcId), "area": js(o.areaId), "x": js(o.posX),
      "y": js(o.posY), "z": js(o.posZ), "facing": js(o.facing)}
    @[dmResult(pkt, cmd, data)]
  of "goto":
    if not p.hasKey("x") or p["x"].kind notin {JInt, JFloat} or
       not p.hasKey("y") or p["y"].kind notin {JInt, JFloat}:
      return @[dmErr(pkt, "bad_request", "x and y required")]
    if not ctx.objects.hasKey(b.pcId): return @[dmErr(pkt, "bad_state", "")]
    let o = ctx.objects[b.pcId]
    var dest = Location(areaId: o.areaId, x: float32(p["x"].getFloat()),
      y: float32(p["y"].getFloat()), z: o.posZ, facing: o.facing)
    if p.hasKey("z") and p["z"].kind in {JInt, JFloat}:
      dest.z = float32(p["z"].getFloat())
    let sp = gs.world.spaces.getOrDefault(o.areaId)
    if sp != nil and sp.faces.len > 0:
      let snap = nearestWalkablePoint(sp, dest.x, dest.y)
      dest.x = snap[0]
      dest.y = snap[1]
      dest.z = snap[2]
    gs.world.moves.del(b.pcId)
    if not gs.world.jumpActorTo(b.pcId, dest):
      return @[dmErr(pkt, "bad_request", "jump failed")]
    @[dmResult(pkt, cmd, %*{"area": js(dest.areaId), "x": js(dest.x),
      "y": js(dest.y), "z": js(dest.z)})]
  of "spawn":
    let resref = jstr(p, "resref").toLowerAscii
    if resref.len == 0:
      return @[dmErr(pkt, "bad_request", "resref required")]
    if not ctx.objects.hasKey(b.pcId): return @[dmErr(pkt, "bad_state", "")]
    let o = ctx.objects[b.pcId]
    var x = o.posX + 1.5'f32
    var y = o.posY
    var z = o.posZ
    if p.hasKey("x") and p["x"].kind in {JInt, JFloat}:
      x = float32(p["x"].getFloat())
    if p.hasKey("y") and p["y"].kind in {JInt, JFloat}:
      y = float32(p["y"].getFloat())
    if p.hasKey("z") and p["z"].kind in {JInt, JFloat}:
      z = float32(p["z"].getFloat())
    let nid = gs.world.spawnCreatureTemplateAt(resref, o.areaId, x, y, z,
                                               o.facing)
    if nid == 0:
      return @[dmErr(pkt, "spawn_failed", resref)]
    @[dmResult(pkt, cmd, %*{"id": js(nid), "resref": js(resref),
      "area": js(o.areaId), "x": js(x), "y": js(y), "z": js(z)})]
  of "announce":
    let text = jstr(p, "text").strip
    if text.len == 0:
      return @[dmErr(pkt, "bad_request", "text required")]
    let payload = %*{"channel": "dm", "from": js(b.pcId), "name": js("DM"),
                     "text": js(text)}
    for sid, other in gs.bindings.pairs:
      gs.outbox.add Outbound(remote: other.remote,
        data: encodePacket(pkChatMsg, sid, lastSeqOf(gs, sid), payload,
                           FlagReply))
    @[dmResult(pkt, cmd, %*{"sent": js(gs.bindings.len)})]
  of "heal":
    if not ctx.chars.hasKey(b.pcId): return @[dmErr(pkt, "bad_state", "")]
    var ch = ctx.chars[b.pcId]
    if ch.maxHp <= 0: ch.maxHp = max(1'i32, ch.currentHp)
    ch.currentHp = ch.maxHp
    ctx.chars[b.pcId] = ch
    ctx.stateFor(b.pcId).hp = ch.currentHp
    ctx.stateFor(b.pcId).maxHp = ch.maxHp
    ctx.stateFor(b.pcId).dead = false
    @[dmResult(pkt, cmd, %*{"hp": js(ch.currentHp), "maxHp": js(ch.maxHp)})]
  else:
    @[dmErr(pkt, "unknown_cmd", cmd)]

proc handleCreateChar(gs: var GameServer; sess: Session;
                      pkt: Packet): seq[string] =
  let p = pkt.payload
  let slot = jstr(p, "slot").strip
  if slot.len == 0 or slot.len > MaxSlotLength or slot.contains('/') or
     slot.contains('\\') or slot.contains("..") or
     slot.contains('\0'):
    return @[errReply(pkt.sessionId, pkt.seq, "bad_request", "bad slot name")]
  if gs.core.store.vaultGet(sess.accountId, slot).isSome:
    return @[errReply(pkt.sessionId, pkt.seq, "slot_exists")]
  if gs.world.isNil or gs.world.rules.isNil:
    return @[errReply(pkt.sessionId, pkt.seq, "no_rules")]
  let rules = gs.world.rules
  var race = 6'i32
  var cls = 0'i32
  var gender = 0'i32
  if p.hasKey("race") and p["race"].kind == JInt:
    race = int32(p["race"].getBiggestInt())
  if p.hasKey("class") and p["class"].kind == JInt:
    cls = int32(p["class"].getBiggestInt())
  if p.hasKey("gender") and p["gender"].kind == JInt:
    gender = int32(p["gender"].getBiggestInt())
  var abilities = DefaultAbilities
  if p.hasKey("abilities") and p["abilities"].kind == JArray and
     p["abilities"].len == 6:
    for i in 0 ..< 6:
      if p["abilities"][i].kind == JInt:
        abilities[i] = int32(p["abilities"][i].getBiggestInt())
  var name = jstr(p, "name").strip
  if name.len == 0: name = slot
  if name.len > 64: name = name[0 ..< 64]
  var ch: Character
  try:
    ch = rules.newCharacter(race, abilities, gender)
    discard rules.addClassLevel(ch, cls)
  except CatchableError as e:
    return @[errReply(pkt.sessionId, pkt.seq, "bad_request", e.msg)]
  let ctx = gs.world.host.ctx
  var areaId = ctx.startLocation.areaId
  if areaId == 0 and ctx.areas.len > 0: areaId = ctx.areas[0]
  if areaId == 0 or not ctx.objects.hasKey(areaId):
    return @[errReply(pkt.sessionId, pkt.seq, "no_area")]
  let pcId = ctx.addObject(okCreature, slot.toLowerAscii, name, "pc",
                           areaId = areaId, isPC = true)
  var o = ctx.objects[pcId]
  o.posX = ctx.startLocation.x
  o.posY = ctx.startLocation.y
  o.posZ = ctx.startLocation.z
  o.facing = ctx.startLocation.facing
  ctx.objects[pcId] = o
  ctx.chars[pcId] = ch
  ctx.stateFor(pcId).hp = ch.currentHp
  ctx.stateFor(pcId).maxHp = ch.maxHp
  var payload = ""
  try:
    payload = saveCharacter(gs.world, pcId)
  except CatchableError as e:
    discard ctx.destroyObject(pcId)
    return @[errReply(pkt.sessionId, pkt.seq, "save_failed", e.msg)]
  discard ctx.destroyObject(pcId)
  gs.core.store.vaultPut(sess.accountId, slot, payload)
  gs.emitEvent("char_create", %*{"account": js(sess.accountName),
    "slot": js(slot), "name": js(name)})
  @[encodePacket(pkCharCreated, pkt.sessionId, pkt.seq,
    %*{"ok": true, "slot": slot, "name": name, "class": js(cls),
       "race": js(race), "level": js(ch.totalLevel), "hp": js(ch.maxHp)},
    FlagReply)]

proc handleWorldPacket(gs: var GameServer; pkt: Packet;
                       remote: string): seq[string] =
  if not gs.core.sessions.hasKey(pkt.sessionId):
    return @[errReply(pkt.sessionId, pkt.seq, "unknown_session")]
  if gs.core.sessions[pkt.sessionId].remote != remote:
    return @[]
  if pkt.seq <= gs.core.sessions[pkt.sessionId].lastSeq:
    return @[]
  var sess = gs.core.sessions[pkt.sessionId]
  sess.lastSeq = pkt.seq
  sess.lastSeenMs = gs.core.nowMs()
  gs.core.sessions[pkt.sessionId] = sess
  if pkt.kind == pkCreateChar:
    if sess.state notin {ssAuthenticated, ssInWorld}:
      return @[errReply(pkt.sessionId, pkt.seq, "bad_state")]
    return gs.handleCreateChar(sess, pkt)
  if sess.state != ssInWorld or not gs.bindings.hasKey(pkt.sessionId):
    return @[errReply(pkt.sessionId, pkt.seq, "bad_state", "not in world")]
  inc gs.metrics.worldMsgs
  result =
    case pkt.kind
    of pkMove:
      inc gs.metrics.moveReqs
      gs.handleMove(pkt)
    of pkChat:
      inc gs.metrics.chatMsgs
      gs.handleChat(pkt)
    of pkDm:
      inc gs.metrics.dmCmds
      gs.handleDm(pkt)
    else: @[errReply(pkt.sessionId, pkt.seq, "unexpected_type")]
  gs.pumpLogs()

proc processCoreReplies(gs: var GameServer; replies: seq[string]):
    seq[string] =
  for raw in replies:
    let rOpt = decodePacket(raw)
    if rOpt.isNone:
      result.add raw
      continue
    let r = rOpt.get
    if r.kind == pkEnter and gs.core.sessions.hasKey(r.sessionId):
      let slot = gs.core.sessions[r.sessionId].selectedSlot
      if gs.bindings.hasKey(r.sessionId) and gs.bindings[r.sessionId].slot != slot:
        gs.detachSession(r.sessionId, deliberate = true)
      let at = gs.attachPc(r.sessionId, slot)
      if not at.ok:
        var sess = gs.core.sessions[r.sessionId]
        sess.state = ssAuthenticated
        sess.selectedSlot = ""
        gs.core.sessions[r.sessionId] = sess
        let code = if at.detail == "no_such_char": "no_such_char" else: "bad_save"
        gs.emitEvent("enter_failed", %*{"sid": js(r.sessionId),
          "slot": js(slot), "code": js(code), "detail": js(at.detail)})
        result.add encodePacket(pkError, r.sessionId, r.seq,
          %*{"code": code, "message": at.detail}, FlagReply)
        continue
      var payload = r.payload
      payload["pc"] = pcInfoJson(gs.world.host.ctx, gs.bindings[r.sessionId].pcId)
      result.add encodePacket(pkEnter, r.sessionId, r.seq, payload, FlagReply)
      let b = gs.bindings[r.sessionId]
      gs.emitEvent("enter", %*{"sid": js(r.sessionId),
        "pcId": js(b.pcId), "account": js(b.accountName),
        "slot": js(b.slot), "area": js(b.areaId), "resumed": js(false)})
      for part in gs.areaSnapshotPayloads(b.areaId):
        result.add encodePacket(pkArea, r.sessionId, r.seq, part, FlagReply)
      gs.syncArea(b.areaId, skipSid = r.sessionId)
    elif r.kind == pkAuthResult:
      result.add raw
      let ok = r.payload.hasKey("ok") and r.payload["ok"].kind == JBool and
               r.payload["ok"].getBool
      let resumedVal = r.payload.hasKey("resumed") and
                       r.payload["resumed"].kind == JBool and
                       r.payload["resumed"].getBool
      if not ok:
        let acc = if gs.core.sessions.hasKey(r.sessionId):
                    gs.core.sessions[r.sessionId].requestedAccount else: ""
        gs.emitEvent("auth_fail", %*{"sid": js(r.sessionId),
          "account": js(acc),
          "reason": js(jstr(r.payload, "reason"))})
      elif gs.core.sessions.hasKey(r.sessionId):
        let sess = gs.core.sessions[r.sessionId]
        gs.emitEvent("auth_ok", %*{"sid": js(r.sessionId),
          "account": js(sess.accountName), "role": js(sess.role),
          "resumed": js(resumedVal)})
        if sess.state == ssInWorld and sess.selectedSlot.len > 0 and
           not gs.bindings.hasKey(r.sessionId):
          let oldSid = sess.resumedFrom
          if oldSid != 0 and gs.bindings.hasKey(oldSid):
            var b = gs.bindings[oldSid]
            gs.bindings.del oldSid
            b.sessionId = r.sessionId
            b.remote = sess.remote
            gs.bindings[r.sessionId] = b
          else:
            let at = gs.attachPc(r.sessionId, sess.selectedSlot)
            if not at.ok:
              var s2 = gs.core.sessions[r.sessionId]
              s2.state = ssAuthenticated
              s2.selectedSlot = ""
              gs.core.sessions[r.sessionId] = s2
              result.add encodePacket(pkError, r.sessionId, r.seq,
                %*{"code": "bad_save", "message": at.detail}, FlagReply)
          if gs.bindings.hasKey(r.sessionId):
            let b = gs.bindings[r.sessionId]
            let ctx = gs.world.host.ctx
            if ctx.objects.hasKey(b.pcId):
              gs.bindings[r.sessionId].areaId = ctx.objects[b.pcId].areaId
              gs.emitEvent("enter", %*{"sid": js(r.sessionId),
                "pcId": js(b.pcId), "account": js(b.accountName),
                "slot": js(b.slot), "area": js(b.areaId),
                "resumed": js(true)})
              let payload = %*{"pc": pcInfoJson(gs.world.host.ctx, b.pcId), "resumed": true,
                "simMs": js(gs.world.simMs), "round": js(gs.world.round),
                "time": js($gs.world.clock.parts)}
              result.add encodePacket(pkState, r.sessionId, r.seq, payload,
                                      FlagReply)
              for part in gs.areaSnapshotPayloads(b.areaId):
                result.add encodePacket(pkArea, r.sessionId, r.seq, part,
                                        FlagReply)
    elif r.kind == pkByeAck:
      result.add raw
      gs.emitEvent("bye", %*{"sid": js(r.sessionId)})
      gs.detachSession(r.sessionId, deliberate = true)
    else:
      result.add raw

proc handleDatagramInner(gs: var GameServer; pkt: Packet; raw, remote: string):
    seq[string] =
  if pkt.kind == pkAuth:
    if pkt.payload.hasKey("keys") and pkt.payload["keys"].kind == JArray and
       pkt.payload["keys"].len > 0 and
       pkt.payload["keys"][0].kind == JString:
      gs.pendingKeys[pkt.sessionId] = pkt.payload["keys"][0].getStr
  if pkt.kind in {pkMove, pkChat, pkDm, pkCreateChar}:
    return gs.handleWorldPacket(pkt, remote)
  let replies = gs.core.handleDatagram(raw, remote)
  result = gs.processCoreReplies(replies)
  gs.pumpLogs()

proc handleDatagram*(gs: var GameServer; data, remote: string): seq[string] =
  ## Processes one client datagram. Returns replies to the sending endpoint;
  ## broadcasts (other sessions, world state/chat) queue in `gs.outbox`.
  ## Updates `gs.metrics` and emits structured events.
  inc gs.metrics.packetsIn
  let pktOpt = decodePacket(data)
  if pktOpt.isNone:
    inc gs.metrics.malformed
    gs.emitEvent("malformed", %*{"bytes": js(data.len)})
    return @[]
  let pkt = pktOpt.get
  let outboxBefore = gs.outbox.len
  result = gs.handleDatagramInner(pkt, data, remote)
  if gs.outbox.len > outboxBefore:
    gs.metrics.packetsOut += uint64(gs.outbox.len - outboxBefore)
  gs.metrics.packetsOut += uint64(result.len)
  for raw in result:
    let rOpt = decodePacket(raw)
    if rOpt.isNone: continue
    let r = rOpt.get
    case r.kind
    of pkChallenge:
      inc gs.metrics.sessionsOpened
    of pkError:
      inc gs.metrics.errors
    of pkAuthResult:
      let ok = r.payload.hasKey("ok") and r.payload["ok"].kind == JBool and
               r.payload["ok"].getBool
      if ok:
        inc gs.metrics.authOk
        if r.payload.hasKey("resumed") and r.payload["resumed"].kind == JBool and
           r.payload["resumed"].getBool:
          inc gs.metrics.resumes
      else:
        inc gs.metrics.authFail
    of pkEnter:
      inc gs.metrics.enters
    of pkByeAck:
      inc gs.metrics.byes
    of pkCharCreated:
      inc gs.metrics.createChars
    of pkDmResult:
      if r.payload.hasKey("ok") and r.payload["ok"].kind == JBool and
         not r.payload["ok"].getBool:
        inc gs.metrics.errors
    else:
      discard

# ---- UDP loop driver ----

proc flushOutbox(gs: var GameServer; sock: Socket;
                 log: proc (msg: string) = nil) =
  var i = 0
  while i < gs.outbox.len:
    # move out before deleting: `let o = outbox[i]` is a cursor into the seq
    # and would dangle after delete
    var o = move(gs.outbox[i])
    gs.outbox.delete(i)
    let cut = o.remote.rfind(':')
    if cut <= 0: continue
    let host = o.remote[0 ..< cut]
    var portNum = 0
    try: portNum = parseInt(o.remote[cut + 1 .. ^1])
    except ValueError: continue
    try:
      let ip = parseIpAddress(host)
      sock.sendTo(ip, Port(portNum), o.data)
    except CatchableError as e:
      inc gs.metrics.sendErrors
      gs.emitEvent("send_error", %*{"remote": js(o.remote),
        "error": js(e.msg)})
      if log != nil: log("send error: " & e.msg)

proc pollWorldOnce*(sock: Socket; gs: var GameServer; timeoutMs: int;
                    log: proc (msg: string) = nil): bool =
  ## One UDP loop iteration for a world-backed server: waits up to
  ## `timeoutMs`, handles a datagram if any, advances the world by elapsed
  ## wall time and flushes queued broadcasts.
  var fds = TPollfd(fd: cint(sock.getFd), events: POLLIN, revents: 0)
  let ready = posix.poll(addr fds, 1.Tnfds, timeoutMs.cint)
  if ready > 0:
    var data = newString(2048)
    var ip: IpAddress
    var port: Port
    try:
      let n = sock.recvFrom(data, data.len, ip, port)
      if n > 0:
        let remote = $ip & ":" & $port
        for r in gs.handleDatagram(data, remote):
          try: sock.sendTo(ip, port, r)
          except CatchableError as e:
            inc gs.metrics.sendErrors
            gs.emitEvent("send_error", %*{"remote": js(remote),
              "error": js(e.msg)})
            if log != nil: log("send error: " & e.msg)
        result = true
    except CatchableError as e:
      inc gs.metrics.errors
      gs.emitEvent("recv_error", %*{"error": js(e.msg)})
      if log != nil: log("recv error: " & e.msg)
  let now = int64(epochTime() * 1000.0)
  if gs.lastRealMs == 0:
    gs.lastRealMs = now
  else:
    let dt = max(0'i64, now - gs.lastRealMs)
    gs.lastRealMs = now
    gs.tick()
    gs.advance(dt)
  gs.flushOutbox(sock, log)
