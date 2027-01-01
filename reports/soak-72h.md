# 72 h soak — attempt 4 (the first to finish)

Run: `tools/soak/run_soak.sh --duration-s 259200 --reconnect-every 50
--report-dir reports/soak-72h`, started 2026-12-29 05:31 EST, ended
2027-01-01 05:31 EST (wall clock 259201.4 s = 72.0004 h). Attempt
history: #1 failed at 53 min (move: no accepted state reply, client
race), #2 killed externally, #3 killed on a driver rebuild.

## Result

`soak-report.json`: `ok=true`, zero failures:

| gauge          | value     |
|----------------|-----------|
| cycles         | 305369    |
| sessions       | 305371    |
| enters / byes  | 299265    |
| resumes        | 6106      |
| reconnects     | 6106      |
| moves / chats  | 610740    |
| errors         | 0         |
| timeouts       | 0         |
| areaParts      | 916113    |

Server: `bin/newnw server`, self-reported version **0.31.1** (binary
built 2026-12-29 05:26, untouched by later sessions per the handoff
rule), 5 s metric interval, 51537 metric samples; clean shutdown at
the deadline (no stray processes).

## Memory / gauges

- `worldObjects` flat at 382 start → end.
- `rssKb`: 396 MB at the startup peak, settled to ~36 MB by t≈0.25,
  then a slow creep to 116 MB at the end — late-run growth of
  roughly 1.5–3 MB/h, not flat. Not a 72 h blocker (ok=true, no
  pressure failure) but it is growth, not a plateau; next long run
  should sample heap composition and confirm whether it is allocator
  slack or a real per-cycle leak.
- Log volume: `server.jsonl` ≈ `server.err` ≈ 149 MB each over the
  run (~2 MB/h) — worth a look at the err channel when the creep is
  investigated.

## Verdict

Wall-clock part of the M3 gate **passed**: 72 h, 305 k cycles, two
reconnecting clients, zero client failures and zero server errors.
The gate item stays open for the 2-client LAN co-op run.
