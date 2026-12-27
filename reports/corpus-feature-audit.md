# Corpus feature audit (M0.6) — 2026-12-26

- Projects scanned: 77 (5 built_mod, 45 nasher_project, 26 source_only, 1 prc8-source; 57 CEP mentions)
- Scripts: 136435 `.nss`, 44608 `.ncs`
- Assets under project trees: mdl=60809, tga=26136, dds=6284, plt=3378, wav=2022, bmu=44, sef=0

## EE / NUI / NWNX usage (script scans)
- **NUI users (Nui* / NUI_*)**: 94672 occurrences in 50 projects — MMD_PRC8(4855), Amon_PRC8(4844), RATDOG(4839), RoT2_PRC8(4704), ATfH_PRC8(3978)
- **NWNX_* references**: 100767 occurrences in 55 projects — Shargast_PRC8(20350), LoT_PRC8(11608), Anphillia_PRC8(6395), PoA_PRC8(6340), PRC8(5679)
- **Get/SetObjectVisualTransform**: 186 occurrences in 52 projects — RATDOG(28), PRC8(24), Anphillia_PRC8(17), Aschbourne_PRC8(8), LoT_PRC8(7)
- **JsonParse/JsonDump**: 942 occurrences in 52 projects — RoT2_PRC8(65), Amon_PRC8(61), MMD_PRC8(60), RATDOG(56), ATfH_PRC8(43)
- **HashString**: 0 occurrences in 0 projects
- **GetObjectUUID**: 2389 occurrences in 50 projects — PRC8(81), RoT2_PRC8(78), RATDOG(71), LordOfTerror_PRC8(66), ATfH_PRC8(65)
- **Get2DAString**: 12656 occurrences in 63 projects — Aschbourne_PRC8(670), Amon_PRC8(578), Anphillia_PRC8(571), MMD_PRC8(566), Alangara_PRC8(562)

## Project detail (non-zero feature/asset tallies)
| project | status | nss | mdl | tga | dds | plt | wav | bmu | nui | nwnx | other EE |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| AHttD_PRC8 | nasher_project | 3352 | 308 | 258 | 44 | 16 | 0 | 0 | 0 | 0 |  |
| Aielund_PRC8 | nasher_project | 14029 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | g=333 |
| AL1_SoSEE_PRC8 | nasher_project | 908 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | v=4,g=9 |
| AL2_CToTEE_PRC8 | nasher_project | 1185 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | v=1,g=7 |
| Alangara_PRC8 | nasher_project | 2674 | 0 | 0 | 0 | 0 | 0 | 0 | 3247 | 10 | v=1,j=40,g=4,g=562 |
| Amon_PRC8 | source_only | 3410 | 0 | 0 | 0 | 0 | 0 | 0 | 4844 | 5489 | v=6,j=61,g=10,g=578 |
| Ancordia_PRC8 | nasher_project | 2127 | 0 | 0 | 0 | 0 | 0 | 5 | 0 | 5479 | j=1,g=44 |
| Anphillia_PRC8 | source_only | 1503 | 0 | 0 | 0 | 0 | 0 | 0 | 3202 | 6395 | v=17,j=36,g=4,g=571 |
| AOC_PRC8 | nasher_project | 1983 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | g=13 |
| Aschbourne_PRC8 | source_only | 1504 | 0 | 0 | 0 | 0 | 0 | 0 | 3247 | 5441 | v=8,j=41,g=4,g=670 |
| ATfH_PRC8 | nasher_project | 964 | 0 | 2 | 0 | 0 | 0 | 0 | 3978 | 10 | v=3,j=43,g=65,g=539 |
| AtG_PRC8 | nasher_project | 609 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| Battledale_PRC8 | source_only | 3029 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | g=18 |
| BeyondTheCage | nasher_project | 1884 | 42600 | 12408 | 2923 | 2335 | 113 | 0 | 3247 | 13 | v=1,j=40,g=4,g=559 |
| Bloodright_PRC8 | nasher_project | 1932 | 0 | 0 | 0 | 0 | 0 | 4 | 678 | 10 | v=2,j=3,g=61,g=28 |
| DItDotE_PRC8 | nasher_project | 1462 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| DotFC_PRC8 | nasher_project | 662 | 4 | 4 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| EN3_PRC8 | nasher_project | 968 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=36 |
| EN4_PRC8 | source_only | 1375 | 38 | 4 | 0 | 0 | 0 | 0 | 694 | 5479 | v=2,j=3,g=58,g=60 |
| EN5_PRC8 | nasher_project | 1060 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=43 |
| FaerunTimeline_PRC8 | built_mod | 462 | 0 | 0 | 0 | 0 | 0 | 0 | 709 | 10 | v=4,j=7,g=62,g=49 |
| Greyhawk_PRC8 | nasher_project | 3157 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 13 | v=2,j=3,g=61,g=154 |
| HAT_PRC8 | nasher_project | 1574 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=29 |
| HeroesStone_PRC8 | source_only | 3462 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 5416 | j=1,g=194 |
| HoS_PRC8 | built_mod | 2378 | 1395 | 280 | 2 | 0 | 20 | 0 | 0 | 0 | g=30 |
| HoW_PRC8 | nasher_project | 710 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| ISoA_PRC8 | nasher_project | 1099 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=33 |
| Lankhmar_PRC8 | source_only | 4118 | 571 | 4 | 0 | 313 | 0 | 16 | 0 | 0 |  |
| LoD_PRC8 | source_only | 1106 | 0 | 0 | 0 | 0 | 0 | 0 | 3247 | 3 | v=1,j=40,g=4,g=523 |
| LordOfTerror_PRC8 | nasher_project | 2750 | 1618 | 977 | 192 | 28 | 519 | 0 | 3907 | 11 | v=3,j=38,g=66,g=516 |
| LoT_PRC8 | source_only | 1418 | 0 | 0 | 0 | 0 | 0 | 0 | 3247 | 11608 | v=7,j=40,g=4,g=555 |
| Luremaster_PRC8 | nasher_project | 629 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=30 |
| MMD_PRC8 | source_only | 1355 | 5882 | 4869 | 319 | 4 | 0 | 0 | 4855 | 5479 | v=4,j=60,g=11,g=566 |
| MoM_PRC8 | nasher_project | 1013 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=29 |
| PGCC_PRC8 | source_only | 1055 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | g=44 |
| Pharoah_PRC8 | nasher_project | 952 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=50 |
| PoA_PRC8 | source_only | 3376 | 240 | 380 | 158 | 0 | 15 | 0 | 3254 | 6340 | v=3,j=41,g=9,g=559 |
| PotSC_PRC8 | nasher_project | 1664 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | g=15 |
| PRC8 | prc8-source | 5486 | 1759 | 3584 | 60 | 0 | 0 | 0 | 3570 | 5679 | v=24,j=7,g=81,g=129 |
| PWE_PRC8 | source_only | 3887 | 0 | 0 | 0 | 0 | 0 | 0 | 3247 | 5467 | v=1,j=41,g=4,g=545 |
| RATDOG | source_only | 2103 | 6310 | 3248 | 2465 | 682 | 1355 | 0 | 4839 | 5516 | v=28,j=56,g=71,g=548 |
| RDG_PRC8 | nasher_project | 532 | 0 | 2 | 0 | 0 | 0 | 0 | 3923 | 10 | v=3,j=38,g=65,g=524 |
| RoT2_PRC8 | nasher_project | 1645 | 0 | 2 | 0 | 0 | 0 | 0 | 4704 | 10 | v=3,j=65,g=78,g=541 |
| Rune_PRC8 | source_only | 2590 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | g=34 |
| Shargast_PRC8 | source_only | 4248 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 20350 | g=125 |
| SJVFX_PRC8 | nasher_project | 260 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=34 |
| SotSL_PRC8 | nasher_project | 483 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| Swordflight_PRC8 | nasher_project | 6967 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | g=5 |
| TalesOfArterra_PRC8 | nasher_project | 3409 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| TenTowns_PRC8 | nasher_project | 702 | 0 | 0 | 0 | 0 | 0 | 14 | 678 | 10 | v=2,j=3,g=61,g=29 |
| TFoD_PRC8 | nasher_project | 2128 | 0 | 0 | 0 | 0 | 0 | 2 | 678 | 10 | v=2,j=3,g=61,g=29 |
| TGoFP_PRC8 | nasher_project | 1093 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| TGToI_PRC8 | nasher_project | 633 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| TheHordeOrcs_PRC8 | source_only | 478 | 0 | 0 | 0 | 0 | 0 | 0 | 3257 | 360 | v=1,j=40,g=4,g=510 |
| TheHordeUndead_PRC8 | source_only | 475 | 0 | 0 | 0 | 0 | 0 | 0 | 3300 | 165 | v=1,j=40,g=4,g=511 |
| THSoT_PRC8 | nasher_project | 630 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| ToH_PRC8 | nasher_project | 972 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=30 |
| TorturedHearts_PRC8 | nasher_project | 3156 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=31 |
| TRoTC_PRC8 | nasher_project | 2654 | 0 | 0 | 0 | 0 | 0 | 3 | 678 | 10 | v=2,j=3,g=61,g=45 |
| TSoR_PRC8 | nasher_project | 878 | 66 | 89 | 119 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=29 |
| TSSoS_PRC8 | nasher_project | 2503 | 18 | 23 | 2 | 0 | 0 | 0 | 678 | 13 | v=2,j=3,g=61,g=122 |
| UW2_PRC8 | built_mod | 2513 | 0 | 0 | 0 | 0 | 0 | 0 | 3192 | 5488 | v=1,j=36,g=4,g=542 |
| Vethboro_PRC8 | built_mod | 762 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
| VotD_PRC8 | nasher_project | 951 | 0 | 2 | 0 | 0 | 0 | 0 | 3978 | 10 | v=3,j=43,g=65,g=539 |
| WoR_PRC8 | source_only | 1805 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 240 |  |
| WPM_PRC8 | nasher_project | 1089 | 0 | 0 | 0 | 0 | 0 | 0 | 678 | 10 | v=2,j=3,g=61,g=28 |
