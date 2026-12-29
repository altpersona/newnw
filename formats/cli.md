# newnw CLI specification (content pipeline)

_Status: 2026-12-26, M0.5. Binary: `bin/newnw` (built with
`nim c -o:bin/newnw src/newnw.nim`). Default DB: `data/db/content.sqlite`._

## Commands

| Command | Purpose |
|---|---|
| `newnw --version` / `--help` | version / usage |
| `newnw resman stats --root <dir> [...]` | layer stack + resource census (M0.1/M0.2) |
| `newnw import --root <dir> [--db <path>] [--force\|--rebuild] [--language en] [--userdir <dir>] [--hak a,b] [--module m.mod] [--dirs d] [--erfs a,b] [--no-sysovr]` | import layer stack into content DB (M0.4) |
| `newnw query [--db <path>] "<sql>"` | run SQL; SELECT/WITH/PRAGMA/EXPLAIN rows printed tab-separated (no header); other statements print affected rows |
| `newnw db info [--db <path>]` | schema version, integrity, table counts |
| `newnw layers list [--db <path>]` | layers table: id, layer_key, kind, priority, sig[0..12], source_date, enabled (priority desc) |
| `newnw layers show <id\|key> [--db <path>]` | layer metadata + resource/GFF/2DA/TLK counts |
| `newnw layers enable\|disable <id\|key> [--session <id>] [--db <path>]` | toggle a layer in `session_layers` (default session `default`) |
| `newnw dump twoda <sheet> [--session <id>] [--db <path>]` | effective 2DA as TSV; missing/`****` cells shown as `****` |
| `newnw dump tlk <strref> [--language en] [--db <path>]` | effective TLK text for a strref (highest-priority layer) |
| `newnw dump gff <resref> [--kind <kind>] [--session <id>] [--db <path>]` | effective GFF object's stored canonical JSON |
| `newnw bic import <file.bic> [--out <save.json>]` | import a BIC character into a `newnw-save` JSON document (stdout without `--out`) |

- Layer refs: numeric id, exact `layer_key` (e.g. `base:data/base`,
  `module:PRC8_Tester.mod`), or a unique substring (`base`, `PRC8_Tester`).
- Read commands refuse a missing DB (no accidental empty DB creation except
  `import`, which creates/initializes it).
- Exit 0 on success, 1 on error, 2 on usage error.
- `dump` commands read the session's **effective** view; disable a layer with
  `layers disable` to fall back to the next enabled layer.

## Gate-query examples

```
newnw query --db data/db/content.sqlite \
  "SELECT class_id, label, hit_die, level, bab FROM v_classes_bab WHERE label='Barbarian' ORDER BY level"
newnw dump twoda classes --db data/db/content.sqlite
newnw dump gff blackhatbandi001 --kind utc --db data/db/content.sqlite
```

## Verified 2026-12-26 (M0.5)

On `/tmp/newnw_base.sqlite` (base + PRC8_Tester module) and
`/tmp/newnw_tlk.sqlite` (base + prc8_consortium.tlk layer):

- `db info`: `schema_version: 1`, `integrity: ok`, content_layers 2,
  resources 100,149, gff_objects 6,787, twoda_sheets 601,
  twoda_cells 280,123.
- `layers list`: module priority 500 then base 0; `layers show module:PRC8_Tester.mod`
  → 292 resources / 188 GFF.
- `query` on `v_classes` → `0\tBarbarian\t12`.
- `dump twoda classes` → header columns + `0 Barbarian … 12 CLS_ATK_1 …`
  matching `nwn resman cat` output.
- `dump tlk 12336` → "Listen to me, comrades! …".
- `dump gff blackhatbandi001 --kind utc` → canonical UTC JSON.
- `layers disable` then `list` shows `enabled=0`; `layers enable` restores.

Tests: `tests/dbcli_tests.nim` (resolveLayerId id/key/substring/missing;
layer counts; `twodaText` cell reconstruction with `****`; disabled layer
absent from effective view) — 15/15 total pass.

## Server-state commands (M3.1, 2026-12-28)

Default server-state DB: `data/db/server-state.sqlite` (separate from the
content DB). Specs: `formats/accounts.md`, `formats/net-protocol.md`.

| Command | Purpose |
|---|---|
| `newnw account create <name> [--role player\|dm\|admin] [--db <path>]` | create an account; password is one stdin line; creates the state DB + parent dir when missing |
| `newnw account list [--db <path>]` | id, name, display name, role, active/banned, last login |
| `newnw account passwd <name> [--db <path>]` | set password from one stdin line |
| `newnw account set-role <name> <role> [--db <path>]` | change role |
| `newnw account ban\|unban <name> [--reason <text>] [--db <path>]` | account ban flag |
| `newnw account delete <name> [--db <path>]` | delete account, vault and identity links |
| `newnw cdkey import <cdkey.ini> [--account <name>] [--db <path>]` | import valid enabled keys (warnings on stderr; optional account link) |
| `newnw cdkey list [--db <path>]` | identities (public key, product, slot, account id, enabled, fingerprint) and key bans |
| `newnw cdkey ban\|unban <public-key> [--reason <text>] [--db <path>]` | ban/unban by 8-char public part |
| `newnw server [--db <path>] [--bind 127.0.0.1] [--port 27000] [--module <name>] [--root data/base] [--hak <path>]... [--module-file <path>] [--user-dir <dir>] [--speed <float>]` | run the world-backed UDP control server loop (reads accounts/vaults from the state DB; loads the content stack + module when `--root` exists) |

- Account, cdkey and server commands refuse a missing state DB (except
  `account create`). Verification 2026-12-28: create/passwd/list/ban/unban/
  set-role/delete and cdkey import/list ran against a temp DB; `newnw server
  --port 0` printed `newnw server listening on udp://127.0.0.1:<port>`
  and stayed in the poll loop until killed by `timeout`.
- M3.2 server flags: `--root` (content root, default `data/base`), repeatable
  `--hak <path>`, `--module-file <path>` (module to load), `--user-dir <dir>`
  (override/development layers), `--speed <float>` (sim seconds per real
  second, default 1.0). The listening line also reports the loaded area
  count. Headless container deploy via root `Dockerfile` + `docker-compose.yml`
  (see `formats/net-protocol.md`); verified 2026-12-28 by `docker build` and
  smoke-running auth-only server + `account` CLI inside the image.

## M3.3 server metrics/logs and soak driver

`newnw server` gains `--metrics-file <path>` (append JSONL metrics snapshots),
`--metrics-interval <sec>` (default 60, 0 disables; startup + periodic + on
SIGINT/SIGTERM), `--log-file <path>` (append JSONL event log) and
`--log-json` (stderr log lines as JSONL). Record fields and events are
specified in `formats/net-protocol.md`.

```
newnw soak --url <host:port> --client <account>:<password>[:slot] [--client ...]
           [--slot <name>] [--cycles N] [--duration-s <sec>] [--moves N]
           [--chats N] [--reconnect-every N] [--gap-ms N] [--timeout-ms N]
           [--no-create] [--progress]
```

`soak` runs the headless soak client (co-op phase + repeated
connect/enter/move/chat/bye cycles with periodic reconnect-resume), prints a
`soak_report` JSON document to stdout and exits 0 on success, 1 on failure,
2 on usage error. `--slot` is the default vault slot for clients without an
explicit third `--client` field; `--no-create` refuses to create a missing
character; `--progress` writes JSONL progress lines to stderr.

Local wrapper (builds the state DB/accounts, starts and stops the server):

```
tools/soak/run_soak.sh --duration-s 60 [--cycles N] [--module-file PATH]
                       [--root DIR] [--port PORT] [--report-dir DIR]
```

Exit 0 when the soak report is ok. Outputs under the report directory:
`metrics.jsonl`, `server.jsonl`, `server.out`, `server.err`,
`soak-progress.jsonl`, `soak-report.json` (plus `state.sqlite`).
