#!/usr/bin/env python3
"""session_usage.py — price this directory's Claude Code sessions (read-only).

Claude Code writes one transcript per session under
~/.claude/projects/<cwd with / and . replaced by ->/<session-id>.jsonl. Each
model response appears there once per content block, all with the same
message.id and the same usage, so a response is counted once per id.

usage: session_usage.py                    every response in this directory
        --since EPOCH                      only responses at or after EPOCH (seconds)
        --since-seg EPOCH                  also total them since this epoch
        --session ID                       also total this one session alone
        --root DIR                         the project directory (default: this repo)
prints one JSON object:
  requests, credits        Z.ai Coding Plan models: plan credits at the plan
                          rates, x1 Mon-Fri 06:00-10:00 UTC and x0.5 otherwise
  usd                      OpenCode Go models at list price, dollars
  allowance                the Go spend as it counts against the Go allowance:
                          list price x2 Mon-Fri 01:00-04:00 and 06:00-10:00 UTC
  seg_*                    the same three since --since-seg
  sess_*                   the same three for --session, plus sess_context and
                          sess_hit: its newest response's prompt tokens and cache hit %
  last_context, last_hit   the newest response's prompt tokens and cache hit %
  unknown_models           model names without a rate entry (counted, not priced)
Verified 2026-12-20: one dry run priced at 11.09 credits here, 11 on the plan
counter (GLM-5.4); the Go rates are the model's entry at
https://opencode.ai/inference/go/v1/models. Verified 2026-12-30: the Flash
promo rate priced one uncached call at 10.4 here, 10 on the counter; the
promo runs to 2027-01-31 (docs.z.ai/devpack/overview).
"""
import argparse
import glob
import json
import os
import re
import sys
from datetime import datetime, timezone

# Z.ai plan, credits per 10k tokens at the standard rate: fresh, cached, output
ZAI = {"glm-5.4": (4.6, 1.1, 16.0), "glm-5.3": (6.9, 1.7, 24.0)}
FLASH_PROMO_END = datetime(2027, 1, 31, 16, 0, tzinfo=timezone.utc).timestamp()
# OpenCode Go, dollars per million tokens: fresh, cached read, output
GO = {"deepseek-v4.1-flash": (0.15, 0.003, 0.6)}


def epoch(iso):
    try:
        return datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        return 0.0


def zai_rates(model, t):
    if model == "glm-5.3-flash":
        return (1.15, 0.28, 4.0) if t < FLASH_PROMO_END else (2.3, 0.56, 8.0)
    return ZAI.get(model)


def price(model, t, fresh, cached, output):
    """-> (credits, dollars, allowance dollars) for one response; None if unknown."""
    r = zai_rates(model, t)
    if r:
        dt = datetime.fromtimestamp(t, timezone.utc)
        peak = dt.weekday() < 5 and 6 <= dt.hour < 10
        return ((fresh * r[0] + cached * r[1] + output * r[2]) / 10000.0) * (1 if peak else 0.5), 0.0, 0.0
    r = GO.get(model)
    if r:
        usd = (fresh * r[0] + cached * r[1] + output * r[2]) / 1e6
        dt = datetime.fromtimestamp(t, timezone.utc)
        peak = dt.weekday() < 5 and (1 <= dt.hour < 4 or 6 <= dt.hour < 10)
        return 0.0, usd, usd * (2 if peak else 1)
    return None


class Totals:
    def __init__(self):
        self.n = self.credits = self.usd = self.allowance = 0
        self.context = self.hit = 0
        self.t = 0.0

    def add(self, p, context, hit, t):
        self.n += 1
        self.credits += p[0]
        self.usd += p[1]
        self.allowance += p[2]
        if t >= self.t:
            self.t, self.context, self.hit = t, context, hit

    def out(self, prefix, session=False):
        d = {prefix + "requests": self.n, prefix + "credits": round(self.credits, 2),
             prefix + "usd": round(self.usd, 6), prefix + "allowance": round(self.allowance, 6)}
        if session:
            d[prefix + "context"] = self.context
            d[prefix + "hit"] = round(self.hit, 1)
        return d


def main():
    ap = argparse.ArgumentParser(description="price Claude Code sessions in this directory")
    ap.add_argument("--since", type=float, default=0)
    ap.add_argument("--since-seg", type=float, default=None)
    ap.add_argument("--session", default=None)
    ap.add_argument("--root", default=None)
    a = ap.parse_args()
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.realpath(a.root or os.path.join(here, ".."))
    tdir = os.path.join(os.path.expanduser("~/.claude/projects"), re.sub(r"[/.]", "-", root))

    floor_ = min(x for x in (a.since, a.since_seg) if x is not None)
    window_wanted = a.since > 0 or a.since_seg is not None
    win = Totals()
    seg = Totals()
    sess = Totals()
    unknown = set()
    seen = set()
    # newest first, so a tie on time is won by the newest file
    for f in sorted(glob.glob(os.path.join(tdir, "**", "*.jsonl"), recursive=True),
                    key=os.path.getmtime, reverse=True):
        own = a.session and (os.path.basename(f) == a.session + ".jsonl"
                             or ("/%s/" % a.session) in f)
        if not own and (not window_wanted or os.path.getmtime(f) < floor_ - 60):
            continue
        try:
            fh = open(f, encoding="utf-8", errors="replace")
        except OSError:
            continue
        with fh:
            for line in fh:
                if '"assistant"' not in line:
                    continue
                try:
                    o = json.loads(line)
                except json.JSONDecodeError:
                    continue  # a transcript still being written ends mid-line
                if o.get("type") != "assistant":
                    continue
                m = o.get("message") or {}
                u = m.get("usage") or {}
                if not isinstance(u.get("input_tokens"), int):
                    continue
                mid = m.get("id")
                if mid:
                    if mid in seen:
                        continue
                    seen.add(mid)
                t = epoch(o.get("timestamp"))
                model = (m.get("model") or "").lower()
                cached = u.get("cache_read_input_tokens") or 0
                fresh = u.get("input_tokens") or 0
                created = u.get("cache_creation_input_tokens") or 0
                context = fresh + cached + created
                p = price(model, t, fresh + created, cached, u.get("output_tokens") or 0)
                if p is None:
                    unknown.add(model or "?")
                    p = (0.0, 0.0, 0.0)
                hit = 100.0 * cached / context if context else 0.0
                if t >= a.since:
                    win.add(p, context, hit, t)
                if a.since_seg is not None and t >= a.since_seg:
                    seg.add(p, context, hit, t)
                if own:
                    sess.add(p, context, hit, t)

    out = win.out("", session=True)
    out["last_context"], out["last_hit"] = out.pop("context"), out.pop("hit")
    out.update(seg.out("seg_"))
    out.update(sess.out("sess_", session=True))
    out["unknown_models"] = sorted(unknown)
    json.dump(out, sys.stdout)
    print()


if __name__ == "__main__":
    main()
