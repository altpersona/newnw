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
