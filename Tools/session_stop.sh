#!/bin/bash
# session_stop.sh — stop the scripted session schedule.
#
#   Tools/session_stop.sh           cancel the pending chain timer and stop the
#                                   hourly backstop; a session that is running
#                                   finishes on its own
#   Tools/session_stop.sh --kill    also end a running session now. Its work in
#                                   progress stays in the tree; the record says
#                                   it was ended by hand and the next session is
#                                   told to adopt that work
#   Tools/session_stop.sh --status  what is armed, pending and running
# Tools/session_chain.sh --arm starts the schedule again.
set -euo pipefail
TOOLS=$(cd "$(dirname "$0")" && pwd)
source "$TOOLS/session_lib.sh"
cd "$CG_ROOT"

kill_session() {
  local p units
  if ! lock_fresh; then echo "no session is running"; return 0; fi
  units=$(systemctl --user list-units --no-legend "${CHAIN_PREFIX}-*.service" 2>/dev/null | awk '$3 == "activating" {print $1}')
  if [ -n "$units" ]; then
    # shellcheck disable=SC2086  # a list of unit names
    systemctl --user stop $units
  elif p=$(cat "$CG_LOCK/pgid" 2>/dev/null) && [ -n "$p" ]; then
    kill -TERM -- "-$p" 2>/dev/null || true; sleep 20; kill -KILL -- "-$p" 2>/dev/null || true
  fi
  "$TOOLS/session_run.sh" --recover || true
}

case "${1:-}" in
  "")
    chain_cancel
    systemctl --user disable --now "$BACKSTOP.timer" 2>/dev/null || true
    echo "schedule stopped: chain timer cancelled, backstop timer stopped"
    lock_fresh && echo "a session is still running; it finishes on its own (--kill ends it now)" || true ;;
  --kill)
    kill_session
    chain_cancel
    systemctl --user disable --now "$BACKSTOP.timer" 2>/dev/null || true
    echo "schedule stopped and the running session ended" ;;
  --status) "$TOOLS/session_chain.sh" --status ;;
  -h|--help) sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
  *) echo "usage: $0 [--kill | --status]" >&2; exit 2 ;;
esac
