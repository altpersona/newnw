#!/usr/bin/env bash
# Capture the oracle dice-distribution stats probe (M2.9).
#
# Copies the fixture module, injects tests/fixtures/stats_probe.ncs as
# `nw_stats_probe`, points Mod_OnModLoad (hif_onmoduleload) at it, runs the
# pinned nwnxee image through tools/oracle/run_smoke.sh, and writes the
# normalized NWNSTATS events to the output JSONL (default:
# tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl).
#
# Usage: tools/oracle/stats_probe.sh [out.jsonl]
# Env: ORACLE_MODULE_FILE, NWSCRIPT_NSS, ORACLE_SECS, NWN_MODULE_SRC
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
NWN="${NWN_BIN:-$REPO/../nwn/bin/nwn}"
MODULE_SRC="${ORACLE_MODULE_FILE:-$REPO/../prc/PRC8/nwn/nwnprc/trunk/CompiledResources/PRC8_Tester.mod}"
NCS="$REPO/tests/fixtures/stats_probe.ncs"
OUT="${1:-$REPO/tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl}"
SECS="${ORACLE_SECS:-25}"

if [ ! -f "$MODULE_SRC" ]; then
  echo "fixture module not found: $MODULE_SRC" >&2
  exit 1
fi
if [ ! -f "$NCS" ]; then
  echo "probe ncs not found: $NCS" >&2
  exit 1
fi

NWSCRIPT_NSS="${NWSCRIPT_NSS:-}"
if [ -z "$NWSCRIPT_NSS" ]; then
  for cand in \
    "$HOME/.local/share/Neverwinter Nights/ovr/nwscript.nss" \
    "$REPO/../prc/FaerunTimeline_PRC8/tools/bin/nwnhome/ovr/nwscript.nss"; do
    if [ -f "$cand" ]; then NWSCRIPT_NSS="$cand"; break; fi
  done
fi
if [ -z "$NWSCRIPT_NSS" ] || [ ! -f "$NWSCRIPT_NSS" ]; then
  echo "nwscript.nss not found; set NWSCRIPT_NSS" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/newnw_stats_probe.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

mkdir -p "$WORK/mod" "$WORK/modules"
( cd "$WORK/mod" && "$NWN" erf -x -f "$MODULE_SRC" >/dev/null )
cp "$NCS" "$WORK/mod/nw_stats_probe.ncs"
cp "$NWSCRIPT_NSS" "$WORK/mod/nwscript.nss"
printf 'void main()\n{\n    ExecuteScript("nw_stats_probe", OBJECT_SELF);\n}\n' \
  > "$WORK/mod/hif_onmoduleload.nss"
( cd "$WORK/mod" && \
  "$NWN" script comp -o hif_onmoduleload.ncs hif_onmoduleload.nss >/dev/null 2>&1 && \
  rm -f nwscript.nss && \
  "$NWN" erf -c -f "$WORK/modules/newnw_stats_probe.mod" -e MOD . >/dev/null )
rm -f "$WORK/mod/nwscript.nss"

ORACLE_MODULES="$WORK/modules" ORACLE_MODULE=newnw_stats_probe \
  ORACLE_SECS="$SECS" "$REPO/tools/oracle/run_smoke.sh" "$WORK/oracle.log"
python3 "$REPO/tools/oracle/normalize.py" "$WORK/oracle.log" \
  -o "$WORK/events.jsonl" >/dev/null
grep 'NWNSTATS' "$WORK/events.jsonl" > "$OUT"
echo "wrote $(wc -l < "$OUT") NWNSTATS events to $OUT"
