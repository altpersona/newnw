#!/usr/bin/env python3
"""Import every built corpus module into a shared content DB (M0.6).

Reads reports/corpus-build.json and reports/corpus-manifest.json, builds the
list of all module files (every built target + any older built .mod not
covered by the build report), runs
`newnw import --root data/base --module <file> --db <db>` per module, parses
the report line, and writes reports/corpus-import.json (resumable).

Usage: python3 tools/corpus/import_corpus.py [--db data/db/corpus.sqlite]
                                             [--only NAME ...] [--limit N]
"""

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
MSG = re.compile(r"import: layers total=(\d+) imported=(\d+) skipped=(\d+)")
COUNTS = re.compile(
    r"resources=(\d+) gff_objects=(\d+) twoda_sheets=(\d+) "
    r"twoda_cells=(\d+) tlk_strings=(\d+) errors=(\d+)")


def collect_modules(build: dict, manifest: dict):
    """All module files: every ok built target, plus pre-existing .mod files
    for projects not covered by a built target. Deduped by basename (layer_key
    is module:<basename>); preferred = built target."""
    corpus_root = Path(manifest["corpus_root"])
    by_name = {}
    order = []

    def add(proj, path: Path, source):
        if not path.is_file():
            return
        name = path.name
        if name in by_name:
            if by_name[name]["source"] != "built" and source == "built":
                by_name[name].update(project=proj, path=str(path),
                                     source=source)
            return
        by_name[name] = {"project": proj, "name": name,
                         "path": str(path), "source": source}
        order.append(name)

    built_projects = set()
    for e in build.get("built", []):
        if e.get("status") == "ok":
            built_projects.add(e["project"])
            add(e["project"], Path(e["path"]), "built")
    for p in manifest["projects"]:
        if p.get("status") == "prc8-source":
            continue
        if p["name"] in built_projects:
            continue  # canonical module(s) are the freshly built targets
        for mf in p.get("mod_files", []):
            add(p["name"], corpus_root / p["name"] / mf, "manifest")
    return [by_name[n] for n in order]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", default=str(REPO / "reports/corpus-build.json"))
    ap.add_argument("--manifest",
                    default=str(REPO / "reports/corpus-manifest.json"))
    ap.add_argument("--root", default="data/base")
    ap.add_argument("--db", default="data/db/corpus.sqlite")
    ap.add_argument("--bin", default=str(REPO / "bin/newnw"))
    ap.add_argument("--out", default=str(REPO / "reports/corpus-import.json"))
    ap.add_argument("--only", action="append", default=[])
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()

    build = json.loads(Path(args.build).read_text()) \
        if Path(args.build).exists() else {"built": []}
    manifest = json.loads(Path(args.manifest).read_text())
    modules = collect_modules(build, manifest)

    out_path = Path(args.out)
    report = {"results": [], "db": args.db}
    if out_path.exists():
        try:
            report = json.loads(out_path.read_text())
        except Exception:
            pass
    # Resume: match by module path/name. Drop old-schema entries keyed only by
    # project.
    report["results"] = [r for r in report.get("results", [])
                         if "module" in r]
    done = {r["module"] for r in report["results"]
            if r.get("status") == "ok"}

    items = [m for m in modules if not args.only or m["project"] in args.only]
    items.sort(key=lambda m: (m["project"].lower(), m["name"].lower()))
    ran = 0
    for m in items:
        if args.limit and ran >= args.limit:
            break
        if m["path"] in done:
            continue
        t0 = time.time()
        cp = subprocess.run(
            [args.bin, "import", "--root", args.root, "--db", args.db,
             "--module", m["path"]],
            cwd=str(REPO), capture_output=True, text=True, timeout=1800)
        out = (cp.stdout or "") + (cp.stderr or "")
        mo = MSG.search(out)
        c = COUNTS.search(out)
        entry = {
            "project": m["project"], "module": m["path"],
            "name": m["name"], "rc": cp.returncode,
            "seconds": round(time.time() - t0, 1),
            "status": "ok" if (cp.returncode == 0 and mo and c) else "failed",
        }
        if mo:
            entry.update(layers_total=int(mo.group(1)),
                         layers_imported=int(mo.group(2)),
                         layers_skipped=int(mo.group(3)))
        if c:
            entry.update(resources=int(c.group(1)),
                         gff_objects=int(c.group(2)),
                         twoda_sheets=int(c.group(3)),
                         twoda_cells=int(c.group(4)),
                         tlk_strings=int(c.group(5)),
                         errors=int(c.group(6)))
        if entry["status"] != "ok":
            entry["tail"] = out[-1500:]
        report["results"] = [r for r in report["results"]
                             if r.get("module") != m["path"]] + [entry]
        out_path.write_text(json.dumps(report, indent=2) + "\n")
        print(f"[{entry['status']}] {m['project']} / {m['name']}: "
              f"{entry.get('resources', '?')} res, "
              f"{entry.get('gff_objects', '?')} gff, "
              f"{entry.get('errors', '?')} err, {entry['seconds']}s",
              flush=True)
        ran += 1

    ok = sum(1 for r in report["results"] if r.get("status") == "ok")
    bad = sum(1 for r in report["results"] if r.get("status") != "ok")
    print(f"done: ok={ok} failed={bad} total_modules={len(items)}")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
