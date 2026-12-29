## Live probe of the Nim legacy client against a stock NWN:EE nwserver
## (M3.5 WP3/WP4): handshake/login, character list + select, enter module
## (waypoint response, Module_Loaded, full Area_ClientArea decode,
## Area_Loaded, RunModule), chat echo, dialog open + reply, Device echo
## decode, and DriveControl movement.
##
## Usage:
##   nim c -r --path:src tools/legacy_spike/legacy_probe.nim \
##     [host=127.0.0.1] [port=5121] [name=p06player] [password=x] \
##     [cdkey-ini=~/.local/share/Neverwinter Nights/cdkey.ini] \
##     [resref=<first char-list entry>] [dialog-id=552]
##
## dialog-id defaults to the PRC8_Tester area001 shopkeeper (object id 552
## on a fresh stock server run); override it on another module.

import std/[os, strutils]
import newnw/[legacy_client, legacy_msg]

const
  DefaultCdKeyIni = "~/.local/share/Neverwinter Nights/cdkey.ini"
  MajorGameObjUpdate = 0x05'u8
  DefaultDialogId = 552'u32

proc selfPositionsIn(m: string): seq[(float32, float32)] =
  ## Best-effort scan of a GameObjUpdate ObjList message (0x05/0x01) for
  ## self 'U' updates carrying the quantized x/y position (flag bit 0).
  if m.len < 7 or byte(m[1].ord) != MajorGameObjUpdate or
      byte(m[2].ord) != 0x01:
    return
  let bodyEnd = int(uint32(m[3].ord) or (uint32(m[4].ord) shl 8) or
                    (uint32(m[5].ord) shl 16) or (uint32(m[6].ord) shl 24))
  let body = m[7 ..< min(bodyEnd, m.len)]
  var i = 0
  while i + 16 <= body.len:
    if byte(body[i].ord) == 0x55 and byte(body[i + 1].ord) == 0x05 and
        byte(body[i + 2].ord) == 0xFF and byte(body[i + 3].ord) == 0xFF and
        byte(body[i + 4].ord) == 0xFF and byte(body[i + 5].ord) == 0xFF:
      let flags = uint32(body[i + 6].ord) or
                  (uint32(body[i + 7].ord) shl 8) or
                  (uint32(body[i + 8].ord) shl 16) or
                  (uint32(body[i + 9].ord) shl 24)
      if (flags and 1) != 0 and flags < 0x100000:
        let xr = int(uint16(body[i + 10].ord) or
                     (uint16(body[i + 11].ord) shl 8))
        let yr = int(uint16(body[i + 12].ord) or
                     (uint16(body[i + 13].ord) shl 8))
        result.add (float32(xr) / 100.0'f32, float32(yr) / 100.0'f32)
    inc i

proc drainQuiet(c: var LegacyClient; quietRounds = 2;
                sliceMs = 300; maxRounds = 12) =
  var quiet = 0
  var rounds = 0
  while quiet < quietRounds and rounds < maxRounds:
    let msgs = c.pumpFrames(sliceMs)
    if msgs.len == 0:
      inc quiet
    else:
      quiet = 0
    inc rounds

proc main() =
  var args: seq[string] = @[]
  for a in commandLineParams(): args.add a
  let host = if args.len > 0: args[0] else: "127.0.0.1"
  let port = if args.len > 1: parseInt(args[1]) else: 5121
  let name = if args.len > 2: args[2] else: "p06player"
  let password = if args.len > 3: args[3] else: "x"
  let cdkeyIni = if args.len > 4: args[4]
                 else: DefaultCdKeyIni.expandTilde
  let wantResref = if args.len > 5: args[5] else: ""
  let dialogId = if args.len > 6: uint32(parseInt(args[6]))
                 else: DefaultDialogId
  try:
    var c = connectLogin(host, port, name, password, cdkeyIni)
    defer: c.close()
    echo "login ok " & versionString(c.lastLogin)

    let chars = c.requestCharacterList()
    echo "char-list entries: " & $chars.entries.len
    for i, e in chars.entries:
      var cls = ""
      for cl in e.classes:
        cls.add " (" & $cl.classId & "," & $cl.level & ")"
      echo "  entry[" & $i & "] first='" & e.firstName.text &
           "' last='" & e.lastName.text & "' resref='" & e.resref &
           "' portrait='" & e.portrait & "' classes=" & cls
    var resref = wantResref
    if resref.len == 0 and chars.entries.len > 0:
      resref = chars.entries[0].resref
    if resref.len == 0:
      quit("probe failed: no character to select", 1)

    echo "selecting '" & resref & "'"
    let enter = c.enterModule(resref)
    if not enter.ok:
      quit("probe failed: enter module failed err=0x" &
           toHex(enter.failError, 2) & " (confirmed=" & $enter.confirmed &
           " moduleInfo=" & $enter.moduleInfoSeen & " area=" &
           $enter.areaSeen & ")", 1)
    echo "entered module: areaId=" & $enter.area.areaId &
         " resref='" & enter.area.resref & "' name='" & enter.area.name.text &
         "' pos=(" & $enter.area.x & "," & $enter.area.y & "," &
         $enter.area.z & ") facing=" & $enter.area.facing &
         " msgs=" & $enter.messages
    if enter.area.tileset.len == 0 or enter.area.tiles.len == 0 or
        enter.area.tiles.len !=
          int(enter.area.tilesetWidth) * int(enter.area.tilesetHeight):
      quit("probe failed: area payload tiles not decoded (tileset='" &
           enter.area.tileset & "', tiles=" & $enter.area.tiles.len &
           ", grid=" & $enter.area.tilesetWidth & "x" &
           $enter.area.tilesetHeight & ")", 1)
    echo "area payload ok: tileset='" & enter.area.tileset & "' grid=" &
         $enter.area.tilesetWidth & "x" & $enter.area.tilesetHeight &
         " tiles=" & $enter.area.tiles.len & " firstTile=" &
         $enter.area.tiles[0].tileId & " objects=" &
         $enter.area.areaObjects.len & " pins=" & $enter.area.mapPins.len
    drainQuiet(c)

    # Chat: server echoes Chat_Talk (0x09/0x01) to the area.
    let chatText = "wp3 probe hello"
    c.sendMessage(chatTalk(chatText))
    var chatEchoed = false
    var chatSpeaker = 0'u32
    for round in 0 ..< 8:
      for m in c.pumpFrames(250):
        if m.len >= 3 and byte(m[0].ord) == DirServerToClient and
            byte(m[1].ord) == MajorChat and byte(m[2].ord) == 0x01:
          let msg = parseServerChat(m)
          if msg.text == chatText:
            chatEchoed = true
            chatSpeaker = msg.speakerId
      if chatEchoed: break
    if not chatEchoed:
      quit("probe failed: chat echo not received", 1)
    echo "chat ok: speaker=0x" & toHex(chatSpeaker, 8) & " text='" &
         chatText & "'"

    # Dialog: open on the shopkeeper, parse entry + replies, pick reply 0.
    c.sendMessage(inputDialog(dialogId))
    var entry: DialogEntry
    var replies: DialogReplies
    var gotEntry = false
    var gotReplies = false
    for round in 0 ..< 10:
      for m in c.pumpFrames(250):
        if m.len < 3 or byte(m[0].ord) != DirServerToClient: continue
        let major = byte(m[1].ord)
        let minor = byte(m[2].ord)
        if major == MajorDialog and minor == 0x01:
          entry = parseDialogEntry(m)
          gotEntry = true
        elif major == MajorDialog and minor == 0x02:
          replies = parseDialogReplies(m)
          gotReplies = true
      if gotEntry and gotReplies: break
    if not gotEntry:
      quit("probe failed: no dialog entry from object " & $dialogId, 1)
    echo "dialog entry ok: creature=" & $entry.creatureId &
         " owner=" & $entry.ownerId & " player=" & $entry.playerId &
         " text='" & entry.text.text & "' replies=" & $replies.replies.len
    for opt in replies.replies:
      echo "  reply id=" & $opt.id & " text='" & opt.text.text & "'"
    var echoCount = 0
    if replies.replies.len > 0:
      let chosen = replies.replies[0]
      c.sendMessage(dialogReply(dialogId, chosen.id, 0'u8, replies.nodeId))
      var reaction = 0
      for round in 0 ..< 10:
        for m in c.pumpFrames(250):
          if m.len < 3 or byte(m[0].ord) != DirServerToClient: continue
          let major = byte(m[1].ord)
          let minor = byte(m[2].ord)
          # Device echo (0x36/0x02 request, 0x36/0x03 response): decode
          # the opaque payload, then keep counting other messages.
          if major == 0x36 and (minor == 0x02 or minor == 0x03):
            echoCount.inc
            discard parseDeviceEcho(m)
            continue
          # Ignore module time / object updates.
          if (major == 0x03 and minor == 0x03) or major == 0x05:
            continue
          inc reaction
      if reaction == 0:
        quit("probe failed: no response after dialog reply", 1)
      echo "dialog reply ok: reply id=" & $chosen.id & " reactionMsgs=" &
           $reaction & " deviceEchoMsgs=" & $echoCount
    else:
      echo "dialog replies empty (entry only)"

    # Movement: DriveControl destination near the spawn position; check
    # self position updates from GameObjUpdate ObjList messages.
    let startX = enter.area.x
    let startY = enter.area.y
    let destX = startX + 2.0'f32
    let destY = startY
    c.sendMessage(inputDriveControl(destX, destY, enter.area.areaId,
                                    0'u16, 0'u8, 0'u8))
    var moved = false
    var lastPos = (startX, startY)
    for round in 0 ..< 10:
      for m in c.pumpFrames(250):
        for pos in selfPositionsIn(m):
          if abs(pos[0] - startX) > 0.05'f32 or
              abs(pos[1] - startY) > 0.05'f32:
            moved = true
            lastPos = pos
      if moved: break
    if not moved:
      quit("probe failed: no movement position update after DriveControl", 1)
    echo "movement ok: from (" & $startX & "," & $startY & ") to (" &
         $lastPos[0] & "," & $lastPos[1] & ") dest=(" & $destX & "," &
         $destY & ")"
    echo "WP4 probe PASS"
  except CatchableError as e:
    quit("legacy probe failed: " & e.msg, 1)

main()
