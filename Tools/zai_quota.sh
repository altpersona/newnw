#!/usr/bin/env bash
# zai_quota.sh — GLM Coding Plan quota check + work gate for this repo (read-only).
#
# Every Z.ai client on this machine bills the same Coding Plan key (ZCode,
# Claude Code via zai-rewrite-proxy, hermes, ...), so the plan lines are
# plan-wide while the repo, this-session and segment lines price ZCode
# sessions in this directory only. AGENTS.md "Z.ai plan metering" says when
# to run this. Rates verified 2026-12-19.
#
# Usage: Tools/zai_quota.sh            quota + peak state + verdict
#        Tools/zai_quota.sh --gate     same output; exit 0 only on GO
#        Tools/zai_quota.sh --machine  only VERDICT=, PLAN5_USED=, WEEK_USED=,
#                                   PLAN5_RESET_S=, WEEK_RESET_S=, NEXT_RESET_S=,
#                                   REPO5=, ROOM= (credits left before the
#                                   window wrap-up mark); for the scripts
# Lines:  repo          this directory, 5-hour window
#         this session  credits and requests of the session behind the latest
#                      completed request here, all of them
#         segment       credits and requests of every session here since the
#                      segment's GO time: Saved/segment.lock/since, else
#                      $ZAI_SEGMENT_SINCE (epoch seconds); no line without one
#         this session and segment both skip query_source session_title rows
#         repo and segment also count this directory's Claude Code sessions
#         (the scripted schedule, Tools/session_run.sh), priced from their
#         transcripts by Tools/session_usage.py at the same rates
# Key:    $ZAI_API_KEY, else ~/.config/zai/apikey, else ZCode's provider config
# Budgets (credits; Pro plan caps are 12,000 / 5 h and 60,000 / week):
#         ZAI_WINDOW_BUDGET  repo spend allowed per 5 h window (default 1700)
#         ZAI_SOFT_PCT       wrap-up at this % of a budget   (default 75)
#         ZAI_HARD_PCT       stop at this % of a plan cap    (default 90)
#         ZAI_ALLOW_PEAK=1   --gate ignores peak hours (user override only)
# Go pool: with $CG_POOL=ocgo (set by Tools/session_run.sh for a session it
#         started on OpenCode Go) the verdict is the Go gate from
#         Tools/session_lib.sh, and the lines of the Go session are printed
# Exit:   0 GO · 1 not GO (peak, wrap-up or stop) · 2 could not read quota
set -euo pipefail

MODE=report
case "${1:-}" in
  "") ;;
  --gate) MODE=gate ;;
  --machine) MODE=machine ;;
  -h|--help) sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
  *) echo "usage: $0 [--gate]" >&2; exit 2 ;;
esac

WINDOW_BUDGET="${ZAI_WINDOW_BUDGET:-1700}"
SOFT="${ZAI_SOFT_PCT:-75}"
HARD="${ZAI_HARD_PCT:-90}"

# --- key: env, key file, then ZCode's own provider config ---
KEY="${ZAI_API_KEY:-}"
if [ -z "$KEY" ] && [ -r "$HOME/.config/zai/apikey" ]; then
  KEY=$(tr -d '[:space:]' < "$HOME/.config/zai/apikey")
fi
if [ -z "$KEY" ] && [ -r "$HOME/.open-z-code/v2/provider_config.json" ]; then
  KEY=$(jq -r '.config.providerConfigRules.providerRules[]? | select(.providerId=="zai-standard-api")
                | .config.access.apiKey // ""' "$HOME/.open-z-code/v2/provider_config.json")
fi
[ -n "$KEY" ] || { echo "zai_quota: no key (set ZAI_API_KEY or ~/.config/zai/apikey)" >&2; exit 2; }

RESP=$(curl -sS -m 15 -H "Authorization: Bearer $KEY" -H "Accept: application/json" \
  https://api.z.ai/api/monitor/usage/quota/limit) \
  || { echo "zai_quota: monitor endpoint unreachable" >&2; exit 2; }

PARSED=$(jq -r '
  (.data // {}) as $d | ($d.limits // []) as $l
  # 2026-12-24: the monitor answers the 5-hour limit without nextResetTime and
  # the weekly one above its cap (currentValue > usage). Default every missing
  # reset to 0 so the TSV never has an empty field (empty fields shifted the
  # read and printed the weekly reset as a credit count).
  | ($l | map(select(.number == 5)) | .[0]) as $h
  | ($l | map(select(.number != 5)) | .[0]) as $w
  | if $h == null or $w == null then "ERR" else
      [$d.level // "?", ($h.currentValue | floor), ($h.usage | floor),
       (($h.nextResetTime // 0) | floor),
       ($w.currentValue | floor), ($w.usage | floor),
       (($w.nextResetTime // 0) | floor)] | @tsv
    end' <<< "$RESP") || PARSED=ERR
if [ "$PARSED" = "ERR" ] || [ -z "$PARSED" ]; then
  echo "zai_quota: unexpected monitor response: ${RESP:0:200}" >&2
  exit 2
fi
IFS=$'\t' read -r LEVEL U5 C5 R5 UW CW RW <<< "$PARSED"
for v in U5 C5 R5 UW CW RW; do
  case "${!v}" in ''|*[!0-9]*) printf -v "$v" 0 ;; esac
done

# --- peak = Mon-Fri 06:00-10:00 UTC (14:00-18:00 UTC+8); everything else is 0.5x ---
DOW=$(date -u +%u)
HOUR=$((10#$(date -u +%H)))
if [ "$DOW" -le 5 ] && [ "$HOUR" -ge 6 ] && [ "$HOUR" -lt 10 ]; then PEAK=1; else PEAK=0; fi

# --- this repo's spend, priced from ZCode's per-request usage log ---
# credit = (uncached*in + cached*cached_in + output*out) / 10000 at standard
# rates, x1 inside peak hours and x0.5 off-peak.
# Flash uses the promo multipliers (half price through 2027-01-31 UTC+8).
ROOT=$(cd "$(dirname "$0")/.." && pwd | tr -d "'")
DB="$HOME/.open-z-code/cli/db/db.sqlite"
# Windows anchored on the reported reset when the API sends one; when a reset
# is missing (the 5-hour limit has none while unused) fall back to a rolling
# window ending now instead of a reset of 0, which put the window start in the
# future and counted a week of requests as one window.
NOW_S=$(date +%s)
NOW_MS=$(( NOW_S * 1000 ))
if [ "$R5" -gt "$NOW_MS" ]; then W5=$(( R5 - 5 * 3600 * 1000 ))
else W5=$(( NOW_MS - 5 * 3600 * 1000 )); fi
if [ "$RW" -gt "$NOW_MS" ]; then WK=$(( RW - 7 * 24 * 3600 * 1000 ))
else WK=$(( NOW_MS - 7 * 24 * 3600 * 1000 )); fi
FLASH_PROMO_END=$(date -u -d '2027-01-31 16:00:00' +%s)000
# segment GO time in epoch seconds: the lock's `since`, else $ZAI_SEGMENT_SINCE;
# neither (or not a whole number) leaves SINCE empty and the segment line out.
SINCE="${ZAI_SEGMENT_SINCE:-}"
if [ -r "$ROOT/Saved/segment.lock/since" ]; then
  SINCE=$(tr -d '[:space:]' < "$ROOT/Saved/segment.lock/since" 2>/dev/null) || SINCE=""
fi
case "$SINCE" in ''|*[!0-9]*) SINCE="" ;; esac
SEGS=$(( 10#${SINCE:-0} * 1000 ))
RS5=""; RSW=""; N5=0; LCTX=0; LHIT=0; BRK=0; COLD=0; NTOT=0; RSS=""; RNS=""; RSEG=""; NSEG=""
if command -v sqlite3 >/dev/null && [ -r "$DB" ]; then
  ROW=$(sqlite3 -readonly -separator $'\t' "$DB" "
    with s as (
      select m.input_tokens i, m.cache_read_input_tokens c, m.output_tokens o, m.completed_at t,
             m.session_id sid, lower(m.model_id) mdl, m.query_source src
      from model_usage m join session se on se.id = m.session_id
      where m.provider_id = 'zai-standard-api' and m.status = 'completed' and m.input_tokens > 0
        and (se.owner_project_path = '$ROOT' or se.directory = '$ROOT')
    ), p as (
      select *,
        case mdl when 'glm-5.4' then 4.6 when 'glm-5.3' then 6.9
                 when 'glm-5.3-flash' then (case when t < $FLASH_PROMO_END then 1.15 else 2.3 end) end mi,
        case mdl when 'glm-5.4' then 1.1  when 'glm-5.3' then 1.7
                 when 'glm-5.3-flash' then (case when t < $FLASH_PROMO_END then 0.28 else 0.56 end) end mc,
        case mdl when 'glm-5.4' then 16   when 'glm-5.3' then 24
                 when 'glm-5.3-flash' then (case when t < $FLASH_PROMO_END then 4 else 8 end) end mo,
        row_number() over (partition by sid order by t) n,
        lag(t) over (partition by sid order by t) pt
      from s
    ), q as (
      select *, ((i - c) * mi + c * mc + o * mo) / 10000.0
                * (case when cast(strftime('%w', t / 1000, 'unixepoch') as int) between 1 and 5
                         and substr(strftime('%H', t / 1000, 'unixepoch'), 1, 2) between '06' and '09'
                        then 1 else 0.5 end) cr,
             100.0 * c / i hit
      from p
    )
    select round(coalesce(sum(case when t >= $W5 then cr end), 0)),
           round(coalesce(sum(case when t >= $WK then cr end), 0)),
           sum(case when t >= $W5 then 1 else 0 end),
           coalesce((select i   from q order by t desc limit 1), 0),
           coalesce((select hit from q order by t desc limit 1), 0),
           (select count(*) from q where n > 1 and hit < 60 and i >= 2000 and t - pt < 900000),
           (select count(*) from q where n > 1 and hit < 60 and i >= 2000 and coalesce(t - pt, 0) >= 900000),
           count(*),
           coalesce((select round(sum(cr)) from q where src is not 'session_title'
                       and sid = (select sid from q order by t desc limit 1)), 0),
           (select count(*) from q where src is not 'session_title'
                       and sid = (select sid from q order by t desc limit 1)),
           coalesce((select round(sum(cr)) from q where src is not 'session_title' and t >= $SEGS), 0),
           (select count(*) from q where src is not 'session_title' and t >= $SEGS)
    from q;" 2>/dev/null) || ROW=""
  if [ -n "$ROW" ]; then
    IFS=$'\t' read -r RS5 RSW N5 LCTX LHIT BRK COLD NTOT RSS RNS RSEG NSEG <<< "$ROW"
  fi
fi

# --- this directory's Claude Code sessions, priced from their transcripts ---
# Adds to the repo and segment lines. With $CG_SESSION_ID (the wrapper sets it
# for the session it started) the "this session" lines are that process.
CC=""; SESSN=0
if [ -r "$ROOT/Tools/session_usage.py" ]; then
  CCARGS=(--root "$ROOT" --since "$(( W5 / 1000 ))")
  [ -z "$SINCE" ] || CCARGS+=(--since-seg "$SINCE")
  [ -z "${CG_SESSION_ID:-}" ] || CCARGS+=(--session "$CG_SESSION_ID")
  CC=$(python3 "$ROOT/Tools/session_usage.py" "${CCARGS[@]}" 2>/dev/null) || CC=""
fi
if [ -n "$CC" ] && jq -e 'type == "object"' <<< "$CC" >/dev/null 2>&1; then
  RS5=$(awk -v a="${RS5:-0}" -v b="$(jq -r '.credits // 0' <<< "$CC")" 'BEGIN { printf "%.2f", a + b }')
  RSEG=$(awk -v a="${RSEG:-0}" -v b="$(jq -r '.seg_credits // 0' <<< "$CC")" 'BEGIN { printf "%.2f", a + b }')
  N5=$(( ${N5:-0} + $(jq -r '.requests // 0' <<< "$CC") ))
  NSEG=$(( ${NSEG:-0} + $(jq -r '.seg_requests // 0' <<< "$CC") ))
  SESSN=$(jq -r '.sess_requests // 0' <<< "$CC")
fi
# ${CC:-{}} appends a literal '}' to the value in bash (the default word stops
# at the first brace); build the fallback explicitly so jq never sees "…}}".
CCJ="${CC:-}"; [ -n "$CCJ" ] || CCJ="{}"

# --- verdict: highest of plan-wide safety (soft/hard % of a cap) and repo pacing ---
rank=0
reasons=()
bump() {  # bump <0 go|1 wrap-up|2 stop> <reason>
  [ "$1" -gt "$rank" ] && rank=$1
  reasons+=("$2")
}
P5=0; PW=0
[ "$C5" -gt 0 ] && P5=$(( U5 * 100 / C5 ))
[ "$CW" -gt 0 ] && PW=$(( UW * 100 / CW ))
if   [ "$P5" -ge "$HARD" ]; then bump 2 "plan 5-hour window at ${P5}% (stop >= ${HARD}%)"
elif [ "$P5" -ge "$SOFT" ]; then bump 1 "plan 5-hour window at ${P5}% (wrap up >= ${SOFT}%)"; fi
if   [ "$PW" -ge "$HARD" ]; then bump 2 "plan weekly quota at ${PW}% (stop >= ${HARD}%)"
elif [ "$PW" -ge "$SOFT" ]; then bump 1 "plan weekly quota at ${PW}% (wrap up >= ${SOFT}%)"; fi
RS5I=${RS5%.*}
[ -n "$RS5I" ] || RS5I=0
# NEXT_RESET: the reset that frees the pool; ROOM: credits before the window wrap-up mark
if [ "$PW" -ge "$SOFT" ] && [ "$RW" -gt 0 ]; then NEXT_RESET=$(( RW / 1000 ))
elif [ "$R5" -gt 0 ]; then NEXT_RESET=$(( R5 / 1000 ))
else NEXT_RESET=$(( NOW_S + 5 * 3600 )); fi
ROOM=$(( WINDOW_BUDGET * SOFT / 100 - RS5I )); [ "$WINDOW_BUDGET" -gt 0 ] || ROOM=0
if [ "$WINDOW_BUDGET" -gt 0 ]; then
  PR=$(( RS5I * 100 / WINDOW_BUDGET ))
  if   [ "$PR" -ge 100 ]; then bump 2 "repo spent ${RS5I} of its ${WINDOW_BUDGET} window budget (wait for the reset)"
  elif [ "$PR" -ge "$SOFT" ]; then bump 1 "repo at ${PR}% of its ${WINDOW_BUDGET} window budget"; fi
fi

case "$rank" in 0) VERDICT=GO ;; 1) VERDICT=WRAP_UP ;; *) VERDICT=STOP ;; esac
if [ "$PEAK" = 1 ]; then
  [ "$rank" -eq 0 ] && VERDICT=PEAK
  PEAKTXT="PEAK — 2x credits"
  reasons+=("peak hours: no new autonomous work (Mon-Fri 01:00-05:00 EST)")
else
  PEAKTXT="off-peak — 0.5x credits"
fi
# --- a session the wrapper started on OpenCode Go is gated by Go's meters ---
if [ "${CG_POOL:-}" = ocgo ] && [ -r "$ROOT/Tools/session_lib.sh" ]; then
  # shellcheck source=session_lib.sh
  source "$ROOT/Tools/session_lib.sh"
  go_verdict "${CG_SESSION_ALLOWANCE:-}" "$(jq -r '.sess_allowance // 0' <<< "$CCJ")"
  VERDICT=$GO_VERDICT; PEAKTXT="OpenCode Go pool, no Z.ai use in this session"
  reasons=("OpenCode Go: $GO_WHY")
fi

if [ "$MODE" = machine ]; then
  printf 'VERDICT=%s\nPLAN5_USED=%s\nWEEK_USED=%s\nPLAN5_RESET_S=%s\nWEEK_RESET_S=%s\nNEXT_RESET_S=%s\nREPO5=%s\nROOM=%s\n' \
    "$VERDICT" "$U5" "$UW" "$(( R5 / 1000 ))" "$(( RW / 1000 ))" "$NEXT_RESET" "${RS5I:-0}" "${ROOM:-0}"
  exit 0
fi

echo "Z.ai Coding Plan: $LEVEL    $(date '+%a %Y-%m-%d %H:%M %Z') — $PEAKTXT"
if [ "$R5" -gt 0 ]; then R5TXT=$(date -d "@$((R5 / 1000))" '+%a %b %d %H:%M %Z'); else R5TXT="n/a (not reported)"; fi
if [ "$RW" -gt 0 ]; then RWTXT=$(date -d "@$((RW / 1000))" '+%a %b %d %H:%M %Z'); else RWTXT="n/a (not reported)"; fi
printf '  plan  5-hour   %6d / %d   %3d%%   resets %s\n' "$U5" "$C5" "$P5" "$R5TXT"
printf '  plan  weekly   %6d / %d   %3d%%   resets %s\n' "$UW" "$CW" "$PW" "$RWTXT"
[ "${CG_POOL:-}" != ocgo ] || echo "  OpenCode Go   $GO_SUMMARY"
if [ -n "${RS5:-}" ]; then
  printf '  repo  5-hour   %6d / %d   %3d%%   %d model requests this window, %d this week\n' \
    "$RS5I" "$WINDOW_BUDGET" "$(( RS5I * 100 / (WINDOW_BUDGET > 0 ? WINDOW_BUDGET : 1) ))" "$N5" "$NTOT"
  if [ "$SESSN" -gt 0 ]; then
    printf '  cache last request: %d-token context, %.1f%% cached (this session)\n' "$(jq -r '.sess_context // 0' <<< "$CC")" "$(jq -r '.sess_hit // 0' <<< "$CC")"
  else
    printf '  cache last request: %d-token context, %.1f%% cached; cache breaks this week: %d; cold re-reads after >15 min idle: %d\n' \
      "$LCTX" "$LHIT" "$BRK" "$COLD"
  fi
  if [ "$SESSN" -gt 0 ] && [ "${CG_POOL:-}" = ocgo ]; then
    printf '  this session (OpenCode Go): $%s counted against the allowance of $%s, %d requests\n' \
      "$(jq -r '.sess_allowance // 0' <<< "$CC")" "${CG_SESSION_ALLOWANCE:-0}" "$SESSN"
  elif [ "$SESSN" -gt 0 ]; then
    printf '  this session: %s credits, %d requests\n' "$(jq -r '.sess_credits // 0' <<< "$CC")" "$SESSN"
  else
    printf '  this session: %s credits, %s requests\n' "${RSS%.*}" "${RNS%.*}"
  fi
  if [ -n "$SINCE" ]; then
    printf '  segment: %s credits, %s requests\n' "${RSEG%.*}" "${NSEG%.*}"
  fi
else
  echo "  repo  5-hour   (no usage data for this directory)"
fi
if [ "${#reasons[@]}" -gt 0 ]; then
  echo "VERDICT: $VERDICT — ${reasons[*]}"
else
  echo "VERDICT: GO"
fi

[ "$MODE" = gate ] || exit 0
case "$VERDICT" in
  GO) exit 0 ;;
  PEAK) [ "${ZAI_ALLOW_PEAK:-0}" = 1 ] && exit 0; exit 1 ;;
  *) exit 1 ;;
esac
