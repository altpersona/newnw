#!/usr/bin/env python3
"""Corpus feature audit (M0.6): scan source projects for EE/NUI/NWNX usage and
asset mix to feed the visuals track and M1/M2 scope.

Outputs reports/corpus-feature-audit.json and reports/corpus-feature-audit.md.
Usage: python3 tools/corpus/feature_audit.py
"""

import argparse
import json
import os
import re
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

PRUNE = {".git", ".nasher", "_original", "_removed", "node_modules"}
ASSET_EXTS = [".mdl", ".tga", ".dds", ".plt", ".wav", ".bmu", ".sef"]
PATTERNS = {
    "nui": re.compile(r"\bNui[A-Z]\w*|\bNUI_[A-Za-z0-9_]+"),
    "nwnx": re.compile(r"\bNWNX_[A-Za-z0-9_]+"),
    "visual_transform": re.compile(
        r"\b(Get|Set)ObjectVisualTransform\b"),
    "json_parse": re.compile(r"\b(JsonParse|JsonDump)\b"),
    "hash_string": re.compile(r"\bHashString\b"),
    "get_object_uuid": re.compile(r"\bGetObjectUUID\b"),
    "get_2da_string": re.compile(r"\bGet2DAString\b"),
}


def scan_project(project: Path) -> dict:
    nss_files = 0
    ncs_files = 0
    assets = {e[1:]: 0 for e in ASSET_EXTS}
    counts = {k: 0 for k in PATTERNS}
    nui_files = 0

    for root, dirs, files in os.walk(project):
        dirs[:] = [d for d in dirs if d not in PRUNE]
        for f in files:
            lf = f.lower()
            ext = os.path.splitext(lf)[1]
            akey = ext[1:]
            if akey in assets:
                assets[akey] += 1
            if ext == ".nss":
                nss_files += 1
            elif ext == ".ncs":
                ncs_files += 1
            if ext == ".nss":
                p = os.path.join(root, f)
                try:
                    if os.path.getsize(p) > 4_000_000:
                        continue
                    txt = open(p, encoding="utf-8", errors="replace").read()
                except OSError:
                    continue
                hit_any = False
                for k, rx in PATTERNS.items():
                    n = len(rx.findall(txt))
                    if n:
                        counts[k] += n
                        hit_any = True
                if hit_any and PATTERNS["nui"].search(txt):
                    nui_files += 1

    return {
        "nss_files": nss_files,
        "ncs_files": ncs_files,
        "assets": assets,
        "patterns": counts,
        "nui_files": nui_files,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--corpus", default=str(REPO.parent / "prc"))
    ap.add_argument("--manifest",
                    default=str(REPO / "reports" / "corpus-manifest.json"))
    ap.add_argument("--out-json",
                    default=str(REPO / "reports" / "corpus-feature-audit.json"))
    ap.add_argument("--out-md",
                    default=str(REPO / "reports" / "corpus-feature-audit.md"))
    args = ap.parse_args()

    corpus = Path(args.corpus)
    manifest = json.loads(Path(args.manifest).read_text())
    mstatus = {p["name"]: p for p in manifest["projects"]}

    projects = []
    for d in sorted(corpus.iterdir(), key=lambda p: p.name.lower()):
        if not d.is_dir() or d.name.startswith("."):
            continue
        info = scan_project(d)
        info["name"] = d.name
        mp = mstatus.get(d.name, {})
        info["status"] = mp.get("status", "?")
        info["mentions_cep"] = mp.get("mentions_cep", False)
        projects.append(info)

    totals = {
        "projects": len(projects),
        "nss_files": sum(p["nss_files"] for p in projects),
        "ncs_files": sum(p["ncs_files"] for p in projects),
        "assets": {k: sum(p["assets"][k] for p in projects)
                   for k in projects[0]["assets"]} if projects else {},
        "patterns": {k: sum(p["patterns"][k] for p in projects)
                     for k in PATTERNS},
    }
    Path(args.out_json).write_text(json.dumps(
        {"totals": totals, "projects": projects}, indent=2) + "\n")

    def top(pat):
        rows = [p for p in projects if p["patterns"][pat] > 0]
        rows.sort(key=lambda p: -p["patterns"][pat])
        return rows

    lines = ["# Corpus feature audit (M0.6) — 2026-12-26", ""]
    lines.append(f"- Projects scanned: {totals['projects']} "
                 f"({sum(1 for p in projects if p['status']=='built_mod')} built_mod, "
                 f"{sum(1 for p in projects if p['status']=='nasher_project')} nasher_project, "
                 f"{sum(1 for p in projects if p['status']=='source_only')} source_only, "
                 f"1 prc8-source; {sum(1 for p in projects if p['mentions_cep'])} CEP mentions)")
    lines.append(f"- Scripts: {totals['nss_files']} `.nss`, {totals['ncs_files']} `.ncs`")
    lines.append("- Assets under project trees: " + ", ".join(
        f"{k}={v}" for k, v in totals["assets"].items()))
    lines.append("")
    lines.append("## EE / NUI / NWNX usage (script scans)")
    for pat, label in [
        ("nui", "NUI users (Nui* / NUI_*)"),
        ("nwnx", "NWNX_* references"),
        ("visual_transform", "Get/SetObjectVisualTransform"),
        ("json_parse", "JsonParse/JsonDump"),
        ("hash_string", "HashString"),
        ("get_object_uuid", "GetObjectUUID"),
        ("get_2da_string", "Get2DAString"),
    ]:
        rows = top(pat)
        total = totals["patterns"][pat]
        sample = ", ".join(f"{p['name']}({p['patterns'][pat]})" for p in rows[:5])
        lines.append(f"- **{label}**: {total} occurrences in {len(rows)} projects"
                     + (f" — {sample}" if sample else ""))
    lines.append("")
    lines.append("## Project detail (non-zero feature/asset tallies)")
    lines.append("| project | status | nss | mdl | tga | dds | plt | wav | bmu | nui | nwnx | other EE |")
    lines.append("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|")
    for p in sorted(projects, key=lambda p: p["name"].lower()):
        other = ",".join(
            f"{k[0]}={p['patterns'][k]}" for k in
            ("visual_transform", "json_parse", "hash_string",
             "get_object_uuid", "get_2da_string")
            if p["patterns"][k])
        if not (p["patterns"]["nui"] or p["patterns"]["nwnx"] or other or
                p["assets"]["mdl"] or p["assets"]["tga"]):
            continue
        lines.append(
            f"| {p['name']} | {p['status']} | {p['nss_files']} | "
            f"{p['assets']['mdl']} | {p['assets']['tga']} | "
            f"{p['assets']['dds']} | {p['assets']['plt']} | "
            f"{p['assets']['wav']} | {p['assets']['bmu']} | "
            f"{p['patterns']['nui']} | {p['patterns']['nwnx']} | {other} |")
    Path(args.out_md).write_text("\n".join(lines) + "\n")

    print(f"projects={totals['projects']} nss={totals['nss_files']}")
    for pat in ("nui", "nwnx", "visual_transform", "json_parse",
                "hash_string", "get_object_uuid", "get_2da_string"):
        print(f"  {pat}: {totals['patterns'][pat]} in {len(top(pat))} projects")
    print(f"wrote {args.out_md} and {args.out_json}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
