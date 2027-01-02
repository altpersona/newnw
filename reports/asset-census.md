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

## Resolution — full-EE data set found (2027-01-02, segment #77)

The census missed that the owned install carries the media as **loose
dirs** under `data/`, which the resman layer stack does not index by
default. No new download is needed.

**The consistent full EE data set is the owned Beamdog Library install:**
`/home/default/Beamdog Library/00785` (build-date 2019-12-19, 8193.37
family — matches the protocol target 8193.37.17; the P0.6 reference
Steam client r1284 was the same family).

- Key/bif pairs fully consistent: `nwn_base.key` 74,768 entries +
  `nwn_base_loc.key` 11,453 — every key entry resolves against its
  bif's variable table (raw-parsed and checked per bif; music.bif
  16/16, sounds.bif 1,343/1,343). The GOG archive's off-by-one
  failure mode is absent.
- `newnw resman stats --root <root>` loads clean: 86,220 resources.
  With the media dirs added (`--dirs data/amb,data/mus,data/mov,
  data/prt,data/lcv,data/dmv`): 86,502, no errors.
- Loose media (not key-indexed, classic client reads them as dirs):
  `data/amb` 114 wav ambience; `data/mus` 96 bmu + 2 wav music;
  `data/mov` 20 wbm movies; `data/dmv`/`data/lcv` 40 bic (EE videos);
  `data/prt` 20 tga portraits; plus `nwm` 16 campaign modules, `mod` 5,
  `hk` 3, `tlk`, `txpk` 14 erf, `scr`.
- Usability spot-check (scratch probe, 2027-01-02): `ambientsound.2da`
  112/112 resource refs resolve; `ambientmusic.2da` 116/118 — the two
  gaps (`mus_sbat_wcchase`, `mus_sbat_wcbattle`, both >16-char
  EE-era resrefs) are genuinely absent from this install; battle music
  otherwise resolves through the key-indexed wav fallback (music.bif
  holds 16 mus_sbat_* wav, not bmu).
- SEF/VIS/MDB: absent from every local source (0 hits). They are
  EE-native formats from later patches; classic-parity V0/V1 does not
  need them.

**V0 wiring note:** build the resman root as
`--root <Beamdog root> --dirs data/amb,data/mus,data/mov,data/prt` (+
`data/lcv,data/dmv` if EE videos matter). The key/bif base layer and
lang layer load from the root automatically
(`src/newnw/layers.nim`).

**GOG archive** (`~/archive/gog-games/…`): superseded, stays broken
(stale/mixed r1271 packaging; resman fails on tileset_tcm02.bif).
No repair planned.
