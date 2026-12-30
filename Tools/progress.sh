#!/bin/bash
# progress.sh — cheap progress check for newnw (no model session needed).
#
# Prints: latest commit, WPs done / total (from ACTION_PLAN.md tracker),
# test count from the last recorded session, scheduled-chain state, and the
# Z.ai / OpenCode Go verdicts. Run from anywhere:
#   ~/projects/projects/newnw/Tools/progress.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

echo "== git"
git log --oneline -1
git status --short | head -3

echo "== work packages"
sed -n '/## 1b. Progress tracker/,/Overall progress/p' ACTION_PLAN.md |
  grep '^| ' | tail -n +3 |
  awk -F'|' '{gsub(/ /,"",$2); gsub(/ /,"",$3); gsub(/ /,"",$4); print $2 " " $4 "/" $3 " done"}'

echo "== chain"
TOOLS="$ROOT/Tools"
if [ -f "$ROOT/Saved/segment.lock" ]; then
  echo "state: segment ACTIVE ($(cat "$ROOT/Saved/segment.lock/pool" 2>/dev/null), since $(cat "$ROOT/Saved/segment.lock/since" 2>/dev/null))"
else
  echo "state: idle"
fi
tail -2 "$ROOT/Saved/segment_runs.log" 2>/dev/null | sed 's/^/  /' || true

echo "== quota (verdict + repo window)"
"$TOOLS/zai_quota.sh" 2>&1 | grep -E 'VERDICT|repo|plan ' | sed 's/^/  /' || true
