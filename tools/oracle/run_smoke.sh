#!/usr/bin/env bash
# Run the pinned nwnxee oracle image on a module headless and capture its log.
# Usage: tools/oracle/run_smoke.sh [out.log]
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
IMAGE="${ORACLE_IMAGE:-nwnxee/unified:build8193.37.17}"
USERDIR="${NWN_USERDIR:-$HOME/.local/share/Neverwinter Nights}"
MODULE="${ORACLE_MODULE:-PRC8_Tester}"
MODULES="${ORACLE_MODULES:-$REPO/../prc/PRC8/nwn/nwnprc/trunk/CompiledResources}"
SECS="${ORACLE_SECS:-25}"
OUT="${1:-/tmp/oracle_smoke.log}"
NAME="newnw-oracle-$$"
trap 'docker rm -f "$NAME" >/dev/null 2>&1 || true' EXIT

set +e
timeout "$SECS" docker run --rm --name "$NAME" \
  -e "NWN_MODULE=$MODULE" -e NWN_TAIL_LOGS=y -e NWN_SERVERNAME=newnw-oracle \
  -e NWN_MAXCLIENTS=1 -e NWN_PUBLICSERVER=0 \
  -e NWN_PLAYERASSWORD=x -e NWN_ADMINPASSWORD=x \
  -v "$USERDIR/hak:/nwn/home/hak:ro" \
  -v "$USERDIR/tlk:/nwn/home/tlk:ro" \
  -v "$MODULES:/nwn/home/modules:ro" \
  "$IMAGE" > "$OUT" 2>&1
rc=$?
set -e
docker rm -f "$NAME" >/dev/null 2>&1 || true
if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ]; then
  echo "oracle run failed (rc=$rc); see $OUT" >&2
  exit "$rc"
fi
echo "captured $(wc -l < "$OUT") lines to $OUT (timeout=${SECS}s)"
