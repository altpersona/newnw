#!/usr/bin/env python3
"""Normalize an nwnxee server log into canonical event lines (P0.5 prototype).

Channel: the NWNX_ServerLogRedirector lines only (one line per engine log
line; the raw NWN log tail and container shell output are ignored to avoid
duplicated/echoed events). Strips timestamps and prefixes, filters known
load-time noise, then emits JSONL: {"seq": N, "event": "<text>"}.

Usage: python3 tools/oracle/normalize.py <log> [-o out.jsonl] [--keep-pattern RE]
"""

import argparse
import json
import re

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
NWNX = re.compile(
    r"^[IWE] \[\d\d:\d\d:\d\d\] \[NWNX_ServerLogRedirector\] \[[^\]]+\] \(Server\) (.*)$"
)
HEADER = re.compile(
    r"^([A-Z][a-z]{2} [A-Z][a-z]{2} +\d+ \d\d:\d\d:\d\d(?: \d{4})?$|-+$|Messages for:)"
)
# Engine/loading noise: not semantic events for the oracle log.
NOISE_SUBSTR = (
    "Module 2da cache fingerprint",
    "Starting to load 2da cache object",
    "Unable to load 2da cache object",
    "RunLookupLoop", "RunNextLoop", "MakeLookupLoop", "FileEnd for",
    "Loading module ", "Loading Module",
    "Loading NWN resources", "Loading Plugin", "Loading NWScript",
    "Deleting composite bonus list",
)


def canonical_lines(text: str):
    seen = []
    for raw in text.splitlines():
        line = ANSI.sub("", raw).rstrip("\r")
        m = NWNX.match(line)
        if not m:
            continue
        msg = m.group(1).strip()
        if not msg or HEADER.match(msg):
            continue
        if any(s in msg for s in NOISE_SUBSTR):
            continue
        if not seen or seen[-1] != msg:
            seen.append(msg)
    return seen


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("-o", "--out")
    ap.add_argument("--keep-pattern")
    args = ap.parse_args()
    text = open(args.log, errors="replace").read()
    lines_ = canonical_lines(text)
    if args.keep_pattern:
        rx = re.compile(args.keep_pattern)
        lines_ = [l for l in lines_ if rx.search(l)]
    out = [json.dumps({"seq": i, "event": l}, ensure_ascii=False)
           for i, l in enumerate(lines_)]
    if args.out:
        open(args.out, "w").write("\n".join(out) + "\n")
    else:
        print("\n".join(out))


if __name__ == "__main__":
    main()
