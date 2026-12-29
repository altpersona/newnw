## Server metrics and structured log records (M3.3). Counters live on the
## GameServer (worldserver.nim); this module holds the data shape and the
## JSONL serializers for `metrics` snapshots and server log events.

import std/[json, posix, strutils, times]

type
  ServerMetrics* = object
    startedMs*: int64
    packetsIn*, packetsOut*, malformed*: uint64
    sessionsOpened*, authOk*, authFail*: uint64
    enters*, resumes*, byes*, disconnects*, createChars*: uint64
    worldMsgs*, moveReqs*, chatMsgs*, dmCmds*: uint64
    errors*, sendErrors*: uint64
    worldTicks*, worldSimMs*: uint64
    pcSaves*, pcSaveFails*: uint64

proc wallNowMs*(): int64 = int64(epochTime() * 1000.0)

proc newServerMetrics*(startedMs = wallNowMs()): ServerMetrics =
  ServerMetrics(startedMs: startedMs)

proc currentRssKb*(): int64 =
  ## Current resident set size in KiB (Linux /proc; 0 elsewhere) for leak
  ## checks across soak snapshots.
  when defined(linux):
    try:
      let parts = readFile("/proc/self/statm").splitWhitespace()
      if parts.len >= 2:
        let pageKb = int64(posix.sysconf(posix.SC_PAGESIZE)) div 1024
        return parseBiggestInt(parts[1]) * max(1'i64, pageKb)
    except CatchableError:
      discard
  0

proc metricsJson*(m: ServerMetrics; nowMs: int64; sessions, inWorld: int;
                  worldObjects, areas: int): JsonNode =
  ## One structured metrics snapshot. Gauges (sessions, inWorld, world
  ## size, rssKb) are sampled from live server state.
  %*{
    "type": "metrics",
    "ts": nowMs,
    "uptimeMs": max(0'i64, nowMs - m.startedMs),
    "rssKb": currentRssKb(),
    "sessions": sessions,
    "inWorld": inWorld,
    "worldObjects": worldObjects,
    "areas": areas,
    "packetsIn": m.packetsIn,
    "packetsOut": m.packetsOut,
    "malformed": m.malformed,
    "sessionsOpened": m.sessionsOpened,
    "authOk": m.authOk,
    "authFail": m.authFail,
    "enters": m.enters,
    "resumes": m.resumes,
    "byes": m.byes,
    "disconnects": m.disconnects,
    "createChars": m.createChars,
    "worldMsgs": m.worldMsgs,
    "moveReqs": m.moveReqs,
    "chatMsgs": m.chatMsgs,
    "dmCmds": m.dmCmds,
    "errors": m.errors,
    "sendErrors": m.sendErrors,
    "worldTicks": m.worldTicks,
    "worldSimMs": m.worldSimMs,
    "pcSaves": m.pcSaves,
    "pcSaveFails": m.pcSaveFails
  }

proc eventLine*(event: string; fields: JsonNode = nil;
                ts = wallNowMs()): string =
  ## One JSONL structured log record: `{"ts":...,"event":...}` plus the
  ## event's fields (never overwriting ts/event).
  var o = %*{"ts": ts, "event": event}
  if fields != nil and fields.kind == JObject:
    for k, v in fields:
      if k != "ts" and k != "event": o[k] = v
  $o
