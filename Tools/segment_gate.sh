#!/bin/bash
# segment_gate.sh — entry check for one unattended development segment.
# Prints GO and exits 0 only when a segment may start; otherwise prints the
# reason and exits 1, so a refused scheduled session costs one request.
# Every attempt is appended to Saved/segment_gate.log (audit trail: when the
# schedule fired, and why a segment did or did not start).
#
#   1. PARKED file in the repo root   — only user-gated work remains, or the
#                                        schedule is paused by hand
#   2. Tools/zai_quota.sh --gate      — plan usage, repo pacing, peak hours
#   3. Saved/segment.lock             — one segment at a time in this tree
#
# The lock is a lease (SEGMENT_LEASE_S, default 3.5 h): the segment removes it
# at wrap-up (Tools/segment_prompt.md); a crashed segment's lock expires, so a
# lost lock cannot block the schedule for good.
#
# Usage: Tools/segment_gate.sh        Exit 0 = GO, 1 = refused.
set -euo pipefail
cd "$(dirname "$0")/.."

say() {  # verdict to the caller and to the audit log
  mkdir -p Saved
  echo "$(date '+%Y-%m-%d %H:%M %Z') $*" >> Saved/segment_gate.log
  echo "$*"
}

[ ! -f PARKED ] || { say "PARKED: $(head -1 PARKED)"; exit 1; }

LOCK="Saved/segment.lock"

# A scripted session (Tools/session_run.sh) holds its own lock: the wrapper took
# its pool's gate and the lock before starting it, so it gets GO here.
if [ -n "${SEGMENT_RUN_ID:-}" ] && [ "$(cat "$LOCK/run_id" 2>/dev/null)" = "$SEGMENT_RUN_ID" ]; then
  say "GO (lock held by Tools/session_run.sh $SEGMENT_RUN_ID)"; exit 0
fi

Tools/zai_quota.sh --gate || { say "REFUSED: quota gate (verdict above)"; exit 1; }

LEASE="${SEGMENT_LEASE_S:-12600}"
now=$(date +%s)
mkdir -p Saved
if [ -d "$LOCK" ]; then
  since=$(cat "$LOCK/since" 2>/dev/null || echo 0)
  if [ $((now - since)) -lt "$LEASE" ]; then
    say "REFUSED: another segment started $(( (now - since) / 60 )) min ago and has not wrapped up"
    exit 1
  fi
  rm -rf "$LOCK"
fi
if ! mkdir "$LOCK" 2>/dev/null; then
  say "REFUSED: another segment took the lock just now"
  exit 1
fi
echo "$now" > "$LOCK/since"
say "GO"
