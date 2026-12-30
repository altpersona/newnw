# LESSONS — newnw

- Nim compiler switches (`--path`, `--warning[...]`) belong in `nim.cfg`, not
  in `config.nims` (NimScript config rejects raw `--` flag lines).
- `../nwn/bin/nwn` output lines carry a trailing `\r` (CRLF); strip CR before
  diffing its output against newnw's.
- `nwn erf -x -f <file>` extracts into the current directory; do it in a temp
  dir, never in the repo.
- neverwinter 2.1.1 `readTwoDA` raises `IndexDefect` on 2DAs whose rows are
  all empty (pops the last row then indexes -1); `importer.readTwoDASafe`
  falls back to header/default parsing.
- Unattended sessions must hand off at ~100k context: segment #31 ran to
  261k context (111 requests, cache-hit but ~15 credits/request by the end)
  and billed 1,106.94 credits in 29 minutes — cost per request grows
  linearly with context. The wrapper now kills sessions at 120k tokens
  (`SESSION_CONTEXT_MAX`).
