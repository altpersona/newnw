# Resman stack specification

_Status: 2026-12-26, implemented in `src/newnw/layers.nim` (M0.2)._

The stack resolves resources from canonical files without converting them,
matching NWN:EE layer semantics. Each layer is a `ResContainer` plus a
content signature and source date.

## Layers (highest priority first)

| Priority | Kind | Source | Notes |
|---:|---|---|---|
| 900+idx | `development` | `<userdir>/development` | highest; loose files |
| 800+idx | `override` | `<userdir>/override`, extra `--dirs` | highest normal mod layer |
| 600+idx | `sysovr` | `<root>/ovr` (600), `<root>/lang/<lang>/data/ovr` (601) | language ovr beats root ovr |
| 500 | `module` | module `.mod`/`.nwm` archive | beats haks |
| 100+idx | `hak` | hak/erf files in listed order | later in list wins |
| 0 | `base` | root `data/*.key` + referenced bifs | nwn_base, _loc, nwn_retail, _loc |

- Within a layer, containers are stored low→high; later-loaded containers win
  (e.g. `prc8_craft2das.hak` at index 9 beats `prc8_2das.hak` at 0).
- Base layer key load mirrors `neverwinter.nim`'s `newDefaultResMan`: language
  key file shadows root key file, language bif shadows root bif.
- Order source: neverwinter.nim's EE default stack + engine conventions
  (module > hak, override > module, development highest). **Engine-verify
  checklist (M0 gate):** build a throwaway test module + hak + override with
  the same resref and have an OnModuleLoad script report which one loads;
  adjust `priorityFor` if the real engine differs.

## Layer identity

- `id`: `base:<root>`, `hak:<filename>`, `module:<filename>`,
  `sysovr:<dir>`, `override:<dir>`, `development:<dir>`.
- `signature`: 40-char hex SHA-1 content hash.
  - archive layers: SHA-1 of the archive file.
  - directory layers: SHA-1 over sorted `<name> <sha1(content)>` lines of
    resources known to resman (unknown extensions ignored; matches what
    `ResDir` indexes).
  - base layer: SHA-1 over loaded key files (`<name> <sha1>`) + all `.bif`
    files in `<root>/data` and `<root>/lang/<lang>/data`
    (`<name> <size> <mtime-unix>`). (Bif content not fully hashed; metadata
    change detects updates.)
- `sourceDate`: unix seconds of the newest file in the layer (0 if none).
- Signatures are path-independent and stable across runs; content, size or
  mtime changes change them. The later content DB uses them to detect
  staleness and drive re-import.

## CLI

```
newnw resman stats --root <dir> [--language en] [--userdir <dir>]
                   [--hak a.hak,b.hak] [--module mod.mod]
                   [--dirs extra-ovr-dir] [--erfs a.hak] [--no-sysovr]
```
Prints layers (priority, kind, signature prefix, source date, id) in query
order, then total + per-extension resource count.

## Verified 2026-12-26

- `data/base`: 99,857 resources / 25 types — same as `../nwn resman grep
  --all` (histogram identical).
- `data/base` + 10 PRC8 haks + `PRC8_Tester.mod` + local user override:
  126,289 resources; layer ordering and signatures shown as expected.
- Tests: later hak wins over earlier; override beats hak; user override
  shadows `data/base` `classes.2da`; signatures stable, content-sensitive,
  ignore non-resource files.
