#!/usr/bin/env bash
# Build the legacy NWN:EE libhydrogen API surface (commit 471b749, 2019-01-23)
# as a shared library for the P0.6 legacy protocol spike.
# Usage: tools/legacy_spike/build_hydrogen.sh [OUT_DIR]
set -euo pipefail

OUT_DIR="${1:-/tmp/nwn-legacy-libhydrogen}"
REPO="${LIBHYDROGEN_REPO:-https://github.com/jedisct1/libhydrogen.git}"
COMMIT="471b749"

if [ ! -f "$OUT_DIR/hydrogen.c" ]; then
  mkdir -p "$OUT_DIR"
  git clone -q "$REPO" "$OUT_DIR"
  git -C "$OUT_DIR" checkout -q "$COMMIT"
fi

cc -O2 -fPIC -shared -I"$OUT_DIR" "$OUT_DIR/hydrogen.c" -o "$OUT_DIR/libhydrogen.so"
echo "$OUT_DIR/libhydrogen.so"
