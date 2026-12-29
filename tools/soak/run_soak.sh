#!/usr/bin/env bash
# Launch a world-backed newnw server and run the headless soak client
# against it (M3.3). Writes server log/events (JSONL), metrics snapshots
# (JSONL), client progress (JSONL) and the final soak report under the report
# directory. Two soak accounts are created in a fresh state DB.
#
# Usage: tools/soak/run_soak.sh [--duration-s SEC] [--cycles N]
#          [--module-file PATH] [--module NAME] [--root DIR] [--port PORT]
#          [--report-dir DIR] [--moves N] [--chats N] [--reconnect-every N]
# Defaults: duration-s 60, cycles 0 (duration-driven), port 0 (ephemeral),
# root data/base, module-file ../prc/PRC8/.../PRC8_Tester.mod when present.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="${NWN_BIN:-$REPO/bin/newnw}"
DURATION_S=60
CYCLES=0
MOVES=2
CHATS=2
RECONNECT_EVERY=5
ROOT="$REPO/data/base"
MODULE_FILE=""
MODULE=""
PORT=0
STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT_DIR="$REPO/reports/soak-$STAMP"
PASS="${SOAK_PASSWORD:-soak-local-pass}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --duration-s) shift; DURATION_S="$1" ;;
    --cycles) shift; CYCLES="$1" ;;
    --moves) shift; MOVES="$1" ;;
    --chats) shift; CHATS="$1" ;;
    --reconnect-every) shift; RECONNECT_EVERY="$1" ;;
    --module-file) shift; MODULE_FILE="$1" ;;
    --module) shift; MODULE="$1" ;;
    --root) shift; ROOT="$1" ;;
    --port) shift; PORT="$1" ;;
    --report-dir) shift; REPORT_DIR="$1" ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ ! -x "$BIN" ]; then
  echo "newnw binary not found: $BIN (build: nim c -o:bin/newnw src/newnw.nim)" >&2
  exit 1
fi
for tool in "$BIN" "$ROOT"; do
  if [ ! -e "$tool" ]; then echo "missing: $tool" >&2; exit 1; fi
done

if [ -z "$MODULE_FILE" ] && [ -z "$MODULE" ]; then
  DEFAULT_MOD="$REPO/../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod"
  if [ -f "$DEFAULT_MOD" ]; then
    MODULE_FILE="$DEFAULT_MOD"
  fi
fi

mkdir -p "$REPORT_DIR"
DB="$REPORT_DIR/state.sqlite"
SRV_OUT="$REPORT_DIR/server.out"
SRV_ERR="$REPORT_DIR/server.err"

printf '%s\n' "$PASS" | "$BIN" account create soak0 --db "$DB" >/dev/null
printf '%s\n' "$PASS" | "$BIN" account create soak1 --db "$DB" >/dev/null

SRV_ARGS=(--db "$DB" --bind 127.0.0.1 --port "$PORT" --root "$ROOT"
  --metrics-file "$REPORT_DIR/metrics.jsonl" --metrics-interval 5
  --log-file "$REPORT_DIR/server.jsonl" --log-json)
if [ -n "$MODULE_FILE" ]; then SRV_ARGS+=(--module-file "$MODULE_FILE"); fi
if [ -n "$MODULE" ]; then SRV_ARGS+=(--module "$MODULE"); fi

"$BIN" server "${SRV_ARGS[@]}" >"$SRV_OUT" 2>"$SRV_ERR" &
SERVER_PID=$!
cleanup() {
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    kill -TERM "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT

LISTEN_LINE=""
for _ in $(seq 1 600); do
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "server exited before listening; see $SRV_ERR" >&2
    exit 1
  fi
  LISTEN_LINE="$(grep -m1 'listening on udp://' "$SRV_OUT" || true)"
  if [ -n "$LISTEN_LINE" ]; then break; fi
  sleep 0.1
done
if [ -z "$LISTEN_LINE" ]; then
  echo "server did not report a listen address within 60s; see $SRV_ERR" >&2
  exit 1
fi
ADDR="${LISTEN_LINE#*udp://}"
ADDR="${ADDR%% *}"
URL="$ADDR"
echo "server listening at $URL (report dir: $REPORT_DIR)"

CLIENT_ARGS=(--url "$URL" --client "soak0:$PASS:hero" --client "soak1:$PASS:hero"
  --moves "$MOVES" --chats "$CHATS" --reconnect-every "$RECONNECT_EVERY"
  --progress)
if [ "$CYCLES" -gt 0 ]; then
  CLIENT_ARGS+=(--cycles "$CYCLES")
else
  CLIENT_ARGS+=(--duration-s "$DURATION_S")
fi

set +e
"$BIN" soak "${CLIENT_ARGS[@]}" >"$REPORT_DIR/soak-report.json" \
  2>"$REPORT_DIR/soak-progress.jsonl"
SOAK_RC=$?
set -e

cleanup
trap - EXIT

echo "soak report: $REPORT_DIR/soak-report.json"
echo "metrics:     $REPORT_DIR/metrics.jsonl"
if [ "$SOAK_RC" -eq 0 ]; then
  echo "soak: OK"
else
  echo "soak: FAILED (rc=$SOAK_RC)"
fi
exit "$SOAK_RC"
