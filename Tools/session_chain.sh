#!/bin/bash
# session_chain.sh — keep the scripted sessions going: decide, run one, schedule the next check.
#
#   --check         what Tools/session_due.sh says: run a session now, or put one
#                   transient timer (newnw-next-<epoch>.timer) on the next
#                   chance. A lock left by a crashed wrapper is recorded first.
#   --arm [TIME]    install and start the hourly backstop timer
#                   (Tools/newnw-sessions.timer -> ~/.config/systemd/user/),
#                   clear a stall, keep Z.ai closed until TIME, then --check.
#                   TIME is local "YYYY-MM-DD HH:MM"; without it nothing changes.
#   --status        control file, last log lines, the decision, the timers
#
# After a session the next check is SESSION_GAP_S later. --check does nothing
# while a session runs or its lock is fresh, so the backstop and the chain
# cannot start two sessions; the atomic lock in Tools/session_run.sh is the last
# line of defence. A transient timer does not survive a reboot; the backstop
# timer does (Persistent=true) and restarts the chain within the hour. STOP
# (PARKED, no open items, stalled) schedules nothing: the backstop looks every
# hour and the chain resumes by itself once PARKED or the stall is gone.
# Tools/session_stop.sh stops everything.
set -euo pipefail
TOOLS=$(cd "$(dirname "$0")" && pwd)
source "$TOOLS/session_lib.sh"
cd "$CG_ROOT"

check() {
  local line action pool at reason d
  if [ -d "$CG_LOCK" ] && ! lock_fresh; then "$TOOLS/session_run.sh" --recover || true; fi
  if lock_fresh; then exit 0; fi
  line=$("$TOOLS/session_due.sh") && true
  read -r action pool at reason <<< "$line"
  log_run "due: $line"
  case "$action" in
    RUN)
      # --arm defers the first session to a timer, so it runs under systemd, not in the arming shell
      if [ "${CG_DEFER:-0}" = 1 ]; then chain_schedule 1 "armed: $reason"; return 0; fi
      "$TOOLS/session_run.sh" "$pool" || log_run "ERROR session_run.sh $pool exited $?"
      chain_schedule "$SESSION_GAP_S" "after a session"
      ;;
    WAIT)
      d=$(( at - $(now) )); [ "$d" -ge 1 ] || d=1
      chain_schedule "$d" "$reason" ;;
    STOP) chain_cancel ;;
    *) log_run "ERROR unreadable decision: $line"; exit 1 ;;
  esac
}

arm() {
  local nb="" t u="$HOME/.config/systemd/user"
  [ $# -eq 0 ] || nb=$1
  [ -z "$nb" ] || { t=$(date -d "$nb" +%s) || { echo "cannot read time: $nb" >&2; exit 2; }; }
  mkdir -p "$u"
  ln -sfn "$TOOLS/newnw-sessions.timer" "$u/$BACKSTOP.timer"
  ln -sfn "$TOOLS/newnw-sessions.service" "$u/$BACKSTOP.service"
  systemctl --user daemon-reload
  systemctl --user enable --now "$BACKSTOP.timer"
  local sets=(status idle stall_why "")
  [ -z "$nb" ] || sets+=(zai_not_before "$t")
  state_set "${sets[@]}"
  log_run "armed${nb:+, Z.ai not before $nb}"
  CG_DEFER=1 check
}

status() {
  echo "== control file $CG_STATE"; sed 's/^/  /' "$CG_STATE" 2>/dev/null || echo "  (none)"
  echo "== last runs"; tail -n 6 "$CG_LOG" 2>/dev/null | sed 's/^/  /' || true
  echo "== decision"; "$TOOLS/session_due.sh" | sed 's/^/  /' || true
  echo "== backstop"; systemctl --user is-enabled "$BACKSTOP.timer" 2>&1 | sed 's/^/  /'
  systemctl --user is-active "$BACKSTOP.timer" 2>&1 | sed 's/^/  /'
  echo "== timers"; systemctl --user list-timers --all --no-legend "${CHAIN_PREFIX}-*.timer" "$BACKSTOP.timer" 2>/dev/null | sed 's/^/  /' || true
  if lock_fresh; then echo "== lock held since $(fmt_t "$(lock_since)")"; else echo "== lock free"; fi
}

case "${1:-}" in
  --check) check ;;
  --arm) shift; arm "$@" ;;
  --status) status ;;
  -h|--help) sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
  *) echo "usage: $0 --check | --arm [TIME] | --status" >&2; exit 2 ;;
esac
