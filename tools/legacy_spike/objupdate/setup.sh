#!/usr/bin/env bash
# Python env for tools/legacy_spike/objupdate: the stock nwserver writer
# functions are emulated (Unicorn) with dummy objects to derive GameObjUpdate
# command layouts without reading disassembly by hand.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
python3 -m venv "$here/.venv"
"$here/.venv/bin/pip" install -q unicorn capstone pyelftools
"$here/.venv/bin/python" -I -c 'import unicorn, capstone, elftools; print("ok", unicorn.__version__)'
echo "env ready: $here/.venv"
