#!/usr/bin/env python3
"""Corpus manifest for ../prc module projects (P0.2).

Scans top-level directories under the corpus root and records what each one is
(size, nasher config, built .mod files, haks, README/CEP hints, license).
Updates reports/corpus-manifest.json. Usage:

    python3 tools/corpus/manifest.py [--corpus ../prc] [--out reports/corpus-manifest.json]
"""

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
WINPATH = re.compile(r"(?<![A-Za-z0-9])[A-Za-z]:[\\/](?!/)")
CEP_HINT = re.compile(r"\bCEP\b|CEP[0-9]|cep[0-9]", re.IGNORECASE)


def parse_targets(cfg_path: Path):
    """Parse [target] blocks: returns list of {name, file}."""
    targets = []
    cur = None
    try:
        lines = cfg_path.read_text(errors="replace").splitlines()
    except OSError:
        return targets
    for line in lines:
        s = line.strip()
        if s.lower() == "[target]":
            if cur: targets.append(cur)
            cur = {}
            continue
        if cur is not None and "=" in s and not s.startswith((";", "#")):
            k, v = s.split("=", 1)
            k = k.strip().lower()
            v = v.strip().strip('"')
            if k in ("name", "file"):
                cur[k] = v
    if cur: targets.append(cur)
    return targets


def dir_size_bytes(path: Path) -> int:
    try:
        out = subprocess.check_output(
            ["du", "-sb", str(path)], stderr=subprocess.DEVNULL
        )
        return int(out.split()[0])
    except Exception:
        total = 0
        for root, dirs, files in os.walk(path):
            dirs[:] = [d for d in dirs if d != ".git"]
            for f in files:
                try:
                    total += (Path(root) / f).stat().st_size
                except OSError:
                    pass
        return total


def scan_project(project: Path) -> dict:
    nasher_cfgs = []
    windows_paths = []
    mod_targets = []
    mod_files = []
    hak_files = 0
    readme = None
    mentions_cep = False
    has_license = False
    has_src = (project / "src").is_dir()

    for root, dirs, files in os.walk(project):
        rel_root = Path(root).relative_to(project)
        depth = len(rel_root.parts)
        # prune deep trees like _original / .git once past depth 3
        if depth >= 3:
            dirs[:] = []
        dirs[:] = [d for d in dirs if d not in (".git", "node_modules")]

        for f in files:
            lf = f.lower()
            p = Path(root) / f
            rel = str(p.relative_to(project))
            if lf == "nasher.cfg":
                nasher_cfgs.append(rel)
                try:
                    text = p.read_text(errors="replace")
                    if WINPATH.search(text):
                        windows_paths.append(rel)
                except OSError:
                    pass
                if str(rel) == "nasher.cfg":
                    for t in parse_targets(p):
                        if t.get("file", "").lower().endswith(".mod"):
                            mod_targets.append(t)
            elif lf.endswith(".mod"):
                mod_files.append(rel)
            elif lf.endswith(".hak"):
                hak_files += 1
            elif readme is None and lf.startswith("readme"):
                readme = rel
                try:
                    txt = p.read_text(errors="replace")
                    mentions_cep = bool(CEP_HINT.search(txt))
                except OSError:
                    pass
            if depth == 0 and lf.startswith("license"):
                has_license = True

    if project.name == "PRC8":
        status = "prc8-source"
    elif mod_files:
        status = "built_mod"
    elif nasher_cfgs:
        status = "nasher_project"
    else:
        status = "source_only"

    return {
        "name": project.name,
        "size_bytes": dir_size_bytes(project),
        "status": status,
        "has_src": has_src,
        "nasher_cfgs": nasher_cfgs,
        "mod_targets": mod_targets,
        "buildable": bool(nasher_cfgs) and has_src and bool(mod_targets),
        "windows_include_paths": bool(windows_paths),
        "windows_cfgs": windows_paths,
        "mod_files": mod_files,
        "hak_files": hak_files,
        "readme": readme,
        "mentions_cep": mentions_cep,
        "has_license": has_license,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--corpus", default=str(REPO.parent / "prc"))
    ap.add_argument("--out", default=str(REPO / "reports" / "corpus-manifest.json"))
    args = ap.parse_args()

    corpus = Path(args.corpus).resolve()
    if not corpus.is_dir():
        print(f"corpus root not found: {corpus}", file=sys.stderr)
        return 2

    projects = []
    for d in sorted(corpus.iterdir(), key=lambda p: p.name.lower()):
        if d.is_dir() and not d.name.startswith("."):
            projects.append(scan_project(d))

    manifest = {
        "corpus_root": str(corpus),
        "generated_by": "tools/corpus/manifest.py",
        "project_count": len(projects),
        "projects": projects,
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(manifest, indent=2) + "\n")

    counts = {}
    for p in projects:
        counts[p["status"]] = counts.get(p["status"], 0) + 1
    print(f"projects: {len(projects)}")
    for k in sorted(counts):
        print(f"  {k}: {counts[k]}")
    print(f"buildable (src + mod target): {sum(1 for p in projects if p['buildable'])}")
    print(f"windows_include_paths: {sum(1 for p in projects if p['windows_include_paths'])}")
    print(f"mentions_cep: {sum(1 for p in projects if p['mentions_cep'])}")
    print(f"wrote {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
