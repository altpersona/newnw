#!/usr/bin/env python3
"""Filter normalized oracle event JSONL to one event prefix, renumbering seq.

Usage: filter_events.py <events.jsonl> <prefix> <out.jsonl>
"""
import json
import sys

src, prefix, out = sys.argv[1:4]
seq = 0
with open(src, encoding="utf-8") as fi, open(out, "w", encoding="utf-8") as fo:
    for line in fi:
        line = line.strip()
        if not line:
            continue
        ev = json.loads(line).get("event", "")
        if not ev.startswith(prefix):
            continue
        fo.write(json.dumps({"seq": seq, "event": ev}) + "\n")
        seq += 1
print("wrote %d %s events to %s" % (seq, prefix, out))
