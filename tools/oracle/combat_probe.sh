#!/usr/bin/env bash
# Capture the oracle combat dual-run (M2.9): builds a minimal combat fixture
# module from the PRC8_Tester seed (our creature templates/GIT/scripts from
# tests/fixtures/combat_probe), runs it through the pinned nwnxee image, and
# writes the normalized NWNCOMBAT events to JSONL.
#
# Usage: tools/oracle/combat_probe.sh [out.jsonl]
# Env: ORACLE_MODULE_FILE, ORACLE_SECS, NWN_BIN
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
NWN="${NWN_BIN:-$REPO/../nwn/bin/nwn}"
MODULE_SRC="${ORACLE_MODULE_FILE:-$REPO/../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod}"
FIX="$REPO/tests/fixtures/combat_probe"
OUT="${1:-$REPO/tests/corpus/PRC8_Tester/oracle_combat_probe.jsonl}"
SECS="${ORACLE_SECS:-100}"

if [ ! -f "$MODULE_SRC" ]; then
  echo "fixture module not found: $MODULE_SRC" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/newnw_combat_probe.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
mkdir -p "$WORK/src" "$WORK/mod" "$WORK/modules"

( cd "$WORK/src" && "$NWN" erf -x -f "$MODULE_SRC" >/dev/null )
python3 "$REPO/tools/oracle/combat_probe_build.py" \
  "$WORK/src" "$FIX" "$WORK/mod" "$WORK/modules/newnw_combat_probe.mod"

ORACLE_MODULES="$WORK/modules" ORACLE_MODULE=newnw_combat_probe \
  ORACLE_SECS="$SECS" "$REPO/tools/oracle/run_smoke.sh" "$WORK/oracle.log"
python3 "$REPO/tools/oracle/normalize.py" "$WORK/oracle.log" \
  -o "$WORK/events.jsonl" >/dev/null
python3 "$REPO/tools/oracle/filter_events.py" "$WORK/events.jsonl" \
  NWNCOMBAT "$OUT"
