#!/usr/bin/env python3
"""Build the oracle combat-probe fixture files and its temp module.

Usage: combat_probe_build.py <prc_tester_extracted_dir> <fixtures_dir>
                             <out_mod_dir> <out_mod_path>

Reads seed GFF schemas from the extracted PRC8_Tester module (UTC/UTI field
layout, limbo001 area files, module.ifo template), writes the fixture binary
files into <fixtures_dir> (utc/uti/git, compiling the .nss scripts to .ncs),
then builds a minimal oracle module directory and packs it to <out_mod_path>.
"""
import copy
import json
import os
import subprocess
import sys

NWN = os.environ.get(
    "NWN_BIN",
    os.path.expanduser("~/projects/projects/nwn/bin/nwn"))
SRC, FIX, MODDIR, OUT = sys.argv[1:5]

# Creature sheet (controlled): Fighter 5, STR 20 (+5), DEX/CON/INT/WIS/CHA 10,
# Human (race 6), short sword (base item 0, 1d6+5, 19-20/x2). Normal hits deal
# 6..11 and confirmed crits deal 12..22 (disjoint, so crits are observable).
# Duelists have 5000 HP; the kill-pair target has 12 HP.
STR = 20
CLASS_FIGHTER = 4
LEVEL = 5
FEATS = [3, 4, 2, 32, 45, 46]  # armor light/med/heavy, shield, martial, simple
DUELIST_HP = 5000
TARGET_HP = 12
KILL_XP = 150
PAIRS = 8


def nwn_gff_to_json(path):
    r = subprocess.run([NWN, "gff", "-i", path, "-k", "json"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("gff json failed: " + r.stderr)
    return json.loads(r.stdout)


def nwn_json_to_gff(js, path):
    r = subprocess.run([NWN, "gff", "-l", "json", "-k", "gff", "-o", path],
                       input=json.dumps(js), capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("gff write failed: " + r.stderr)


guard = nwn_gff_to_json(os.path.join(SRC, "blkhat_guard001.utc"))
sword = nwn_gff_to_json(os.path.join(SRC, "mbastardsword.uti"))
area_git = nwn_gff_to_json(os.path.join(SRC, "area001.git"))
limbo_git = nwn_gff_to_json(os.path.join(SRC, "limbo001.git"))
mod_ifo = nwn_gff_to_json(os.path.join(SRC, "module.ifo"))

exemplar = area_git["Creature List"]["value"][0]
exemplar_keys = set(exemplar.keys()) - {
    "__struct_id", "XPosition", "YPosition", "ZPosition",
    "XOrientation", "YOrientation"}


def make_utc(resref, tag, hp, display_name):
    u = copy.deepcopy(guard)
    u["TemplateResRef"] = {"type": "resref", "value": resref}
    u["Tag"] = {"type": "cexostring", "value": tag}
    u["LocalizedName"] = {"type": "cexolocstring", "value": {"0": display_name}}
    u["FirstName"] = {"type": "cexolocstring", "value": {"0": display_name}}
    for ab, v in (("Str", STR), ("Dex", 10), ("Con", 10), ("Int", 10),
                  ("Wis", 10), ("Cha", 10)):
        u[ab] = {"type": "byte", "value": v}
    u["Race"] = {"type": "byte", "value": 6}
    u["Gender"] = {"type": "byte", "value": 0}
    u["HitPoints"] = {"type": "short", "value": hp}
    u["CurrentHitPoints"] = {"type": "short", "value": hp}
    if "MaxHitPoints" in u:
        u["MaxHitPoints"] = {"type": "short", "value": hp}
    u["ClassList"] = {"type": "list", "value": [
        {"__struct_id": 2,
         "Class": {"type": "int", "value": CLASS_FIGHTER},
         "ClassLevel": {"type": "short", "value": LEVEL}}]}
    u["FeatList"] = {"type": "list", "value": [
        {"__struct_id": 1, "Feat": {"type": "word", "value": f}} for f in FEATS]}
    u["SkillList"] = {"type": "list", "value": []}
    u["Equip_ItemList"] = {"type": "list", "value": [
        {"__struct_id": 16,
         "EquippedRes": {"type": "resref", "value": "nw_cp_sword"}}]}
    u["ItemList"] = {"type": "list", "value": []}
    u["ScriptAttacked"] = {"type": "resref", "value": "nw_cp_attacked"}
    u["ScriptDamaged"] = {"type": "resref", "value": "nw_cp_damaged"}
    u["ScriptDeath"] = {"type": "resref", "value": "nw_cp_death"}
    for sc in ("ScriptHeartbeat", "ScriptSpawn", "ScriptUserDefine",
               "ScriptRested", "ScriptOnNotice", "ScriptSpellAt",
               "ScriptPerception"):
        if sc in u:
            u[sc] = {"type": "resref", "value": ""}
    u["Conversation"] = {"type": "resref", "value": ""}
    u["FactionID"] = {"type": "word", "value": 2}
    u["Plot"] = {"type": "byte", "value": 0}
    u["Disarmable"] = {"type": "byte", "value": 0}
    u["Lootable"] = {"type": "byte", "value": 0}
    u["BodyBag"] = {"type": "byte", "value": 0}
    u["IsImmortal"] = {"type": "byte", "value": 0}
    return u


def utc_to_inst(u, tag, x, y):
    inst = {"__struct_id": 4}
    for k in exemplar_keys:
        if k in u:
            inst[k] = copy.deepcopy(u[k])
    inst["Tag"] = {"type": "cexostring", "value": tag}
    inst["XPosition"] = {"type": "float", "value": x}
    inst["YPosition"] = {"type": "float", "value": y}
    inst["ZPosition"] = {"type": "float", "value": 0.0}
    inst["XOrientation"] = {"type": "float", "value": 1.0}
    inst["YOrientation"] = {"type": "float", "value": 0.0}
    return inst


duelist = make_utc("nw_cp_duelist", "nw_cp_duelist", DUELIST_HP,
                   "Probe Duelist")
target = make_utc("nw_cp_target", "nw_cp_target", TARGET_HP, "Probe Target")

creatures = []
for i in range(PAIRS):
    x = 10.0 + i * 3.0
    creatures.append(utc_to_inst(duelist, "nwcp_a%d" % i, x, 10.0))
    creatures.append(utc_to_inst(duelist, "nwcp_d%d" % i, x + 1.0, 10.0))
creatures.append(utc_to_inst(duelist, "nwcp_ka", 20.0, 20.0))
creatures.append(utc_to_inst(target, "nwcp_kd", 21.0, 20.0))

git = copy.deepcopy(limbo_git)
for k in ("Door List", "Encounter List", "Placeable List", "StoreList",
          "TriggerList", "WaypointList"):
    if k in git:
        git[k] = {"type": "list", "value": []}
git["Creature List"] = {"type": "list", "value": creatures}

sw = copy.deepcopy(sword)
sw["TemplateResRef"] = {"type": "resref", "value": "nw_cp_sword"}
sw["Tag"] = {"type": "cexostring", "value": "nw_cp_sword"}
sw["LocalizedName"] = {"type": "cexolocstring",
                       "value": {"0": "Probe Short Sword"}}
sw["BaseItem"] = {"type": "int", "value": 0}
sw["PropertiesList"] = {"type": "list", "value": []}
sw["Description"] = {"type": "cexolocstring", "value": {}}
if "DescIdentified" in sw:
    sw["DescIdentified"] = {"type": "cexolocstring", "value": {}}

# Fixture binaries shared with the newnw-side test.
os.makedirs(FIX, exist_ok=True)
nwn_json_to_gff(duelist, os.path.join(FIX, "nw_cp_duelist.utc"))
nwn_json_to_gff(target, os.path.join(FIX, "nw_cp_target.utc"))
nwn_json_to_gff(sw, os.path.join(FIX, "nw_cp_sword.uti"))
nwn_json_to_gff(git, os.path.join(FIX, "nw_cp.git"))
for name in ("nw_cp_main", "nw_cp_attacked", "nw_cp_damaged", "nw_cp_death"):
    r = subprocess.run([NWN, "script", "comp",
                        "-o", os.path.join(FIX, name + ".ncs"),
                        os.path.join(FIX, name + ".nss")],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("compile failed for %s:\n%s\n%s" %
                         (name, r.stdout, r.stderr))

# Oracle module: minimal module.ifo, limbo001 area files (valid tileset),
# our creature GIT, templates, scripts.
ifo = copy.deepcopy(mod_ifo)
ifo["Mod_Name"] = {"type": "cexolocstring", "value": {"0": "newnw combat probe"}}
ifo["Mod_Tag"] = {"type": "cexostring", "value": "NWCP"}
ifo["Mod_Area_list"]["value"][:] = [
    a for a in ifo["Mod_Area_list"]["value"]
    if a["Area_Name"]["value"] == "limbo001"]
ifo["Mod_Entry_Area"] = {"type": "resref", "value": "limbo001"}
ifo["Mod_Entry_X"] = {"type": "float", "value": 20.0}
ifo["Mod_Entry_Y"] = {"type": "float", "value": 10.0}
ifo["Mod_Entry_Z"] = {"type": "float", "value": 0.0}
ifo["Mod_Entry_Dir_X"] = {"type": "float", "value": 1.0}
ifo["Mod_Entry_Dir_Y"] = {"type": "float", "value": 0.0}
ifo["Mod_OnModLoad"] = {"type": "resref", "value": "nw_cp_main"}
ifo["Mod_HakList"] = {"type": "list", "value": []}
ifo["Mod_CustomTlk"] = {"type": "cexostring", "value": ""}
ifo["Mod_GVar_List"] = {"type": "list", "value": []}
ifo["Mod_StartMovie"] = {"type": "resref", "value": ""}
ifo["Mod_DefaultBic"] = {"type": "resref", "value": ""}
for k in list(ifo.keys()):
    if k.startswith("Mod_On") and k != "Mod_OnModLoad":
        ifo[k] = {"type": "resref", "value": ""}
ifo["VarTable"] = {"type": "list", "value": []}

os.makedirs(MODDIR, exist_ok=True)
nwn_json_to_gff(ifo, os.path.join(MODDIR, "module.ifo"))
nwn_json_to_gff(git, os.path.join(MODDIR, "limbo001.git"))
for f in ("nw_cp_duelist.utc", "nw_cp_target.utc", "nw_cp_sword.uti"):
    with open(os.path.join(FIX, f), "rb") as fi, \
            open(os.path.join(MODDIR, f), "wb") as fo:
        fo.write(fi.read())
for name in ("nw_cp_main", "nw_cp_attacked", "nw_cp_damaged", "nw_cp_death"):
    with open(os.path.join(FIX, name + ".ncs"), "rb") as fi, \
            open(os.path.join(MODDIR, name + ".ncs"), "wb") as fo:
        fo.write(fi.read())
for f in ("limbo001.are", "limbo001.gic"):
    with open(os.path.join(SRC, f), "rb") as fi, \
            open(os.path.join(MODDIR, f), "wb") as fo:
        fo.write(fi.read())

r = subprocess.run([NWN, "erf", "-c", "-f", OUT, "-e", "MOD", "."],
                   cwd=MODDIR, capture_output=True, text=True)
if r.returncode != 0:
    raise SystemExit("pack failed: " + r.stderr)
print("wrote", OUT, os.path.getsize(OUT), "bytes")
