#!/usr/bin/env python3
"""PRC8 artifact inventory (P0.3).

Verifies the PRC8 hak/TLK set required by the PRC8_Tester fixture is present
in the local EE user data and records paths, sizes and content hashes in
reports/prc8-artifacts.json.

Usage: python3 tools/corpus/prc8_artifacts.py [--userdir ...] [--out ...]
"""

import argparse
import hashlib
import json
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_USERDIR = Path.home() / ".local/share/Neverwinter Nights"

REQUIRED_HAKS = [
    "prc8_2das", "prc8_scripts", "prc8_nsb", "prc8_spells",
    "prc8_epicspells", "prc8_psionics", "prc8_race", "prc8_textures",
    "prc8_misc", "prc8_craft2das",
]
REQUIRED_TLKS = ["prc8_consortium"]


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def find_file(directory: Path, stem: str, ext: str) -> Path | None:
    exact = directory / f"{stem}{ext}"
    if exact.is_file():
        return exact
    for p in directory.iterdir():
        if p.is_file() and p.name.lower() == (stem + ext).lower():
            return p
    return None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--userdir", default=str(DEFAULT_USERDIR))
    ap.add_argument("--out", default=str(REPO / "reports" / "prc8-artifacts.json"))
    args = ap.parse_args()

    userdir = Path(args.userdir)
    hakdir = userdir / "hak"
    tlkdir = userdir / "tlk"

    required = []
    missing = []
    for stem in REQUIRED_HAKS:
        p = find_file(hakdir, stem, ".hak")
        if p is None:
            missing.append(f"{stem}.hak")
            continue
        required.append({
            "kind": "hak", "name": stem,
            "path": str(p), "size_bytes": p.stat().st_size,
            "sha256": sha256(p),
        })
    for stem in REQUIRED_TLKS:
        p = find_file(tlkdir, stem, ".tlk")
        if p is None:
            # some installs keep the TLK next to haks
            p = find_file(hakdir, stem, ".tlk")
        if p is None:
            missing.append(f"{stem}.tlk")
            continue
        required.append({
            "kind": "tlk", "name": stem,
            "path": str(p), "size_bytes": p.stat().st_size,
            "sha256": sha256(p),
        })

    extras = []
    if hakdir.is_dir():
        for p in sorted(hakdir.iterdir(), key=lambda x: x.name.lower()):
            if p.is_file() and p.name.lower().startswith("prc8") and \
               p.name.lower().endswith((".hak", ".tlk")):
                stem = p.stem.lower()
                if stem not in REQUIRED_HAKS and stem not in REQUIRED_TLKS:
                    extras.append({"name": p.name, "size_bytes": p.stat().st_size})

    out = {
        "userdir": str(userdir),
        "required_ok": not missing,
        "missing": missing,
        "required": required,
        "required_total_bytes": sum(r["size_bytes"] for r in required),
        "other_prc8_files_present": extras,
    }
    dest = Path(args.out)
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(out, indent=2) + "\n")
    print(f"required: {len(required)}/{len(REQUIRED_HAKS) + len(REQUIRED_TLKS)}"
          f"  missing: {missing}")
    print(f"total bytes: {out['required_total_bytes']}")
    print(f"other prc8 files present: {len(extras)}")
    print(f"wrote {dest}")
    return 0 if not missing else 1


if __name__ == "__main__":
    raise SystemExit(main())
