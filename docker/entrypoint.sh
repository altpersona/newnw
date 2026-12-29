#!/bin/sh
# Headless newnw server launcher. With arguments, runs the newnw CLI instead
# (e.g. `docker compose run --rm server account create ...`).
set -eu
if [ "$#" -gt 0 ]; then
  exec /usr/local/bin/newnw "$@"
fi
set -- --bind "${NWN_BIND:-0.0.0.0}" --port "${NWN_PORT:-27000}" \
  --db "${NWN_STATE_DB:-/data/db/server-state.sqlite}" \
  --root "${NWN_ROOT:-/data/base}" --speed "${NWN_SPEED:-1}"
if [ -n "${NWN_MODULE:-}" ]; then
  set -- "$@" --module "${NWN_MODULE}"
fi
if [ -n "${NWN_MODULE_FILE:-}" ]; then
  set -- "$@" --module-file "${NWN_MODULE_FILE}"
fi
if [ -n "${NWN_HAKS:-}" ]; then
  for h in ${NWN_HAKS}; do set -- "$@" --hak "$h"; done
fi
exec /usr/local/bin/newnw server "$@"
