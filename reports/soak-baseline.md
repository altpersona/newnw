# Soak baseline — 2026-12-28 (M3.3)

First baseline run of the headless soak harness on lan-124, local UDP
loopback, PRC8_Tester module (`../prc/PRC8/.../PRC8_Tester.mod`) on
`data/base`, real `bin/newnw` server + `newnw soak` client, two clients
(`soak0`, `soak1`) sharing slot `hero`.

Command:

```
tools/soak/run_soak.sh --duration-s 30 --reconnect-every 5 \
  --moves 2 --chats 2 --report-dir /tmp/soak-baseline
```

## Result

- Status: **OK** (exit 0, no failures, no timeouts, no errors).
- Polished run 30 s budget -> 31.8 s wall (co-op phase + per-client 15 s
  slices), 71 cycles across 2 clients.
- Client stats: sessions 73 (2 co-op + 71 cycles), enters 60, resumes 13,
  reconnects 13 (drop without `bye`, next connect resumed the same PC),
  creates 2, moves 144, chats 144, byes 60, area snapshot parts 219,
  errors 0, timeouts 0.
- Server metrics (final snapshot): packetsIn 691, packetsOut 926, malformed
  0, sessionsOpened 73, authOk 73, authFail 0, enters 60, resumes 13, byes
  60, disconnects 0, createChars 2, worldMsgs 288, moveReqs 144, chatMsgs
  144, dmCmds 0, errors 0, sendErrors 0, worldTicks 1833, worldSimMs 31856,
  pcSaves 60, pcSaveFails 0, worldObjects 382, areas 21.
- Memory: RSS 394,972 KiB at start, 396,600 KiB after 5 s and flat
  (396,604 KiB) for the remaining snapshots — 1.6 MiB world-load/driver
  warmup, no growth across 71 cycles.
- Output sizes: 8 metrics snapshots (5 s interval + start + shutdown), 276
  structured event log lines (73 `auth_ok`, 60 `enter`, 60 `leave`, 60
  `bye`, plus `char_create`/`pc_save` etc.), 71 `soak_progress` lines.

## 72 h soak run

Not executed in the baseline segment (wall-clock). Launch with:

```
tools/soak/run_soak.sh --duration-s 259200 --reconnect-every 50 \
  --report-dir reports/soak-72h
```

Pass criteria for the 72 h gate: `soak-report.json` `ok=true` with
`errors/timeouts` 0; final `metrics.jsonl` has `pcSaveFails`, `sendErrors`,
`malformed`, `disconnects` 0 (disconnects 0 under healthy LAN), `authFail` 0;
`rssKb` and `worldObjects`/`areas` flat across snapshots (no leak / object
accumulation); `sessions`/`inWorld` return to 0 between cycles.
