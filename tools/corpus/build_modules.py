#!/usr/bin/env python3
"""Build corpus modules with nasher (M0.6).

Reads reports/corpus-manifest.json, patches Windows PRC8 include paths in
nasher.cfg to the local include dir, runs `nasher pack <target>` for every
module target, and records results in reports/corpus-build.json.

Usage: python3 tools/corpus/build_modules.py [--only NAME ...] [--limit N]
"""

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_MANIFEST = REPO / "reports" / "corpus-manifest.json"
DEFAULT_OUT = REPO / "reports" / "corpus-build.json"
DEFAULT_INCLUDE = (REPO.parent / "prc" / "PRC8" / "nwn" / "nwnprc" /
                   "trunk" / "include")
WIN_INCLUDE = "D:/NWN Repos/PRC8/nwn/nwnprc/trunk/include"
WIN_INCLUDE_BS = WIN_INCLUDE.replace("/", "\\")


def patch_config(cfg: Path, include: str) -> bool:
    try:
        txt = cfg.read_text(errors="replace")
    except OSError:
        return False
    new = txt.replace(WIN_INCLUDE, include).replace(WIN_INCLUDE_BS, include)
    if new != txt:
        cfg.write_text(new)
        return True
    return False


def tail(text: str, n: int = 2000) -> str:
    return text[-n:] if len(text) > n else text


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", default=str(DEFAULT_MANIFEST))
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--include", default=str(DEFAULT_INCLUDE))
    ap.add_argument("--only", action="append", default=[])
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--timeout", type=int, default=900)
    args = ap.parse_args()

    manifest = json.loads(Path(args.manifest).read_text())
    root = Path(manifest["corpus_root"])
    include = str(Path(args.include).resolve())
    out_path = Path(args.out)
    report = {"built": [], "patched_configs": [], "failed": []}
    if out_path.exists():
        try:
            report = json.loads(out_path.read_text())
        except Exception:
            pass

    ran = 0
    for p in manifest["projects"]:
        if not p.get("buildable"):
            continue
        if args.only and p["name"] not in args.only:
            continue
        if args.limit and ran >= args.limit:
            break
        proj = root / p["name"]
        cfg = proj / "nasher.cfg"
        if patch_config(cfg, include):
            if p["name"] not in report["patched_configs"]:
                report["patched_configs"].append(p["name"])
            print(f"[patch] {p['name']}/nasher.cfg include -> {include}")
            out_path.write_text(json.dumps(report, indent=2) + "\n")
        for t in p.get("mod_targets", []):
            tname = t.get("name") or "default"
            tfile = t.get("file") or ""
            key = f"{p['name']}::{tname}"
            # skip if already successfully built and recorded
            done = any(e.get("key") == key and e.get("status") == "ok"
                       for e in report["built"])
            if done:
                print(f"[skip] {key} (already ok)")
                continue
            t0 = time.time()
            try:
                cp = subprocess.run(
                    ["nasher", "pack", tname, "-y",
                     "--overwritePackedFile:always"],
                    cwd=str(proj), capture_output=True, text=True,
                    timeout=args.timeout)
                rc = cp.returncode
                output = (cp.stdout or "") + (cp.stderr or "")
            except subprocess.TimeoutExpired as e:
                rc = -9
                output = f"TIMEOUT after {args.timeout}s"
            secs = round(time.time() - t0, 1)
            path = proj / tfile if tfile else None
            ok = rc == 0 and path is not None and path.is_file()
            entry = {
                "key": key, "project": p["name"], "target": tname,
                "file": tfile, "status": "ok" if ok else "failed",
                "seconds": secs, "rc": rc,
            }
            if ok:
                entry["path"] = str(path)
                entry["size_bytes"] = path.stat().st_size
                report["built"].append(entry)
                print(f"[ok] {key} -> {tfile} ({entry['size_bytes']} B, {secs}s)",
                      flush=True)
            else:
                entry["tail"] = tail(output)
                report["failed"].append(entry)
                print(f"[FAIL] {key} rc={rc} ({secs}s): {entry['tail'][-400:]}",
                      flush=True)
            out_path.write_text(json.dumps(report, indent=2) + "\n")
            ran += 1

    print(f"done: built={len(report['built'])} failed={len(report['failed'])} "
          f"patched={len(report['patched_configs'])}")
    return 0 if not report["failed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
