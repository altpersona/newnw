# Asset census — data/base vs full EE (P0.4, 2026-12-26)

## data/base (nwnxee server-image set)

- 236 MB (not 209 MB as earlier noted), `data/nwn_base.key` + `pkg0–19.bif`,
  `lang/en`, `bin/linux-amd64`.
- 99,857 resources across 25 types (verified identical by
  `newnw resman stats --root data/base` and
  `../nwn/bin/nwn resman grep --all --root data/base`).
- Art present: 32,832 mdl, 28,231 tga, 6,737 dds, 13,118 wok, 1,565 plt,
  1,090 pwk, 249 dwk.
- **Missing types** (0 resources): audio `.bmu/.wav/.mp3/...`, movies `.bik`,
  VFX `.sef`, `.vis`, `.mdb`.
- Tool warnings `databuild.txt missing` / `nwn_retail.key missing` are
  expected for this server-image root; not a full NWN root.

## Full EE candidates on this machine

| Source | What it has | Status |
|---|---|---|
| `~/archive/gog-games/Neverwinter Nights Enhanced Edition/game` (6.2 GB, databuild `r1271`) | 75 data files incl. audio bifs: `music.bif`, `sounds.bif`, `en_voicesets.bif`, `en_xp1_sounds.bif`, `en_xp2_sounds.bif`, `os_sounds.bif`, `os_soundsets.bif`; langs de/en/es/fr/it/pl | **Resman load fails**: `keytable references non-existent id: 9443101 (tcm_udoor_12.mdl) in data/tileset_tcm02.bif` — bif header declares 5,917 variable resources, key indexes 5,917 (0-based out of range). Same failure in `../nwn` (neverwinter 2.1.1) and installed neverwinter 2.3.1. Archive data is stale/mixed — needs a consistent full EE data set (fresh GOG update or Steam 8193.37.17). |
| `~/.local/share/Neverwinter Nights/` (user dir) | hak 301 files / 51 GB (PRC8 + CEP), tlk 28 / 228 MB, nwsync 4.8 GB, development, override | audio sparse: 1 `.wav` (ambient) + 1 `.bmu` (music) |
| `~/Neverwinter Nights/` (old user dir) | hak 201 / 29 GB, tlk 27 / 213 MB | no loose audio |

## Conclusions

1. `data/base` is sufficient for M0–M3 (data/scripts/2DA/TLK/GFF) but has **no
   audio, movies, SEF/VIS/MDB** — V0/V1 asset work needs a usable full EE data
   set.
2. PRC8 fixture dependencies are covered by the local user dir (see
   `reports/prc8-artifacts.json`, 11/11 present, 787.5 MB hash-recorded).
3. Action: obtain/refresh a consistent full EE install data tree (Steam
   8193.37.17 or repaired GOG) before V0 starts. This replaces the old
   "check before M4" assumption.
