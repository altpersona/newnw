#!/bin/bash
# session_due.sh — what the schedule should do next, printed on its own.
#
# Reads the control file, the lock, TODO.md, PARKED, the Z.ai quota and the
# OpenCode Go meters, then prints one line:
#   RUN <pool> - <reason>      a session should start now            (exit 0)
#   WAIT - <epoch> <reason>    nothing may start; earliest next chance (exit 1)
#   STOP - - <reason>          PARKED, no open items, or stalled      (exit 2)
# Z.ai first: its gate is GO with SESSION_MIN_ROOM credits of room before the
# window wrap-up mark, outside peak and not within half an hour of it. When Z.ai
# is closed the OpenCode Go pool takes over if its meters are ok and under
# OCGO_MAX_PCT. A session that is running gives WAIT. Nothing here starts or
# changes anything; Tools/session_chain.sh --check acts on the line.
#
# Usage: Tools/session_due.sh
set -euo pipefail
TOOLS=$(cd "$(dirname "$0")" && pwd)
source "$TOOLS/session_lib.sh"
cd "$CG_ROOT"

IN_PARKED=0; IN_PARKED_WHY=""
[ ! -f PARKED ] || { IN_PARKED=1; IN_PARKED_WHY=$(head -1 PARKED); }
IN_OPEN_ITEMS=$(grep -c '^- \[ \]' TODO.md || true)
IN_STATUS=$(state_get status idle)
IN_STALL_WHY=$(state_get stall_why "")
IN_LOCK_LEFT_S=0; IN_LOCK_WHY=""
if lock_fresh; then
  s=$(lock_since)
  IN_LOCK_LEFT_S=$(( CG_LEASE_S - ( $(now) - s ) ))
  IN_LOCK_WHY="$(state_get pool '?') session $(state_get seq '?'), started $(fmt_t "$s")"
fi
IN_NOT_BEFORE=$(state_get not_before 0); case "$IN_NOT_BEFORE" in ''|*[!0-9]*) IN_NOT_BEFORE=0 ;; esac
IN_NOT_BEFORE_WHY="the gap after a session, or the backoff after three sessions in a row ended quickly without a commit"
zai_status;  IN_ZAI_OPEN=$ZAI_OPEN; IN_ZAI_NEXT=$ZAI_NEXT; IN_ZAI_WHY=$ZAI_WHY
go_status;   IN_OCGO_OPEN=$GO_OPEN;  IN_OCGO_NEXT=$GO_NEXT;  IN_OCGO_WHY=$GO_WHY
cg_decide
