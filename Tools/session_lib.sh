#!/bin/bash
# session_lib.sh — shared helpers of the scripted session schedule. Source it;
# nothing here runs on its own.
#
#   session_chain.sh   timer target: decide, run one session, schedule the next check
#   session_due.sh     the decision on its own (printable any time)
#   session_run.sh     one session: gate, lock, run, price, record
#   session_stop.sh    stop the schedule
#   session_usage.py   prices Claude Code transcripts
#   test_session_schedule.sh   the decision logic with fixed inputs
#
# Control file Saved/segment.state (key = value): the previous session and the
# carry rules. Saved/segment.lock (a directory) stays the one-session lock that
# Tools/segment_gate.sh and Tools/segment_prompt.md know. Saved/segment_runs.log
# gets one line per session. No key is ever written or passed as an argument.
#
# Tests set CG_NOW (epoch seconds), CG_ZAI_MACHINE (canned `zai_quota.sh
# --machine` output) and CG_GO_METERS (canned meters) to pin every input.

# --- knobs (environment overrides) ---
SESSION_BUDGET="${SESSION_BUDGET:-800}"          # credits per Z.ai session
ZAI_HARNESS="${ZAI_HARNESS:-claude-glm}"         # zai pool executor: claude-glm | hermes (one-shot agent CLI)
SESSION_MIN_BUDGET="${SESSION_MIN_BUDGET:-300}"  # floor after an overshoot
SESSION_MIN_ROOM="${SESSION_MIN_ROOM:-300}"      # credits needed before the window wrap-up mark
SESSION_MAX_S="${SESSION_MAX_S:-10800}"          # the wrapper ends a session at +3 h
SESSION_KILL_PCT="${SESSION_KILL_PCT:-150}"      # ... or at this % of its allowance
SESSION_GAP_S="${SESSION_GAP_S:-300}"            # next check this long after a session ends
SESSION_CONTEXT_MAX="${SESSION_CONTEXT_MAX:-800000}"  # kill a session past this context (tokens). The zai lane is glm-5.3-flash (verified 1M window, z.ai docs + NVIDIA NIM) and auto-compact never fires under the 1M-shaped lane, so spend is bounded by the allowance and 3h caps, not here; this only guards the hard-fail zone near 1M. The old 120k ceiling killed every session ~10 min in, before its first commit (sessions #53-#56, 0 commits, ~245 credits)
SESSION_POLL_S="${SESSION_POLL_S:-60}"           # how often the wrapper looks at a running session
OCGO_POLL_S="${OCGO_POLL_S:-20}"             # OpenCode Go sessions are polled this often instead: with "Use balance" on, a request past a usage limit is pay-as-you-go
SESSION_STALL_RUNS="${SESSION_STALL_RUNS:-3}"    # this many failed sessions in a row stop the chain
ZAI_MIN_BEFORE_PEAK_MIN="${ZAI_MIN_BEFORE_PEAK_MIN:-30}"  # no Z.ai start this close to peak
OCGO_SESSION_PCT="${OCGO_SESSION_PCT:-0.6}"      # Go session budget, % of the monthly allowance
OCGO_MAX_PCT="${OCGO_MAX_PCT:-99}"               # no Go start once a meter reaches this (user, 2026-12-20)
OCGO_KILL_PCT="${OCGO_KILL_PCT:-99}"             # the wrapper ends a Go session when a meter reaches this
OCGO_UNKNOWN_WAIT_S="${OCGO_UNKNOWN_WAIT_S:-1800}"  # meters unreadable: look again in 30 min
OCGO_MONTHLY_LIMIT="${OCGO_MONTHLY_LIMIT:-}"     # $ of list-priced usage the Go plan allows this model per month
ZAI_WINDOW_SOFT="${ZAI_WINDOW_SOFT:-1275}"       # Z.ai window budget at its wrap-up mark (1700 at 75%)

CG_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CG_STATE="${CG_STATE_FILE:-$CG_ROOT/Saved/segment.state}"
CG_LOCK="${CG_LOCK_DIR:-$CG_ROOT/Saved/segment.lock}"
CG_LOG="${CG_LOG_FILE:-$CG_ROOT/Saved/segment_runs.log}"
CG_OCGO_OFF="$CG_ROOT/Tools/ocgo_off"            # exists = hold the Go pool closed (rm to re-enable; user, 2026-12-31: service dead for now)
CG_LEASE_S="${SEGMENT_LEASE_S:-12600}"           # 3.5 h, as Tools/segment_gate.sh
CHAIN_PREFIX=newnw-next                      # transient chain timers: newnw-next-<epoch>.timer
BACKSTOP=newnw-sessions                      # Tools/newnw-sessions.{timer,service}

# --- time: everything reads the clock here so tests can pin it ---
now() { echo "${CG_NOW:-$(date +%s)}"; }
fmt_t() { date -d "@$1" '+%Y-%m-%d %H:%M %Z'; }
stamp() { fmt_t "$(now)"; }

# --- control file ---
state_get() {  # state_get KEY [default]
  local v=""; [ -r "$CG_STATE" ] && v=$(sed -n "s/^$1=//p" "$CG_STATE" | tail -1)
  printf '%s\n' "${v:-${2:-}}"
}
state_set() {  # state_set KEY VALUE [KEY VALUE ...] — rejects anything else loudly
  local -A m=(); local k v tmp i
  if [ $(( $# % 2 )) -ne 0 ] || [ $# -eq 0 ]; then echo "state_set: KEY VALUE pairs, got: $*" >&2; return 2; fi
  for ((i = 1; i <= $#; i += 2)); do
    k=${@:i:1}
    case "$k" in ''|*[!a-z_]*) echo "state_set: not a key: $k" >&2; return 2 ;; esac
  done
  if [ -r "$CG_STATE" ]; then
    while IFS='=' read -r k v; do
      case "$k" in ''|*[!a-z_]*) continue ;; esac
      m["$k"]="$v"
    done < "$CG_STATE"
  fi
  while [ $# -ge 2 ]; do m["$1"]="$2"; shift 2; done
  mkdir -p "$(dirname "$CG_STATE")"; tmp="$CG_STATE.$$"
  for k in "${!m[@]}"; do printf '%s=%s\n' "$k" "${m[$k]}"; done | sort > "$tmp"
  mv "$tmp" "$CG_STATE"
}
log_run() { mkdir -p "$(dirname "$CG_LOG")"; echo "$(stamp) $*" >> "$CG_LOG"; }

# --- lock ---
# A live lock names its wrapper (pid) and the session's process group (pgid).
# A lock whose wrapper and session are both gone belongs to a crash whatever its age.
lock_alive() {  # lock_alive FIELD
  local v; v=$(cat "$CG_LOCK/$1" 2>/dev/null) || return 1
  case "$v" in ''|*[!0-9]*) return 1 ;; esac
  [ "$v" -gt 1 ] && kill -0 "$v" 2>/dev/null
}
lock_since() { [ -d "$CG_LOCK" ] && tr -d '[:space:]' < "$CG_LOCK/since" 2>/dev/null || true; }
lock_fresh() {  # exit 0 while a session holds the lock inside the lease
  local s; s=$(lock_since)
  case "$s" in ''|*[!0-9]*) return 1 ;; esac
  [ $(( $(now) - s )) -lt "$CG_LEASE_S" ] || return 1
  [ -r "$CG_LOCK/pid" ] || return 0            # a lock Tools/segment_gate.sh took: age is all we know
  lock_alive pid || lock_alive pgid
}

# --- Z.ai gate ---
# zai_peak — PEAK_NOW=1 inside Mon-Fri 01:00-05:00 local; PEAK_START and PEAK_END
# are that peak's edges, or those of the next one
zai_peak() {
  local t mid d s e; t=$(now)
  mid=$(date -d "$(date -d "@$t" '+%Y-%m-%d') 00:00" +%s)
  PEAK_NOW=0; PEAK_START=0; PEAK_END=0
  for d in 0 1 2 3 4 5 6 7; do
    s=$(( mid + d * 86400 + 3600 )); e=$(( s + 4 * 3600 ))
    [ "$(date -d "@$s" +%u)" -le 5 ] || continue
    if [ "$e" -gt "$t" ]; then
      PEAK_START=$s; PEAK_END=$e; [ "$s" -le "$t" ] && PEAK_NOW=1
      return 0
    fi
  done
}

# zai_status — ZAI_OPEN (1|0), ZAI_NEXT (epoch of the next chance, 0 when open),
# ZAI_WHY. Inputs: Tools/zai_quota.sh --machine and the control file.
zai_status() {
  local out verdict room reset t nb ou why="" next=0 n
  out="${CG_ZAI_MACHINE:-}"
  if [ -z "$out" ]; then out=$("$CG_ROOT/Tools/zai_quota.sh" --machine 2>/dev/null) || out=""; fi
  verdict=$(sed -n 's/^VERDICT=//p' <<< "$out" | tail -1)
  room=$(sed -n 's/^ROOM=//p' <<< "$out" | tail -1); room=${room:-0}
  reset=$(sed -n 's/^NEXT_RESET_S=//p' <<< "$out" | tail -1); reset=${reset:-0}
  case "$room" in ''|*[!0-9]*) room=0 ;; esac
  case "$reset" in ''|*[!0-9]*) reset=0 ;; esac
  t=$(now)
  if [ -z "$verdict" ]; then
    ZAI_OPEN=0; ZAI_NEXT=$(( t + 900 )); ZAI_WHY="plan quota unreadable"; return 0
  fi
  # Every closed reason holds the pool until its own time, so the pool opens
  # at the latest of them: a window that resets during peak opens after peak.
  until_() { [ "$1" -gt "$t" ] || return 0; if [ "$1" -gt "$next" ]; then next=$1; fi; return 0; }
  case "$verdict" in
    GO) ;;
    *)   why="plan verdict $verdict"; until_ "$reset" ;;
  esac
  zai_peak
  if [ "$PEAK_NOW" = 1 ]; then
    why="${why:+$why; }peak hours"; until_ "$PEAK_END"
  elif [ $(( PEAK_START - t )) -lt $(( ZAI_MIN_BEFORE_PEAK_MIN * 60 )) ]; then
    why="${why:+$why; }peak starts in $(( (PEAK_START - t) / 60 )) min"; until_ "$PEAK_END"
  fi
  if [ "$verdict" = GO ] && [ "$room" -lt "$SESSION_MIN_ROOM" ]; then
    why="${why:+$why; }only $room credits of room before the window wrap-up mark"
    until_ "$reset"
  fi
  nb=$(state_get zai_not_before 0); case "$nb" in ''|*[!0-9]*) nb=0 ;; esac
  if [ "$nb" -gt "$t" ]; then why="${why:+$why; }not before $(fmt_t "$nb")"; until_ "$nb"; fi
  ou=$(state_get over_until 0); case "$ou" in ''|*[!0-9]*) ou=0 ;; esac
  if [ "$ou" -gt "$t" ]; then why="${why:+$why; }last Z.ai session over budget, waiting for the window reset"; until_ "$ou"; fi
  if [ -z "$why" ]; then
    ZAI_OPEN=1; ZAI_NEXT=0; ZAI_WHY="gate GO, $room credits of room before the wrap-up mark"
  else
    ZAI_OPEN=0; ZAI_NEXT=$next; ZAI_WHY=$why
    [ "$next" -gt "$t" ] || ZAI_NEXT=$(( t + 60 ))   # never a tight loop on a reset that just passed
  fi
}

# --- OpenCode Go gate ---
# go_key — the key from ZCode's provider config, stdout only
go_key() {
  jq -r '.config.providerConfigRules.providerRules[]? | select(.providerId=="opencode-go-messages")
          | .config.access.apiKey // ""' "$HOME/.open-z-code/v2/provider_config.json" 2>/dev/null
}
# go_meters — "status<TAB>percent<TAB>resetsAt" for monthly, rolling, weekly; empty if unreadable
go_meters() {
  local key; key=$(go_key); [ -n "$key" ] || return 0
  curl -sS -m 15 -H "Authorization: Bearer $key" https://opencode.ai/inference/go/v1/usage 2>/dev/null \
    | jq -r '.usage | to_entries | sort_by(.key)[] | [.value.status, .value.percent, .value.resetsAt] | @tsv' 2>/dev/null || true
}
# ocgo_settings — the env block of the base ~/.claude/settings.json rebuilt for
# --settings, so no other settings env can repoint the session. Fails unless the
# base config names an opencode-go model at opencode.ai.
ocgo_settings() {
  local s; s=$(jq -e -c '
    .env as $e
    | select(($e.ANTHROPIC_MODEL // "" | startswith("opencode-go/")) and ($e.ANTHROPIC_BASE_URL // "" | contains("opencode.ai")))
    | {env: {ANTHROPIC_BASE_URL: $e.ANTHROPIC_BASE_URL,
             ANTHROPIC_MODEL: $e.ANTHROPIC_MODEL,
             ANTHROPIC_DEFAULT_OPUS_MODEL: $e.ANTHROPIC_DEFAULT_OPUS_MODEL,
             ANTHROPIC_DEFAULT_SONNET_MODEL: $e.ANTHROPIC_DEFAULT_SONNET_MODEL,
             ANTHROPIC_DEFAULT_HAIKU_MODEL: $e.ANTHROPIC_DEFAULT_HAIKU_MODEL,
             CLAUDE_CODE_MAX_CONTEXT_TOKENS: ($e.CLAUDE_CODE_MAX_CONTEXT_TOKENS // "200000"),
             CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1"},
       apiKeyHelper: ""}' "$HOME/.claude/settings.json" 2>/dev/null) || return 1
  printf '%s' "$s"
}
# go_summary [METERS] — "monthly 70% ok, rolling 1% ok, weekly 0% ok"
go_summary() {
  local names=(monthly rolling weekly) i=0 st pct rst; GO_SUMMARY=""
  while IFS=$'\t' read -r st pct rst; do
    GO_SUMMARY+="${names[$i]:-meter$(( i + 1 ))} $pct% $st, "; i=$(( i + 1 ))
  done <<< "${1:-$(go_meters)}"
  GO_SUMMARY=${GO_SUMMARY%, }
}
# go_status — GO_OPEN, GO_NEXT, GO_WHY, GO_SUMMARY. A meter that is not ok or is
# at OCGO_MAX_PCT closes the pool until it resets: with "Use balance" on, a
# request past a limit is pay-as-you-go.
go_status() {
  local m; m="${CG_GO_METERS-$(go_meters)}"
  GO_OPEN=0; GO_NEXT=0; GO_WHY=""; GO_SUMMARY=""
  if [ -f "$CG_OCGO_OFF" ]; then
    GO_WHY="pool held closed: Tools/ocgo_off ($(head -1 "$CG_OCGO_OFF" 2>/dev/null || echo 'user order'))"
    GO_NEXT=$(( $(now) + 3600 )); return 0
  fi
  if [ -z "$m" ]; then
    GO_WHY="meters unreadable"; GO_NEXT=$(( $(now) + OCGO_UNKNOWN_WAIT_S )); return 0
  fi
  go_summary "$m"
  local names=(monthly rolling weekly) i=0 st pct rst name n why=""
  while IFS=$'\t' read -r st pct rst; do
    name=${names[$i]:-meter$(( i + 1 ))}; i=$(( i + 1 ))
    case "$pct" in ''|*[!0-9]*) pct=0; st=unknown ;; esac
    if [ "$st" != ok ] || [ "$pct" -ge "$OCGO_MAX_PCT" ]; then
      why+="$name $st at $pct%, "
      n=$(date -d "$rst" +%s 2>/dev/null) || n=0
      if [ "$n" -gt 0 ] && { [ "$GO_NEXT" -eq 0 ] || [ "$n" -lt "$GO_NEXT" ]; }; then GO_NEXT=$n; fi
    fi
  done <<< "$m"
  if [ -n "$why" ]; then GO_WHY="meters ${why%, }"; return 0; fi
  if ! ocgo_settings >/dev/null; then
    GO_WHY="the base ~/.claude/settings.json is not on an opencode-go model"; GO_NEXT=$(( $(now) + 3600 )); return 0
  fi
  GO_OPEN=1; GO_WHY="meters ok ($GO_SUMMARY)"
}
# go_bad — prints why a running Go session must end ("unreadable" when the meters
# cannot be read; the caller tolerates one such poll, not two), nothing when it may go on.
go_bad() {
  local m st pct rst; m="${CG_GO_METERS-$(go_meters)}"
  [ -f "$CG_OCGO_OFF" ] && { echo "pool held closed: Tools/ocgo_off"; return 0; }
  if [ -z "$m" ]; then echo unreadable; return 0; fi
  while IFS=$'\t' read -r st pct rst; do
    case "$pct" in ''|*[!0-9]*) echo "usage meter unreadable ($st $pct)"; return 0 ;; esac
    if [ "$st" != ok ] || [ "$pct" -ge "$OCGO_KILL_PCT" ]; then echo "usage meter $st at ${pct}%"; return 0; fi
  done <<< "$m"
}

# go_verdict [ALLOWANCE_SPENT ALLOWANCE] — GO_VERDICT and GO_WHY for a session
# that is running on the Go pool: STOP once a meter is not ok or is at
# OCGO_KILL_PCT, WRAP_UP at OCGO_MAX_PCT or once the session reaches its
# allowance, GO otherwise. Tools/zai_quota.sh reports it to such a session.
go_verdict() {
  local m st pct rst bad=0 soft=0 why=""; m="${CG_GO_METERS-$(go_meters)}"
  if [ -z "$m" ]; then GO_VERDICT=WRAP_UP; GO_WHY="usage meters unreadable"; return 0; fi
  local names=(monthly rolling weekly) i=0
  while IFS=$'\t' read -r st pct rst; do
    name=${names[$i]:-meter$(( i + 1 ))}; i=$(( i + 1 ))
    case "$pct" in
      ''|*[!0-9]*) bad=1; why+="usage meter $name unreadable ($st $pct); " ;;
      *) if [ "$st" != ok ] || [ "$pct" -ge "$OCGO_KILL_PCT" ]; then bad=1; why+="usage meter $name $st at ${pct}%; "
         elif [ "$pct" -ge "$OCGO_MAX_PCT" ]; then soft=1; why+="usage meter $name at ${pct}%; "; fi ;;
    esac
  done <<< "$m"
  go_summary "$m"
  if [ -n "${1:-}" ] && awk -v s="${2:-0}" -v a="$1" 'BEGIN { exit !(s >= a) }'; then soft=1; why+="session at its allowance; "; fi
  if [ "$bad" = 1 ]; then GO_VERDICT=STOP; elif [ "$soft" = 1 ]; then GO_VERDICT=WRAP_UP; else GO_VERDICT=GO; fi
  GO_WHY="${why:-meters ok ($GO_SUMMARY)}"
}

# --- the decision (pure: every input is an IN_ variable) ---
# prints "<RUN|WAIT|STOP> <pool|-> <epoch|-> <reason>"; exit 0 = start now, 1 = wait, 2 = stop
cg_decide() {
  local at z o
  if [ "${IN_PARKED:-0}" = 1 ]; then echo "STOP - - PARKED: ${IN_PARKED_WHY}"; return 2; fi
  if [ "${IN_OPEN_ITEMS:-1}" -le 0 ]; then echo "STOP - - no open items in TODO.md"; return 2; fi
  if [ "${IN_STATUS:-idle}" = stalled ]; then echo "STOP - - stalled: ${IN_STALL_WHY}"; return 2; fi
  if [ "${IN_LOCK_LEFT_S:-0}" -gt 0 ]; then
    echo "WAIT - $(( $(now) + IN_LOCK_LEFT_S )) a session is running (${IN_LOCK_WHY}); the hourly backstop looks again"
    return 1
  fi
  if [ "${IN_NOT_BEFORE:-0}" -gt "$(now)" ]; then
    echo "WAIT - $IN_NOT_BEFORE ${IN_NOT_BEFORE_WHY:-waiting}"
    return 1
  fi
  if [ "${IN_ZAI_OPEN:-0}" = 1 ]; then echo "RUN zai - Z.ai ${IN_ZAI_WHY:-}"; return 0; fi
  if [ "${IN_OCGO_OPEN:-0}" = 1 ]; then echo "RUN ocgo - Z.ai: ${IN_ZAI_WHY:-closed}; OpenCode Go ${IN_OCGO_WHY:-}"; return 0; fi
  z=${IN_ZAI_NEXT:-0}; o=${IN_OCGO_NEXT:-0}
  if [ "$z" -gt 0 ] && { [ "$o" -le 0 ] || [ "$z" -le "$o" ]; }; then at=$z; else at=$o; fi
  echo "WAIT - $at Z.ai: ${IN_ZAI_WHY:-closed}; OpenCode Go: ${IN_OCGO_WHY:-closed}"
  return 1
}

# --- carry rules (pure) ---
# cg_carry POOL ALLOWANCE SPENT CAP WINDOW_RESET -> "next_allowance carry over_until"
# Under budget: the unused part carries to the next session, capped at CAP.
# Over budget on Z.ai: the overshoot comes off the next allowance and the next
# start waits for the window reset (over_until); on OpenCode Go there is no wait.
cg_carry() {
  local pool=$1 allowance=$2 spent=$3 cap=$4 wreset=$5 base min
  if [ "$pool" = ocgo ]; then base=$OCGO_SESSION_PCT; min=0.2; wreset=0; else base=$SESSION_BUDGET; min=$SESSION_MIN_BUDGET; fi
  awk -v a="$allowance" -v s="$spent" -v b="$base" -v cap="$cap" -v m="$min" -v w="$wreset" 'BEGIN {
    u = a - s
    if (u >= 0) { n = b + u; if (n > cap) n = cap; c = u; o = 0 } else { n = b + u; if (n < m) n = m; c = 0; o = w }
    printf "%.4f %.4f %d", n, c, o }'
}

# --- timers ---
# chain_pending — exit 0 when a chain timer is already waiting
chain_pending() { [ -n "$(systemctl --user list-timers --all --no-legend "${CHAIN_PREFIX}-*.timer" 2>/dev/null)" ]; }
# chain_schedule SECONDS REASON — one transient timer to the next check; replaces any pending one
chain_schedule() {
  local delay=$1 t=$2
  [ "$delay" -ge 1 ] || delay=1
  systemctl --user stop "${CHAIN_PREFIX}-*.timer" 2>/dev/null || true
  systemd-run --user --quiet --collect --unit="${CHAIN_PREFIX}-$(now)" --on-active="${delay}s" \
    "$CG_ROOT/Tools/session_chain.sh" --check || { log_run "ERROR could not schedule the next check: $t"; return 1; }
  log_run "next check in ${delay}s ($(( delay / 60 )) min): $t"
}
chain_cancel() { systemctl --user stop "${CHAIN_PREFIX}-*.timer" 2>/dev/null || true; }
