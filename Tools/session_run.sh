#!/bin/bash
# session_run.sh — one unattended development session: gate, lock, run, price, record.
#
# The session is a headless Claude Code process in this directory. It reads the
# standing prompt (Tools/segment_prompt.md) plus a short note about this run,
# works the next pending items, and wraps up as the prompt says. The pool picks
# the lane and the gate:
#   zai    Claude Code through the claude-glm lane (model chosen by the lane proxy),
#          gated as Tools/session_due.sh says: verdict GO and SESSION_MIN_ROOM
#          credits of room before the window wrap-up mark
#   ocgo   Claude Code on the OpenCode Go lane that ~/.claude/settings.json
#          names (opencode-go/deepseek-v4.1-flash), gated by Go's usage meters.
#          "Use balance" is on for this account, so a request past a limit is
#          pay-as-you-go: no start on a meter that is not ok or is at
#          OCGO_MAX_PCT; a session ends when a meter reaches OCGO_KILL_PCT.
# The wrapper takes Saved/segment.lock before the session starts and writes its
# run id there, so Tools/segment_gate.sh answers GO to it. While the session
# runs the wrapper looks every SESSION_POLL_S and ends it at SESSION_MAX_S, at
# SESSION_KILL_PCT of its allowance, on a Go meter limit, or when the first
# request went down the wrong lane. Afterwards the session is priced from its
# transcript (Tools/session_usage.py) and written to Saved/segment.state and
# Saved/segment_runs.log; a lock the session left is removed. The next
# session's note says how this one ended.
#
# Three sessions in a row that ran long without a commit stall the chain
# (Tools/session_chain.sh --arm resumes it); three that ended quickly without
# one make it wait an hour.
#
# Usage: Tools/session_run.sh <zai|ocgo>    run one session (blocking)
#        Tools/session_run.sh --recover     record the session a dead wrapper left in the lock
#        Tools/session_run.sh --price ID    price one Claude Code session
set -euo pipefail
TOOLS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$TOOLS/session_lib.sh"
LOGS="${CG_SESSION_LOGS_DIR:-$CG_ROOT/Saved/session_logs}"
cd "$CG_ROOT"
mkdir -p "$LOGS"

usage() { sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d;s/^# \{0,1\}//'; }
alive() {  # alive PID: false once it has exited, zombie or not
  local st; st=$(sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | cut -d' ' -f1)
  kill -0 "$1" 2>/dev/null && [ "$st" != Z ]
}
init_model() { jq -r 'select(.type=="system" and .subtype=="init") | .model' "$1" 2>/dev/null | head -1 || true; }
stream_result() { grep -q '"type":"result"' "$1" 2>/dev/null; }  # the agent's final result event is in the stream

pool_counter() {  # pool_counter POOL — the pool's own counter, for the record
  local m; if [ "$1" = ocgo ]; then go_summary; echo "${GO_SUMMARY:-unreadable}"; return 0; fi
  m=$("$TOOLS/zai_quota.sh" --machine 2>/dev/null) || m=""
  echo "plan5=$(sed -n 's/^PLAN5_USED=//p' <<< "$m") week=$(sed -n 's/^WEEK_USED=//p' <<< "$m")"
}

# finalize REASON [END] [RUN_ID] — price and record one session, then drop its
# lock. The lock at Saved/segment.lock is moved away only when its run_id is
# this wrapper's own (or no run id is named: recover / abandoned lock), so a
# late finalize can never take or record the lock a newer session holds; when
# the session removed the lock itself, the wrapper's saved copy is used.
finalize() {
  local reason=$1 end=${2:-$(now)} want_id=${3:-} src="" copy=""
  local sid pool start seq allowance before wreset glimit run_id u spent cap commits next carry over after under dur long quick nb=0 status=idle why=""
  [ -n "$want_id" ] && copy="$LOGS/$want_id.lock"
  if [ -d "$CG_LOCK" ] && { [ -z "$want_id" ] || [ "$(cat "$CG_LOCK/run_id" 2>/dev/null)" = "$want_id" ]; }; then
    src="$CG_LOCK.done.$$"
    mv -T "$CG_LOCK" "$src" 2>/dev/null || src=""
  fi
  [ -n "$src" ] || { [ -n "$copy" ] && [ -d "$copy" ] && src="$copy"; }
  [ -n "$src" ] || return 0
  sid=$(cat "$src/session_id" 2>/dev/null) || sid=""
  pool=$(cat "$src/pool" 2>/dev/null) || pool="?"
  start=$(cat "$src/since" 2>/dev/null) || start=$end
  seq=$(cat "$src/seq" 2>/dev/null) || seq=0
  allowance=$(cat "$src/allowance" 2>/dev/null) || allowance=0
  before=$(cat "$src/before" 2>/dev/null) || before="-"
  wreset=$(cat "$src/window_reset" 2>/dev/null) || wreset=0
  glimit=$(cat "$src/go_limit" 2>/dev/null) || glimit=100
  run_id=$(cat "$src/run_id" 2>/dev/null) || run_id="${want_id:-}"
  if [ -n "$copy" ] && [ "$src" != "$copy" ]; then rm -rf "$copy"; fi
  rm -rf "$src"
  u=$(python3 "$TOOLS/session_usage.py" --root "$CG_ROOT" --session "${sid:-none}" 2>/dev/null) || u="{}"
  if [ "$pool" = ocgo ]; then
    spent=$(jq -r --arg lim "$glimit" '(.sess_allowance // 0) * 100 / ($lim | tonumber)' <<< "$u" 2>/dev/null) || spent=0
    cap=$(awk -v p="$OCGO_SESSION_PCT" 'BEGIN { printf "%.4f", 2 * p }')
  else
    spent=$(jq -r '.sess_credits // 0' <<< "$u" 2>/dev/null) || spent=0
    cap=$ZAI_WINDOW_SOFT
  fi
  case "$spent" in ''|*[!0-9.]*) spent=0 ;; esac
  commits=$(git log --since="$(date -d "@$start" '+%Y-%m-%d %H:%M:%S')" --oneline 2>/dev/null | grep -c . || true)
  after=$(pool_counter "$pool")
  if [ "$pool" != ocgo ] && [ -f "$LOGS/$run_id.usage.json" ]; then
    # hermes one-shot: no claude transcript to price, so the Z.ai counter
    # delta is the spend (whole-repo window credits during the session);
    # before/after are pool_counter strings: "plan5=X week=Y"
    spent=$(awk -v b="$before" -v a="$after" 'BEGIN {
      split(b, p, /[ =]/); split(a, q, /[ =]/)
      if (p[2] == "" || q[2] == "") { printf "0.00"; exit }
      d = q[2] - p[2]; printf "%.2f", ( d < 0 ? 0 : d ) }')
  fi
  read -r next carry over <<< "$(cg_carry "$pool" "$allowance" "$spent" "$cap" "$wreset")"
  under=$(awk -v a="$allowance" -v s="$spent" 'BEGIN { printf "%.2f", a - s }')
  dur=$(( end - start ))
  long=$(state_get long_count 0); quick=$(state_get quick_count 0)
  case "$long$quick" in *[!0-9]*) long=0; quick=0 ;; esac
  case "$reason" in crashed:*|abandoned*) ;;  # the wrapper's fault, not the session's: no stall count
    *) if [ "$commits" -gt 0 ]; then long=0; quick=0
       elif [ "$dur" -ge 600 ]; then long=$(( long + 1 )); quick=0
       else quick=$(( quick + 1 )); long=0; fi ;;
  esac
  if [ "$long" -ge "$SESSION_STALL_RUNS" ]; then
    status=stalled; why="$long sessions in a row ran long without a commit (last: $reason)"; long=0
  elif [ "$quick" -ge "$SESSION_STALL_RUNS" ]; then
    nb=$(( end + 3600 )); quick=0
  fi
  [ "$nb" -ge $(( end + SESSION_GAP_S )) ] || nb=$(( end + SESSION_GAP_S ))   # no session starts inside the gap, whoever checks
  if [ "$pool" != zai ]; then over=$(state_get over_until 0); fi   # a Go session leaves Z.ai's over-budget wait alone
  state_set status "$status" seq "$seq" pool "$pool" run_id "$run_id" session_id "$sid" start "$start" end "$end" \
    allowance "$allowance" spent "$spent" under "$under" carry "$carry" "next_allowance_$pool" "$next" over_until "$over" \
    stop_reason "$reason" items_closed "$commits" counter_before "$before" counter_after "$after" \
    long_count "$long" quick_count "$quick" not_before "$nb" stall_why "$why"
  log_run "session $seq $pool $(fmt_t "$start") -> $(fmt_t "$end") ($(( dur / 60 )) min): $reason; spent $spent of $allowance (under $under); $commits commits; $pool counter $before -> $after"
}

recover() {  # a lock whose wrapper and session are gone: record what it names
  [ -d "$CG_LOCK" ] || { echo "nothing to recover: no lock"; return 0; }
  if lock_fresh; then echo "refused: session $(cat "$CG_LOCK/seq" 2>/dev/null) still holds the lock"; return 1; fi
  finalize "crashed: wrapper and session gone"
}

# previous_note — one bullet about the last session, two after one that did not wrap up
previous_note() {
  local unit; [ "$(state_get seq 0)" -gt 0 ] 2>/dev/null || { echo "- Previous session: none, this is the first."; return 0; }
  case "$(state_get pool zai)" in ocgo) unit="% of the monthly allowance" ;; *) unit="credits" ;; esac
  echo "- Previous session #$(state_get seq) ($(state_get pool '?'), $(fmt_t "$(state_get start "$(now)")") to $(fmt_t "$(state_get end "$(now)")")): $(state_get stop_reason '?'); $(state_get items_closed 0) commits; spent $(state_get spent 0) of $(state_get allowance 0) $unit, under by $(state_get under 0)."
  [ "$(state_get stop_reason wrapped_up)" = wrapped_up ] || echo "- It did not wrap up, so the tree may hold its unfinished work. Run \`git status --short\` and \`git diff --stat\`, adopt that work (finish it or revert it) and say which in your handoff."
}

run_session() {
  local start seq allowance before m room wreset=0 go_limit=100 desc unit note gmodel sid run_id budget=""
  local new stream err prompt wpid killed="" go_miss=0 i c bad rc=0 reason model linger=""
  [ ! -f PARKED ] || { echo "refused: PARKED: $(head -1 PARKED)"; exit 1; }
  if [ -d "$CG_LOCK" ]; then
    if lock_fresh; then echo "refused: a session holds the lock since $(fmt_t "$(lock_since)")"; exit 1; fi
    finalize "abandoned lock"
  fi
  note=$(previous_note)
  start=$(now); seq=$(( $(state_get seq 0) + 1 ))
  allowance=$(state_get "next_allowance_$POOL" "")
  case "$POOL" in
    zai)
      m=$("$TOOLS/zai_quota.sh" --machine 2>/dev/null) || m=""
      CG_ZAI_MACHINE=$m zai_status; unset CG_ZAI_MACHINE
      [ "$ZAI_OPEN" = 1 ] || { echo "refused: Z.ai closed: $ZAI_WHY"; exit 1; }
      room=$(sed -n 's/^ROOM=//p' <<< "$m" | tail -1); wreset=$(sed -n 's/^NEXT_RESET_S=//p' <<< "$m" | tail -1)
      [ -n "$allowance" ] || allowance=$SESSION_BUDGET
      allowance=$(awk -v a="$allowance" -v r="${room:-0}" 'BEGIN { if (a > r) a = r; printf "%.0f", a }')
      before=$(pool_counter zai)
      # the pool is the budget (the Z.ai Coding Plan), not the harness: any
      # headless executor that can carry the standing prompt qualifies
      case "${ZAI_HARNESS:-claude-glm}" in
        hermes) desc="Hermes agent (-z one-shot, GLM via its zai provider) on the Z.ai Coding Plan" ;;
        *) desc="Claude Code through the claude-glm lane (GLM-5.3-Flash via the local rewrite proxy) on the Z.ai Coding Plan" ;;
      esac
      unit=credits
      budget="$allowance credits; the 5-hour window resets at $(fmt_t "${wreset:-0}")" ;;
    ocgo)
      go_status; [ "$GO_OPEN" = 1 ] || { echo "refused: OpenCode Go closed: $GO_WHY"; exit 1; }
      [ -n "$(go_key)" ] || { echo "refused: no OpenCode Go key in ZCode's provider config"; exit 1; }
      ocgo_settings >/dev/null
      gmodel=$(jq -r '.env.ANTHROPIC_MODEL // ""' "$HOME/.claude/settings.json" | cut -d/ -f2)
      go_limit=${OCGO_MONTHLY_LIMIT:-$(curl -sS -m 15 https://opencode.ai/inference/go/v1/models 2>/dev/null \
        | jq -r --arg id "$gmodel" '.data[]? | select(.id == $id) | .go.monthly_usage.go // empty' 2>/dev/null | head -1)}
      case "$go_limit" in ''|*[!0-9.]*) go_limit=100 ;; esac
      [ -n "$allowance" ] || allowance=$OCGO_SESSION_PCT
      before=$(pool_counter ocgo)
      desc="Claude Code on OpenCode Go, $gmodel. The account's \"Use balance\" is on: a request past a usage limit would bill pay-as-you-go, which the wrapper prevents"
      budget="$allowance% of the monthly Go allowance, about \$$(awk -v a="$allowance" -v l="$go_limit" 'BEGIN { printf "%.2f", a * l / 100 }') of list-priced usage" ;;
  esac
  case "$wreset" in ''|*[!0-9]*) wreset=0 ;; esac
  export CG_SESSION_ALLOWANCE="$allowance"
  [ "$POOL" = zai ] || export CG_SESSION_ALLOWANCE=$(awk -v a="$allowance" -v l="$go_limit" 'BEGIN { printf "%.4f", a * l / 100 }')

  # the lock is built complete and renamed into place: one atomic take
  run_id=$(cat /proc/sys/kernel/random/uuid); sid=$(cat /proc/sys/kernel/random/uuid)
  new="$CG_LOCK.new.$$"; rm -rf "$new"; mkdir "$new"
  echo "$start" > "$new/since"; echo "$POOL" > "$new/pool"; echo "$run_id" > "$new/run_id"
  echo "$sid" > "$new/session_id"; echo "$seq" > "$new/seq"; echo "$allowance" > "$new/allowance"
  echo "$before" > "$new/before"; echo "$wreset" > "$new/window_reset"; echo "$go_limit" > "$new/go_limit"
  echo "$$" > "$new/pid"
  if ! mv -T "$new" "$CG_LOCK" 2>/dev/null; then rm -rf "$new"; echo "refused: another session took the lock just now"; exit 1; fi
  cp -r "$CG_LOCK" "$LOGS/$run_id.lock"
  echo "$(stamp) GO session $seq $POOL ($run_id)" >> Saved/segment_gate.log
  state_set status running seq "$seq" pool "$POOL" run_id "$run_id" session_id "$sid" start "$start"

  stream="$LOGS/$run_id.stream.jsonl"; err="$LOGS/$run_id.stderr.log"
  prompt="$LOGS/$run_id.prompt.md"
  {
    cat "$TOOLS/segment_prompt.md"; echo
    echo "## Wrapper note for this session (Tools/session_run.sh)"
    echo "- Pool: $POOL: $desc. Session $seq, started $(fmt_t "$start")."
    echo "- Allowance: $budget. \`Tools/zai_quota.sh\` prints this session's spend and its pool's limits."
    echo "- The wrapper ends this session $(( SESSION_MAX_S / 60 )) min after its start, at ${SESSION_KILL_PCT}% of the allowance, when the repo's window room drops under $SESSION_MIN_ROOM credits, when the quota verdict leaves GO (weekly mark, window spent, peak hours), so start no new item after $(( SESSION_MAX_S / 60 - SESSION_MAX_S / 360 )) min."
    echo "- \`Saved/segment.lock\` is yours: \`Tools/segment_gate.sh\` answers GO to it. You are the only writer in this tree."
    echo "$note"
    echo "- Finish by following \"Wrap up\" in the prompt above: write the handoff and the PROGRESS.md entry, commit, remove the lock, then stop. The next session starts two minutes later, so stopping on a wrap-up trigger hands the work on."
  } > "$prompt"

  # the worker: its own session and process group, so it can be ended whole
  export CG_SESSION_ID="$sid" CG_POOL="$POOL" SEGMENT_RUN_ID="$run_id"
  if [ "$POOL" = zai ]; then
    if [ "${ZAI_HARNESS:-claude-glm}" = hermes ]; then
      ( exec setsid hermes --yolo --in "$CG_ROOT" -m glm-5.3-flash \
          --usage-file "$LOGS/$run_id.usage.json" -z "$(cat "$prompt")" ) \
        < /dev/null > "$stream" 2> "$err" &
    else
      ( export Z_AI_API_KEY="${Z_AI_API_KEY:-$(tr -d '[:space:]' < "$HOME/.config/zai/apikey")}"
        exec setsid bash -c 'source "$1"; claude-glm -p --dangerously-skip-permissions --output-format stream-json --verbose --session-id "$2"' \
          _ "$HOME/.bashrc.d/claude-toggle.sh" "$sid" ) < "$prompt" > "$stream" 2> "$err" &
    fi
  else
    ( export ANTHROPIC_AUTH_TOKEN="$(go_key)"
      exec setsid claude --settings "$(ocgo_settings)" -p --dangerously-skip-permissions \
        --output-format stream-json --verbose --session-id "$sid" ) < "$prompt" > "$stream" 2> "$err" &
  fi
  wpid=$!
  echo "$wpid" > "$CG_LOCK/pgid"

  for ((i = 0; i < 45; i++)); do model=$(init_model "$stream"); [ -n "$model" ] && break; alive "$wpid" || break; sleep 2; done
  case "$POOL:$model" in
    ocgo:opencode-go/*) ;; zai:glm-*|zai:claude-*) ;; *:) ;;
    *) killed="lane: the first request ran as $model, not the $POOL lane" ;;
  esac
  while [ -z "$killed" ] && alive "$wpid"; do
    poll=$SESSION_POLL_S; [ "$POOL" = zai ] || poll=$OCGO_POLL_S
    for ((i = 0; i < poll; i += 5)); do alive "$wpid" || break; sleep 5; done
    alive "$wpid" || break
    if stream_result "$stream"; then linger="result event"; break; fi
    if [ $(( $(now) - start )) -ge "$SESSION_MAX_S" ]; then killed="time, $(( SESSION_MAX_S / 60 )) min"; break; fi
    if [ "$POOL" = zai ]; then
      u=$(python3 "$TOOLS/session_usage.py" --root "$CG_ROOT" --session "$sid" 2>/dev/null) || u="{}"
      c=$(jq -r '.sess_credits // 0' <<< "$u" 2>/dev/null) || c=0
      if awk -v c="${c:-0}" -v a="$allowance" -v k="$SESSION_KILL_PCT" 'BEGIN { exit !(100 * c >= a * k) }'; then
        killed="credits: $c of $allowance"; break
      fi
      # pacing: the 5-hour window and the week are shared with the whole repo,
      # so watch their room too, not just this session's own spend. A quota
      # fetch that fails or does not parse is skipped, not treated as zero.
      m=$("$TOOLS/zai_quota.sh" --machine 2>/dev/null) || m=""
      if [ -n "$m" ]; then
        proom=$(sed -n 's/^ROOM=//p' <<< "$m" | tail -1); verdict=$(sed -n 's/^VERDICT=//p' <<< "$m" | tail -1)
        case "$proom" in ''|*[!0-9]*) proom="" ;; esac
        if [ -n "$proom" ]; then
          if [ -n "$verdict" ] && [ "$verdict" != GO ]; then killed="pacing: $verdict (repo window room $proom)"; break; fi
          if [ "$proom" -lt "$SESSION_MIN_ROOM" ]; then killed="pacing: repo window room $proom under the $SESSION_MIN_ROOM reserve"; break; fi
        fi
      fi
    else
      u=$(python3 "$TOOLS/session_usage.py" --root "$CG_ROOT" --session "$sid" 2>/dev/null) || u="{}"
      c=$(jq -r '.sess_allowance // 0' <<< "$u" 2>/dev/null) || c=0
      if awk -v c="${c:-0}" -v a="$CG_SESSION_ALLOWANCE" -v k="$SESSION_KILL_PCT" 'BEGIN { exit !(100 * c >= a * k) }'; then
        killed="allowance: $c of $CG_SESSION_ALLOWANCE dollars"; break
      fi
      bad=$(go_bad)
      if [ "$bad" = unreadable ]; then
        go_miss=$(( go_miss + 1 )); [ "$go_miss" -ge 2 ] && { killed="meter: usage meters unreadable for two checks"; break; }
      elif [ -n "$bad" ]; then killed="meter: $bad"; break
      else go_miss=0; fi
    fi
    ctx=$(jq -r '.last_context // 0' <<< "$u" 2>/dev/null) || ctx=0
    case "$ctx" in ''|*[!0-9]*) ctx=0 ;; esac
    if [ "$ctx" -ge "$SESSION_CONTEXT_MAX" ]; then
      killed="context: $ctx of $SESSION_CONTEXT_MAX tokens"; break
    fi
  done
  if [ -n "$killed" ]; then
    log_run "session $seq $POOL: ending it ($killed)"
    kill -TERM -- "-$wpid" 2>/dev/null || true
    for ((i = 0; i < 60; i++)); do alive "$wpid" || break; sleep 1; done
  elif [ -n "$linger" ]; then
    # claude -p can stay alive after its result event while a background Bash
    # task runs (seen 2026-12-21: a hung `mv` kept session 5 alive 10 min past
    # its wrap-up, which let the hourly backstop start session 6 on the tree)
    log_run "session $seq $POOL: result event seen, ending the lingering worker"
    kill -TERM -- "-$wpid" 2>/dev/null || true
    for ((i = 0; i < 10; i++)); do alive "$wpid" || break; sleep 1; done
  fi
  kill -KILL -- "-$wpid" 2>/dev/null || true
  wait "$wpid" && rc=0 || rc=$?
  if [ -n "$killed" ]; then reason="killed: $killed"
  elif [ -d "$CG_LOCK" ] && [ "$(cat "$CG_LOCK/run_id" 2>/dev/null)" = "$run_id" ]; then
    reason=$(jq -r 'select(.type=="result") | if .is_error then "error: \(.subtype // "result")" else "ended without wrap-up" end' "$stream" 2>/dev/null | tail -1 || true)
    [ -n "$reason" ] || reason="ended without wrap-up (no result)"
    [ "$rc" -eq 0 ] || reason="$reason, exit $rc"
  else reason="wrapped_up"; fi
  finalize "$reason" "$(now)" "$run_id"
  echo "session $seq ($POOL): $reason, $(state_get spent) of $(state_get allowance), $(state_get items_closed) commits"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    zai|ocgo) POOL=$1; run_session ;;
    --recover) recover ;;
    --price) [ $# -ge 2 ] || { usage; exit 2; }; exec python3 "$TOOLS/session_usage.py" --root "$CG_ROOT" --session "$2" ;;
    *) usage; exit 2 ;;
  esac
fi
