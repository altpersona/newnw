## M3.5 WP5 tests: GameObjUpdate command stream (0x50/0x05/0x01) against
## captured stock 8193.37.17 frames and the documented layouts.

import std/[unittest, strutils]
import newnw/legacy_msg
import newnw/legacy_objupdate

proc fromHex(s: string): string =
  var i = 0
  while i + 1 < s.len:
    result.add(char(parseHexInt(s[i .. i + 1])))
    i += 2

# Stock server frames captured 2026-12-29 against PRC8_Tester.
const
  capPlayerUpdate = "5005011800000049ffffffff01000d0014000000d70000008b"
  capSelfUpdate = "5005013a0000005505ffffffff07000000e81c20030013a80000803f" &
                  "000000000049ffffffff0020010000008c0700800000000044058c" &
                  "070080830d"
  capFlag8000 = ["5005011100000055052102008000800000db",
                 "5005011100000055051d02008000800000db"]
  ## Stock server frame captured 2026-12-30 (area load): the own PC's hit
  ## points and party status. Its body bytes as captured, with the bit buffer
  ## cut down to this command's seven flags.
  capSelfHitPointsParty = "500501190000005505ffffffff004400000b000c0000000b005e00"
  ## Stock server frame captured 2026-12-29 (enter area): the own PC's
  ## create and full appearance, whose inventory list ends in a slot add.
  capSelfAppearance = "500501dd0100004105ffffffff00009042000000410000a04000000000000080" &
    "3f00000000010000000000000000005005ffffffffffff0400000044656c6c05" &
    "00000044617669730600000001000e0000000000000000000000130100010001" &
    "0001000100010001000100000001000100010001000100000000000100010000" &
    "00d800ffffffff0006440000007f02000000440000007f01000000440000007f" &
    "20000000440000007f10000000440000007f4000000041730700800200000010" &
    "0000000600060010001000040004001100320000000100010001000100010000" &
    "0000000100010000000b0f0b03020bffffffffffffffffffffffffffffffffff" &
    "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff" &
    "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff" &
    "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff" &
    "ff00000000000000000000663200000100000001000000000000000000000000" &
    "00ff00000000000000005505ffffffff67390000201c2003d21200ffff706f5f" &
    "68755f6d5f31395f00000000000000803f0100000000ffff0000000000a0f044" &
    "00a070450006000000000000000000000f0032000100010000007f0000936301" &
    "1c"
  ## Stock server frames captured 2026-12-29, cut after the player update
  ## with the bit buffer cut down to the flags before that point. The first
  ## is the own PC's first full update; the second its automap, visibility
  ## list and abilities.
  capFirstPlayerUpdate = "5005014e0100005505ffffffff004400000b000c0000000b0049ffffffffffd50d" &
    "0014000000d8000000ff59d25f00080000ffffffffffffffffffffffff00000000" &
    "000000000000000000000000000000000000000000000000000000000000000000" &
    "000000000000000000000000000000000000000000000000000000000000000000" &
    "3a00410300410400412000412d00412e0041c20041020141250141410441ed0841" &
    "a40941440b41520b41670b41280c41570d41fc0f41ff0f418b10414b1441dd1e41" &
    "de1e41df1e41e11e41e21e41e31e41e41e41e51e41e61e41e81e41e91e41ea1e41" &
    "ed1e41ee1e41ef1e41f31e41f41e41f51e41f71e41f91e41fa1e41fb1e41fc1e41" &
    "021f41031f41041f41071f41081f41091f410a1f410b1f410d1f411c00416f0042" &
    "470c42480c426b0c4221010700250101a40964520b64fc0f64ff0f648b10644b14" &
    "640000007e00"
  capAutoMapSightStats = "5005013e00000049ffffffff002a04000000060007000601070100000000040000" &
    "00ffffffff1d020080210200808c070080121109080808121109080808c7ed94"
  ## The second frame as captured: the same player update followed by a
  ## creature update whose flag 0x8 carries one looping visual effect.
  capAutoMapWhole = "500501d500000049ffffffff002a04000000060007000601070100000000040000" &
    "00ffffffff1d020080210200808c07008012110908080812110908080855058c07" &
    "008008000000010041b600010000000000000001000000000000000000803f0000" &
    "0000000000000000803f00000000000000000000803f0000000000000000000000" &
    "000000000000000000000000000000000000000000000000000000000000000000" &
    "000000000000000000000000000000000000000000000000000000000000000000" &
    "0000000000803f0000000000000000e7ed94"
  ## A live frame (caplive_62, 2026-12-31): an area-transition door's
  ## create body — state, empty transform, localized name by strRef,
  ## faction mismatch, the +0xd8 word, three object bools, the
  ## transition bool — followed by a door update (flags 0xFFFFFFF7,
  ## wholesale-filled header) whose body decodes position, facing, the
  ## transform, entries, portrait, the +0x24c block, resref lists, the
  ## animation head, the transition bool, the 0x80000 strRef dword and
  ## the movement bool; the writer's door walk then ends (5c7e01
  ## returns for non-creatures). The rest of the message is 21 destroy
  ## commands (type 6 and 9 objects torn down by the transition); six
  ## trailing bit-buffer bits stay unexplained.
  capLiveDoor = "500501f80000005505ffffffff01000000480dc012d212410a18020080f30000000000000000000000e51400001600550a18020080f7fffffffc057017d51538000000000000000000002e02000080bf000080bf000080bfffffffff0f000000000000000000000000000000000000000000803f1600e514000044063402008044062a02008044062b02008044062902008044062c02008044062502008044063302008044062802008044062602008044063202008044062d02008044062702008044063102008044062e02008044062f02008044063002008044063502008044062402008044091b02008044091a0200804409190200807e8e3c78000000"
  ## Bait-run enter frame (2026-12-31): Mr Ethereal's create + appearance
  ## + full update with the class 20 (commoner) sheet; decodes whole.
  capCast1Enter = "500501570200005505ffffffff004400000b000c0000000b0049ffffffffffd50d0014000000d7000000ff59d25f00080000ffffffffffffffffffffffff000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003a00410300410400412000412d00412e0041c20041020141250141410441ed0841a40941440b41520b41670b41280c41570d41fc0f41ff0f418b10414b1441dd1e41de1e41df1e41e11e41e21e41e31e41e41e41e51e41e61e41e81e41e91e41ea1e41ed1e41ee1e41ef1e41f31e41f41e41f51e41f71e41f91e41fa1e41fb1e41fc1e41021f41031f41041f41071f41081f41091f410a1f410b1f410d1f411c00416f0042470c42480c426b0c4221010700250101a40964520b64fc0f64ff0f648b10644b14640000004751020201cd070080ff01000301d2070080ff01004105210200809d889742f1364a410000a040000000000000803f0000000000000000000000000000500521020080ffff0b0000004d7220457468657265616c00000000dd00000000000000000000000000000000001300000000000000000000000000000000000000000000000000000000000000000000000000007600ffffffff0005440000007f02000000440000007f01000000440000007f20000000440000007f10000000440000007f4000000055052102008067390000981def04d2120081000000803f0000000000ffff0000000000c0da4400c05a45000600000000000000000000320032000114010000007f00009e130001"
  ## Bait-run frame (2026-12-31): a standalone `A` item create (base 199)
  ## followed by its `U` with the complement-style header 0xFFFFFFF3.
  capCast3Item = "500501ea010000410635020080c70000000b000b000b000000000000000000000d000000526f64206f66204368616e67655ede0000010000000000000000000000020f0015050a00000f00d0000a000003ff0303000000000000550635020080f3ffffff7b1bf601d212e100000000000000000000ffff00000000000000000000000000000000000080bf000080bf000080bfffffffff0f000000000000000000000000000000000000000d000000526f64206f66204368616e67654106310200804b000000010000000000000000000f000000446565706572204461726b6e657373000000000100000000000000000000000000ff0000000000000000550631020080f3ffffff141cf3028616e100000000000000000000ffff00000000000000000000000000000000000080bf000080bf000080bfffffffff0f000000000000000000000000000000000000000f000000446565706572204461726b6e65737341062e02008024000000050000000000000000000a6301008b6001000100000000000000000000000000ff000000000000000055062e020080f3ffffff221bfe01d212e100000000000000000000ffff00000000000000000000000000000000000080bf000080bf000080bfffffffff0f000000000000000000000000000000000000000a6301007430650819a58392"
  ## Attack-bait 2 frame (2026-12-31): the beetle (vermin, class 26) that
  ## spawned mid-walk — visibility update, creature create, appearance and
  ## the full sheet `U` 0x3967 that closes the frame's bit ledger only
  ## with the bare class-26 row.
  capAtkVerminSheet = "5005010701000049ffffffff002000000000010000008307008041058307008028064242" &
    "dd7907420000a040bd4d5e3ff6e7fd3e0000000002000000000000000000500583070080" &
    "ffff75300000000000001200000200000000000000000000000000001300000000000000" &
    "000000000000000000000000000000000000000000000000000000000000000900ffffff" &
    "ff0005440000007f02000000440000007f01000000440000007f20000000440000007f10" &
    "000000440000007f4000000055058307008067390000f2123a0dd212bb9b000000803f02" &
    "000001001c14e50dffff0100000200c0da4400c05a450019000000000000000000023200" &
    "3200011a010000007f00002b32801c"
  capCbtBeetleVectorAttack = "50050137000000550583070080070000002f18eb05dc12fbbc716e4a881d020080000080" &
    "3f09001d0200800e00e204e2040000000000008e8855"
  ## The tackle dummy's whole flags-0xF update (combat run): head float+word,
  ## the 141-byte looping-vfx add (id 182, one transform entry, 1.0f at
  ## slots 0/1/2/9), then the animation tail byte + zero path count.
  capCbtDummyVfxOrder = "500501ae0000005505870700800f000000890f8f06d212a80000803f00000100" &
    "41b600010000000000000001000000000000000000803f000000000000000000" &
    "00803f00000000000000000000803f0000000000000000000000000000000000" &
    "0000000000000000000000000000000000000000000000000000000000000000" &
    "0000000000000000000000000000000000000000000000000000000000000000" &
    "00803f00000000000000000000009b07"
  ## A whole combat-run frame: a placeable (type 9) create with the
  ## localized name and render-as-object id, then its full update with
  ## the custom portrait resref — the type-9 body shapes.
  capCbtPlaceableWhole = "5005017D0000004109CC070080AC9C000005C80000000000007F000000000000" &
    "00005509CC070080F7FFFFFF981DEF04D212A800000000000000000000FFFF50" &
    "4F5F504C435F4230345F0000000000000080BF000080BF000080BFFFFFFFFF0F" &
    "000000000000000000000000000000000000000000803F0000AC9C00001BE2D9" &
    "8E"
  ## cbt_1, the combat-round start frame (2027-01-01): eight bait-item
  ## create+U pairs, four combat-dummy placeable create+U pairs and the
  ## `W` WorkRemaining terminator. Whole under the 0.32.18 shapes — the
  ## deep flag10 sweep finds three zero sites (0/8/9) and two six sites
  ## (1/2). Identical by md5 to attack2/atk_1.
  capCbtRoundStart = "5005010D07000041062C02008018000000490000000000000000001800000050" &
    "657474792052656A7576656E6174696F6E2053746F6E65010000000100000000" &
    "00000000000000010F004F0101000001FF010000000000000055062C020080F3" &
    "FFFFFFA81AAC02D212E100000000000000000000FFFF00000000000000000000" &
    "000000000000000080BF000080BF000080BFFFFFFFFF0F000000000000000000" &
    "000000000000000000001800000050657474792052656A7576656E6174696F6E" &
    "2053746F6E6541062A0200801800000049000000000000000000190000004C65" &
    "737365722052656A7576656E6174696F6E2053746F6E65010000000100000000" &
    "00000000000000010F004F0101000001FF010000000000000055062A020080F3" &
    "FFFFFF4D1AEF02D212E100000000000000000000FFFF00000000000000000000" &
    "000000000000000080BF000080BF000080BFFFFFFFFF0F000000000000000000" &
    "00000000000000000000190000004C65737365722052656A7576656E6174696F" &
    "6E2053746F6E6541062E02008024000000050000000000000000000A6301008B" &
    "6001000100000000000000000000000000FF000000000000000055062E020080" &
    "F3FFFFFF221BFE01D212E100000000000000000000FFFF000000000000000000" &
    "00000000000000000080BF000080BF000080BFFFFFFFFF0F0000000000000000" &
    "00000000000000000000000A63010041062D0200801800000049000000000000" &
    "000000180000004772616E642052656A7576656E6174696F6E2053746F6E6501" &
    "000000010000000000000000000000010F004F0101000001FF01000000000000" &
    "0055062D020080F3FFFFFF9B1A4B02D212E100000000000000000000FFFF0000" &
    "0000000000000000000000000000000080BF000080BF000080BFFFFFFFFF0F00" &
    "000000000000000000000000000000000000180000004772616E642052656A75" &
    "76656E6174696F6E2053746F6E65410629020080180000004900000000000000" &
    "00001A000000477265617465722052656A7576656E6174696F6E2053746F6E65" &
    "01000000010000000000000000000000010F004F0101000001FF010000000000" &
    "0000550629020080F3FFFFFF5E1A8C02D212E100000000000000000000FFFF00" &
    "000000000000000000000000000000000080BF000080BF000080BFFFFFFFFF0F" &
    "000000000000000000000000000000000000001A000000477265617465722052" &
    "656A7576656E6174696F6E2053746F6E65410630020080160000000D000D0017" &
    "000000000000000000000C0000004D616E204561746572202B33CA2300000100" &
    "000000000000000000000000FF0000000000000000550630020080F3FFFFFFD2" &
    "1A9101D212E100000000000000000000FFFF0000000000000000000000000000" &
    "0000000080BF000080BF000080BFFFFFFFFF0F00000000000000000000000000" &
    "0000000000000C0000004D616E204561746572202B3341062F02008016000000" &
    "0D000D0017000000000000000000000C0000004D616E204561746572202B310C" &
    "2000000100000000000000000000000000FF000000000000000055062F020080" &
    "F3FFFFFFA01A8D01D2120000000000000000000000FFFF000000000000000000" &
    "00000000000000000080BF000080BF000080BFFFFFFFFF0F0000000000000000" &
    "00000000000000000000000C0000004D616E204561746572202B314106340200" &
    "804B000000000000000000000000009B0E000048000000010000000000000000" &
    "000000010F00D50101000001FF0100000000000000550634020080F3FFFFFFFA" &
    "158102D212E100000000000000000000FFFF0000000000000000000000000000" &
    "0000000080BF000080BF000080BFFFFFFFFF0F00000000000000000000000000" &
    "0000000000009B0E000041091902008037390000054200000000000000000000" &
    "00550919020080F7FFFFFF101D2704D2120000000000000000000000A8010000" &
    "80BF000080BF000080BFFFFFFFFF0F0000000000000000000000000000000000" &
    "00000000803F00003739000041091B0200801539000005720000000000000000" &
    "00000055091B020080F7FFFFFFA81B1205D2120000000000000000000000D801" &
    "000080BF000080BF000080BFFFFFFFFF0F000000000000000000000000000000" &
    "000000000000803F00001539000041091A020080530D010005BF000000000000" &
    "000000000055091A020080F7FFFFFF571B1104D2120000000000000000000000" &
    "2A02000080BF000080BF000080BFFFFFFFFF0F00000000000000000000000000" &
    "0000000000000000803F0000530D010041091C0200800C000000436F6D626174" &
    "2044756D6D790527000000000000000000000055091C020080F7FFFFFF7A1DA3" &
    "0CDC1200000000000000000000008D01000080BF000080BF000080BFFFFFFFFF" &
    "0F000000000000000000000000000000000000000000803F00000C000000436F" &
    "6D6261742044756D6D79570E0E3230648C19A5839230648C19430650C19A1839" &
    "AE2C18ED7160C76B8B063A98906353"
  ## cast_4, a cast-run frame (2027-01-01): three item create+U pairs —
  ## the ring with an inline localized name, "Man Eater +3" with the
  ## custom-name shape, and a bare-strRef name (the writer's *0xa0-null
  ## path: no name bits at all, dword 40088). Whole only under the
  ## per-site bare-name search.
  capCastBareName = "500501E4010000410627020080340000001F0000000000000000001400000052" &
    "696E67206F662045706963204C656170696E67C9AF0000010000000000000000" &
    "0000000000FF0000000000000000550627020080F3FFFFFF771BB902D212E100" &
    "000000000000000000FFFF00000000000000000000000000000000000080BF00" &
    "0080BF000080BFFFFFFFFF0F0000000000000000000000000000000000000014" &
    "00000052696E67206F662045706963204C656170696E67410630020080160000" &
    "000D000D0017000000000000000000000C0000004D616E204561746572202B33" &
    "CA2300000100000000000000000000000000FF00000000000000005506300200" &
    "80F3FFFFFFD21A9101D212E100000000000000000000FFFF0000000000000000" &
    "0000000000000000000080BF000080BF000080BFFFFFFFFF0F00000000000000" &
    "0000000000000000000000000C0000004D616E204561746572202B3341063202" &
    "00803400000016000000000000000000989C0000010000000100000000000000" &
    "000000000000FF0000000000000000550632020080F3FFFFFFD91B6A03D21200" &
    "00000000000000000000FFFF00000000000000000000000000000000000080BF" &
    "000080BF000080BFFFFFFFFF0F00000000000000000000000000000000000000" &
    "989C00007430650C19918392"
  ## cast_8, a cast-run frame (2027-01-01): a creature U, then three
  ## item create+U pairs — a localized name, then TWO bare-strRef names
  ## (14190 on the base-199 create, 3739 on the base-75 one). Whole only
  ## under bare-create pairs × an f80000 pair × a flag10 single — the
  ## combo that forced the search to run every f80000 depth under every
  ## create mask.
  capCastBareNamePair = "500501F501000055051D0200800080000041062A020080180000004900000000" &
    "0000000000190000004C65737365722052656A7576656E6174696F6E2053746F" &
    "6E6501000000010000000000000000000000010F004F0101000001FF01000000" &
    "0000000055062A020080F3FFFFFF4D1AEF02D212E100000000000000000000FF" &
    "FF00000000000000000000000000000000000080BF000080BF000080BFFFFFFF" &
    "FF0F00000000000000000000000000000000000000190000004C657373657220" &
    "52656A7576656E6174696F6E2053746F6E654106250200802E0000000B000B00" &
    "1F000000000000000000006E3700000100000001000000000000000000000001" &
    "0F00AC000600FF01FF3200000000000000550625020080F3FFFFFF011E2106D2" &
    "120000000000000000000000FFFF000000000000000000000000000000000000" &
    "80BF000080BF000080BFFFFFFFFF0F0000000000000000000000000000000000" &
    "00006E3700004106340200804B000000000000000000000000009B0E00004800" &
    "0000010000000000000000000000010F00D50101000001FF0100000000000000" &
    "550634020080F3FFFFFFFA158102D212E100000000000000000000FFFF000000" &
    "00000000000000000000000000000080BF000080BF000080BFFFFFFFFF0F0000" &
    "00000000000000000000000000000000009B0E00001A460CC0C1CD0C1C"
  ## The whole second capture as captured: the own-PC update, the player
  ## update, the quickbar GUI panel, the tackle dummy's create, appearance
  ## and full update (class 19 sheet entry without school or domains).
  capGuiPanelsWhole = "500501660200005505ffffffff004400000b000c0000000b0049ffffffffffd50d001400" &
    "0000d8000000ff59d25f00080000ffffffffffffffffffffffff00000000000000000000" &
    "000000000000000000000000000000000000000000000000000000000000000000000000" &
    "0000000000000000000000000000000000000000000000003a0041030041040041200041" &
    "2d00412e0041c20041020141250141410441ed0841a40941440b41520b41670b41280c41" &
    "570d41fc0f41ff0f418b10414b1441dd1e41de1e41df1e41e11e41e21e41e31e41e41e41" &
    "e51e41e61e41e81e41e91e41ea1e41ed1e41ee1e41ef1e41f31e41f41e41f51e41f71e41" &
    "f91e41fa1e41fb1e41fc1e41021f41031f41041f41071f41081f41091f410a1f410b1f41" &
    "0d1f411c00416f0042470c42480c426b0c4221010700250101a40964520b64fc0f64ff0f" &
    "648b10644b1464000000475102020174070080ff0100030179070080ff010041058c0700" &
    "80681b1f42bd5586410000a0400000803f00000000000000000000000000000000000050" &
    "058c070080ffff1a0000005461636b6c652044756d6d792028436f6c6420496d6d756e65" &
    "2900000000c30000000000cd000000cd0000000000000013000000000000000000000000" &
    "00000000000000000000000000000000000000000000000000006d00ffffffff00054400" &
    "00007f02000000440000007f01000000440000007f20000000440000007f100000004400" &
    "00007f4000000055058c07008067390000890f8f06d212a862010000803f0000000000fd" &
    "ff000000020000000000000000000600000000000000000000000032000113020000007f" &
    "00009e13600c"

proc fieldIndex(f: seq[ObjField]; name: string): int =
  for i, x in f:
    if x.name == name:
      return i
  -1

proc names(f: seq[ObjField]): seq[string] =
  for x in f:
    result.add x.name

proc slotAdd(item: proc (w: var CNWWriter)): string =
  ## A creature appearance command with one inventory slot add whose item
  ## record `item` writes, followed by a destroy command.
  var w = initCNWWriter(GouServerToClient, GouMajor, GouMinor)
  w.writeChar(int8('P'))
  w.writeByte(GouTypeCreature)
  w.writeDword(0x7FFFFFFF'u32)
  w.writeWord(AppInventory.uint16)
  w.writeByte(1)
  w.writeChar(int8('A'))
  w.writeDword(0x80000773'u32)
  w.writeDword(2)
  item(w)
  w.writeChar(int8('D'))
  w.writeByte(GouTypeCreature)
  w.writeDword(0x21)
  w.writeBool(true)
  w.finish()

proc itemState(w: var CNWWriter; localizedName: bool; props: int) =
  ## The part of the item record every base item has.
  w.writeInt(0)
  w.writeInt(0)
  if localizedName:
    w.writeBool(true)
    w.writeCExoLocString(CExoLocString(hasStrRef: true, strRef: 12902))
  else:
    w.writeBool(false)
    w.writeCExoString("cloak")
  w.writeBool(false)
  w.writeDword(1)
  w.writeDword(1)
  for i in 1 .. 4:
    w.writeBool(false)
  w.writeInt(0)
  w.writeCExoString("")
  w.writeByte(props.uint8)
  for i in 1 .. props:
    w.writeWord(uint16(10 * i))
    w.writeWord(uint16(10 * i + 1))
    w.writeWord(uint16(10 * i + 2))
    w.writeByte(i.uint8)
  w.writeByte(0)
  w.writeByte(0xff)
  for i in 1 .. 8:
    w.writeByte(0)

suite "GameObjUpdate command stream":
  test "live frame: player update flags 0x1 decodes to the exact end":
    let u = parseGameObjUpdate(fromHex(capPlayerUpdate))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockPlayerUpdate and c.letter == LPlayerUpdate
    check c.id == 0x7FFFFFFF'u32
    check c.flags == 0x1'u32 and c.decoded
    check c.fields.len == 4
    check c.fields[0].name == "short" and c.fields[0].ival == 13
    check c.fields[1].kind == ofkUInt and c.fields[1].uval == 20'u64
    check c.fields[2].kind == ofkInt and c.fields[2].ival == 215
    check c.fields[3].kind == ofkBool and c.fields[3].uval == 0'u64

  test "live frame: self update 0x7, the visibility list and a destroy":
    let u = parseGameObjUpdate(fromHex(capSelfUpdate))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 3
    let c = u.commands[0]
    check c.kind == ockUpdate and c.decoded
    check c.objType == 5'u8 and c.id == 0x7FFFFFFF'u32
    check c.flags == 0x7'u32
    check c.fields.len == 10
    check c.fields[0].fval == 74.0'f32
    check c.fields[1].fval == 8.0'f32
    check abs(c.fields[2].fval - 5.2345'f32) < 0.001'f32
    check c.fields[3].kind == ofkBool and c.fields[3].uval == 0'u64
    check c.fields[4].fval == 270.0'f32
    check c.fields[5].kind == ofkBool and c.fields[5].uval == 0'u64
    check c.fields[6].fval == 1.0'f32
    let p = u.commands[1]
    check p.kind == ockPlayerUpdate and p.decoded
    check p.flags == 0x2000'u32
    check p.fields.len == 3
    check p.fields[0].name == "sight.dropped.count" and p.fields[0].uval == 1'u64
    check p.fields[1].name == "sight.dropped.id" and p.fields[1].uval == 0x78C'u64
    check p.fields[2].name == "sight.added.count" and p.fields[2].uval == 0'u64
    let d = u.commands[2]
    check d.kind == ockDestroy and d.decoded
    check d.objType == 5'u8 and d.id == 0x78C'u32
    check d.fields.len == 1
    check d.fields[0].name == "gone" and d.fields[0].uval == 0'u64

  test "player update 0x2001: flag 0x1, then dropped and added visibility nodes":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('I'))
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeWord(0x2001'u16)
    w.writeShort(1'i16)
    w.writeDword(2'u32)
    w.writeInt(3'i32)
    w.writeBool(false)
    w.writeDword(1'u32)
    w.writeObjectIdServer(0x80000ABC'u32)
    w.writeDword(2'u32)
    w.writeObjectIdServer(0x80000DEF'u32)
    for b in [true, false, true]:
      w.writeBool(b)
    w.writeObjectIdServer(0x80000111'u32)
    for b in [false, false, true]:
      w.writeBool(b)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockPlayerUpdate and c.decoded and c.flags == 0x2001'u32
    check c.fields.len == 15
    check c.fields[3].name == "bool" and c.fields[3].uval == 0'u64
    check c.fields[4].name == "sight.dropped.count" and c.fields[4].uval == 1'u64
    check c.fields[5].name == "sight.dropped.id" and c.fields[5].uval == 0xABC'u64
    check c.fields[6].name == "sight.added.count" and c.fields[6].uval == 2'u64
    check c.fields[7].name == "sight.added.id" and c.fields[7].uval == 0xDEF'u64
    check c.fields[8].uval == 1'u64 and c.fields[9].uval == 0'u64 and
      c.fields[10].uval == 1'u64
    check c.fields[11].uval == 0x111'u64
    check c.fields[12].uval == 0'u64 and c.fields[13].uval == 0'u64 and
      c.fields[14].uval == 1'u64

  test "live frames: creature update flag 0x8000 is three bools":
    for hex in capFlag8000:
      let u = parseGameObjUpdate(fromHex(hex))
      check u.complete
      check u.stopReason == ""
      check u.commands.len == 1
      let c = u.commands[0]
      check c.kind == ockUpdate and c.decoded
      check c.objType == 5'u8 and c.flags == 0x8000'u32
      check c.fields.len == 3
      check c.fields[0].uval == 1'u64
      check c.fields[1].uval == 1'u64
      check c.fields[2].uval == 0'u64

  test "built create, appearance, update, player update, destroy stream":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(1'u16)
    w.writeInt(0'i32)
    w.writeInt(0'i32)
    w.writeByte(byte('P'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeWord(0x0400'u16)
    w.writeBool(true)
    for s in ["Dell", "Davis"]:
      w.writeBool(false)
      w.writeCExoString(s)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeDword(0x7'u32)
    w.writeFloat(72.0'f32, 100.0'f32, 16)
    w.writeFloat(8.0'f32, 100.0'f32, 16)
    w.writeUnsigned(19275, 18)
    w.writeBool(false)
    w.writeFloat(270.0'f32, 10.0'f32, 12)
    w.writeBool(false)
    w.writeFloat(1.0'f32)
    w.writeWord(0'u16)
    w.writeByte(0'u8)
    w.writeWord(0'u16)
    w.writeByte(byte('I'))
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeWord(0x1'u16)
    w.writeShort(13'i16)
    w.writeDword(20'u32)
    w.writeInt(215'i32)
    w.writeBool(false)
    w.writeByte(byte('D'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x8000078C'u32)
    w.writeBool(false)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 5
    let a = u.commands[0]
    check a.kind == ockCreate and a.decoded
    check a.fields[0].fval == 72.0'f32 and a.fields[5].fval == 0.0'f32
    check a.fields[6].kind == ofkUInt and a.fields[6].uval == 1'u64
    check a.fields[7].name == "xform.count" and a.fields[7].ival == 0
    check a.fields[8].name == "xform.countAgain" and a.fields[8].ival == 0
    let p = u.commands[1]
    check p.kind == ockAppearance and p.flags == 0x400'u32
    check p.fields.len == 3
    check p.fields[0].kind == ofkBool and p.fields[0].uval == 1'u64
    check p.fields[1].kind == ofkLocString and p.fields[1].sval == "Dell"
    check p.fields[2].sval == "Davis"
    let c = u.commands[2]
    check c.kind == ockUpdate and c.flags == 0x7'u32 and c.decoded
    check c.fields.len == 10
    check c.fields[0].name == "pos.x" and c.fields[0].fval == 72.0'f32
    check c.fields[1].fval == 8.0'f32
    check abs(c.fields[2].fval - 5.0'f32) < 0.01'f32
    check c.fields[3].uval == 0'u64
    check c.fields[4].fval == 270.0'f32
    check c.fields[5].kind == ofkBool and c.fields[5].uval == 0'u64
    check c.fields[6].fval == 1.0'f32
    check c.fields[6].name == "anim.float"
    check c.fields[7].name == "anim.wordA" and c.fields[7].uval == 0'u64
    check c.fields[8].name == "anim.byte" and c.fields[8].uval == 0'u64
    check c.fields[9].name == "anim.wordB" and c.fields[9].uval == 0'u64
    let i = u.commands[3]
    check i.kind == ockPlayerUpdate and i.decoded
    check i.fields[0].ival == 13 and i.fields[1].uval == 20'u64
    check i.fields[2].ival == 215 and i.fields[3].uval == 0'u64
    let d = u.commands[4]
    check d.kind == ockDestroy and d.objType == 5'u8
    check d.id == 0x78C'u32
    check d.fields.len == 1
    check d.fields[0].name == "gone" and d.fields[0].uval == 0'u64

  test "orientation: creatures branch vector|yaw, others BOOL + facing (atk_1 0x22D)":
    ## uobj_abs has two paths (5c764c BOOL 1 + three 16-bit floats,
    ## 5c8458 BOOL 0 + yaw 12-bit) and the combat run shows creatures
    ## taking both (cbt_103's beetle sends a real vector); attack run
    ## atk_1 2026-12-31 has ITEM 0x22D with the BOOL set and a facing
    ## byte after it — non-creatures always send BOOL + facing, and a
    ## creature keeps the lock pair when its lock BOOL is set.
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(9'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(0x2'u32)
    w.writeBool(true)
    w.writeFloat(90.0'f32, 10.0'f32, 12)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.commands.len == 1
    let c = u.commands[0]
    check c.fields.len == 2
    check c.fields[0].name == "orient.flag" and c.fields[0].uval == 1'u64
    check abs(c.fields[1].fval - 90.0'f32) < 0.1'f32

  test "visual transform entries decode the identity bit and sub-blocks":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(1'u16)
    w.writeInt(2'i32)
    w.writeInt(0x11'i32)
    w.writeInt(0x22'i32)
    w.writeInt(2'i32)
    # Entry 0x11 is identity: one bit, no sub-blocks.
    w.writeInt(0x11'i32)
    w.writeBool(true)
    # Entry 0x22 is not: ten sub-blocks, slot 0 nonzero in short form
    # (second int 0 stops it after the float and two ints).
    w.writeInt(0x22'i32)
    w.writeBool(false)
    w.writeFloat(1.5'f32)
    w.writeInt(3'i32)
    w.writeInt(0'i32)
    for i in 0 ..< 9:
      w.writeFloat(0.0'f32)
      w.writeInt(0'i32)
      w.writeInt(0'i32)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.commands.len == 1
    let a = u.commands[0]
    check a.kind == ockCreate and a.decoded
    check a.fields[8].ival == 0x11 and a.fields[9].ival == 0x22
    check a.fields[11].name == "xform.entry.key" and a.fields[11].ival == 0x11
    check a.fields[12].name == "xform.identity" and a.fields[12].uval == 1'u64
    check a.fields[13].ival == 0x22
    check a.fields[14].uval == 0'u64
    check a.fields[15].name == "xform.f4" and a.fields[15].fval == 1.5'f32
    check a.fields[16].name == "xform.i0" and a.fields[16].ival == 3
    check a.fields[17].name == "xform.ic" and a.fields[17].ival == 0
    check a.fields.len == 45

  test "visual transform with mismatched second count stops":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(1'u16)
    w.writeInt(2'i32)
    w.writeInt(0x11'i32)
    w.writeInt(0x22'i32)
    w.writeInt(1'i32)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.stopReason ==
      "visual transform count written twice differs: 2 then 1"

  test "undecoded layouts stop the stream with a reason":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(UpdDamageLevel or 0x02000000'u32)
    w.writeByte(byte('D'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(1'u32)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.commands.len == 1
    check u.commands[0].kind == ockUpdate and not u.commands[0].decoded
    check u.commands[0].fields.len == 0
    check u.stopReason == "update flags 0x02000000 not decoded"

  test "door create body: named variant, empty transform":
    # `CreateNewLastUpdateObject` door branch + `AddDoorAppearanceToMessage`
    # (5a2560): state dword, the transform record, then the +0x510 variant
    # bool — 1: localized name; 0: raw CExoString. The variants rejoin for
    # the faction bool, the +0xd8 word, three object bools and the
    # transition bool, which ends the body (5cc20e jumps to the join).
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(10'u8)
    w.writeObjectIdServer(0x00000218'u32)
    w.writeDword(1'u32)               # door.animState
    w.writeInt(0'i32)                 # xform.count
    w.writeInt(0'i32)                 # xform.countAgain
    w.writeBool(true)                 # door.hasLocName
    w.writeCExoLocString(CExoLocString(text: "Door"))
    w.writeBool(false)                # door.factionMismatch
    w.writeWord(7'u16)                # door.wordD8
    w.writeBool(true)                 # door.bool41c
    w.writeBool(false)                # door.bool420
    w.writeBool(true)                 # door.boolFc
    w.writeBool(false)                # door.hasTransition
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let d = u.commands[0]
    check d.kind == ockCreate and d.objType == GouTypeDoor
    check d.id == 0x218'u32
    check names(d.fields) == ["door.animState", "xform.count", "xform.countAgain",
                              "door.hasLocName", "door.name", "door.factionMismatch",
                              "door.wordD8", "door.bool41c", "door.bool420",
                              "door.boolFc", "door.hasTransition"]
    check d.fields[0].uval == 1'u64
    check d.fields[4].kind == ofkLocString and d.fields[4].sval == "Door"
    check d.fields[6].uval == 7'u64
    check d.fields[7].uval == 1'u64 and d.fields[9].uval == 1'u64

  test "door create body: state-zero variant carries a second state and a raw string":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(10'u8)
    w.writeObjectIdServer(0x00000219'u32)
    w.writeDword(0'u32)               # door.animState
    w.writeDword(2'u32)               # door.animState2 (only when state is 0)
    w.writeInt(0'i32)
    w.writeInt(0'i32)
    w.writeBool(false)                # door.hasLocName
    w.writeCExoString("ld_door_01")   # door.linkTo
    w.writeBool(true)                 # door.factionMismatch
    w.writeWord(0'u16)
    w.writeBool(false)
    w.writeBool(false)
    w.writeBool(false)
    w.writeBool(true)                 # door.hasTransition — final byte
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    let d = u.commands[0]
    check d.kind == ockCreate and d.objType == GouTypeDoor
    check names(d.fields) == ["door.animState", "door.animState2", "xform.count",
                              "xform.countAgain", "door.hasLocName", "door.linkTo",
                              "door.factionMismatch", "door.wordD8",
                              "door.bool41c", "door.bool420", "door.boolFc",
                              "door.hasTransition"]
    check d.fields[0].uval == 0'u64 and d.fields[1].uval == 2'u64
    check d.fields[5].sval == "ld_door_01"
    check d.fields[6].uval == 1'u64

  test "live frame: caplive_62 door create and update decode; 21 destroys follow":
    let u = parseGameObjUpdate(fromHex(capLiveDoor))
    check not u.complete
    check u.stopReason == "bit buffer not consumed exactly: 6 bits left"
    check u.commands.len == 24
    check u.commands[0].kind == ockUpdate and u.commands[0].decoded
    let d = u.commands[1]
    check d.kind == ockCreate and d.decoded and d.objType == GouTypeDoor
    check d.id == 0x218'u32
    check names(d.fields) == ["door.animState", "xform.count", "xform.countAgain",
                              "door.hasLocName", "door.name.strRef",
                              "door.factionMismatch", "door.wordD8",
                              "door.bool41c", "door.bool420", "door.boolFc",
                              "door.hasTransition"]
    check d.fields[0].uval == 243'u64
    check d.fields[4].uval == 5349'u64
    check d.fields[5].uval == 1'u64 and d.fields[6].uval == 22'u64
    check d.fields[10].uval == 1'u64
    let du = u.commands[2]
    check du.kind == ockUpdate and du.decoded
    check du.objType == GouTypeDoor and du.id == 0x218'u32
    check du.flags == 0xFFFFFFF7'u32
    check names(du.fields) == ["pos.x", "pos.y", "pos.z", "orient.flag",
                               "facing", "xform.count", "xform.countAgain",
                               "ent.count", "portrait.id",
                               "c.24c", "c.250", "c.254", "c.258", "c.25c",
                               "c.264", "c.268", "c.270",
                               "res.count", "res2.count",
                               "anim.float", "anim.wordA",
                               "flag10.present", "f80000.ref",
                               "movement.bool460"]
    check abs(du.fields[0].fval - 15.32'f32) < 0.01'f32
    check abs(du.fields[1].fval - 60.0'f32) < 0.01'f32
    check abs(du.fields[2].fval - 9.0'f32) < 0.01'f32
    check du.fields[3].uval == 0'u64
    check abs(du.fields[4].fval - 89.9'f32) < 0.05'f32
    check du.fields[5].uval == 0'u64 and du.fields[6].uval == 0'u64
    check du.fields[7].uval == 0'u64
    check du.fields[8].uval == 558'u64
    check abs(du.fields[9].fval - (-1.0'f32)) < 0.001'f32
    check du.fields[13].uval == 1'u64
    check abs(du.fields[19].fval - 1.0'f32) < 0.001'f32
    check du.fields[20].uval == 22'u64
    check du.fields[21].uval == 1'u64
    check du.fields[22].uval == 5349'u64
    check du.fields[23].uval == 0'u64
    var type6 = 0
    var type9 = 0
    for i in 3 ..< u.commands.len:
      let del = u.commands[i]
      check del.kind == ockDestroy and del.decoded
      if del.objType == 6'u8:
        inc type6
      else:
        inc type9
        check del.objType == 9'u8
    check type6 == 18 and type9 == 3
    check u.commands[3].id == 0x234'u32 and u.commands[3].objType == 6'u8
    check u.commands[3].fields[0].uval == 0'u64
    check u.commands[4].id == 0x22A'u32
    check u.commands[4].fields[0].uval == 1'u64
    check u.commands[6].id == 0x229'u32
    check u.commands[6].fields[0].uval == 1'u64
    check u.commands[8].id == 0x225'u32
    check u.commands[8].fields[0].uval == 0'u64
    check u.commands[23].id == 0x219'u32 and u.commands[23].objType == 9'u8
    check u.commands[23].fields[0].uval == 0'u64

  test "quickbar panel: two changed buttons decode per the writer":
    proc body(w: var CNWWriter) =
      w.writeByte(byte('G'))
      w.writeByte(byte('Q'))
      w.writeByte(2'u8)
      w.writeByte(2'u8)               # quickbar slot
      w.writeByte(1'u8)               # button object type: item
      w.writeObjectIdServer(0x80000774'u32)
      w.writeByte(0xff'u8)            # raw low byte of the button's +0x50
      w.writeWord(1'u16)              # uses left
      w.writeByte(3'u8)
      w.writeByte(1'u8)
      w.writeObjectIdServer(0x80000779'u32)
      w.writeByte(0xff'u8)
      w.writeWord(1'u16)
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(0'u16)
    w.writeInt(0'i32)
    w.writeInt(0'i32)
    body(w)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.commands.len == 2
    let g = u.commands[1]
    check g.kind == ockGuiPanel and g.decoded
    let c = fieldIndex(g.fields, "qb.count")
    check c > 0
    check g.fields[c - 1].name == "g.panel" and g.fields[c - 1].sval == "Q"
    check g.fields[c].uval == 2'u64
    check g.fields[c + 1].name == "qb.slot" and g.fields[c + 1].uval == 2'u64
    check g.fields[c + 2].name == "qb.objtype" and g.fields[c + 2].uval == 1'u64
    check g.fields[c + 3].name == "qb.item" and g.fields[c + 3].uval == 0x774'u64
    check g.fields[c + 4].name == "qb.itemdata" and g.fields[c + 4].uval == 0xff'u64
    check g.fields[c + 5].name == "qb.uses" and g.fields[c + 5].uval == 1'u64
    check g.fields[c + 6].name == "qb.slot" and g.fields[c + 6].uval == 3'u64
    check g.fields[c + 8].name == "qb.item" and g.fields[c + 8].uval == 0x779'u64

  test "quickbar count above the bound and other panels stop":
    proc body(w: var CNWWriter; count: uint8; panel: uint8) =
      w.writeByte(byte('G'))
      w.writeByte(panel)
      w.writeByte(count)
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      w.writeFloat(f)
    w.writeWord(0'u16)
    w.writeInt(0'i32)
    w.writeInt(0'i32)
    w.writeByte(byte('G'))
    w.writeByte(byte('Q'))
    w.writeByte(37'u8)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.stopReason == "quickbar count 37 out of range"
    var v = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    v.writeByte(byte('A'))
    v.writeByte(5'u8)
    v.writeObjectIdServer(0x7FFFFFFF'u32)
    for f in [72.0'f32, 8.0'f32, 5.0'f32, 0.0'f32, 1.0'f32, 0.0'f32]:
      v.writeFloat(f)
    v.writeWord(0'u16)
    v.writeInt(0'i32)
    v.writeInt(0'i32)
    body(v, 1'u8, byte('S'))
    let x = parseGameObjUpdate(v.finish())
    check not x.complete
    check x.stopReason == "GUI panel 0x53 not decoded"

  test "live frame: cap_2 decodes whole through the quickbar panel":
    ## The whole second capture: the own PC's hit-point/party update, the
    ## first full player update, the quickbar GUI panel, and the tackle
    ## dummy's create, appearance and full update (a class 19 sheet entry
    ## ends at the level byte: no school or domains).
    let u = parseGameObjUpdate(fromHex(capGuiPanelsWhole))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 6
    check u.commands[0].kind == ockUpdate and u.commands[0].decoded
    check u.commands[0].flags == 0x4400'u32
    let p = u.commands[1]
    check p.kind == ockPlayerUpdate and p.decoded and p.flags == 0xD5FF'u32
    check p.fields.len == 179
    let g = u.commands[2]
    check g.kind == ockGuiPanel and g.decoded
    let q = fieldIndex(g.fields, "qb.count")
    check q > 0 and g.fields[q].uval == 2'u64
    check g.fields[q - 1].sval == "Q"
    check g.fields[q + 1].uval == 2'u64 and g.fields[q + 2].uval == 1'u64 and
      g.fields[q + 3].uval == 0x774'u64
    check g.fields[q + 6].uval == 3'u64 and g.fields[q + 8].uval == 0x779'u64
    check g.fields.len == q + 11
    let k = u.commands[3]
    check k.kind == ockCreate and k.decoded
    check k.fields[0].fval > 39.7'f32 and k.fields[0].fval < 39.8'f32
    let a = u.commands[4]
    check a.kind == ockAppearance and a.decoded
    check fieldIndex(a.fields, "firstName") > 0
    check a.fields[1].sval == "Tackle Dummy (Cold Immune)"
    check a.fields[36].name == "inventory.count" and a.fields[36].uval == 5'u64
    let d = u.commands[5]
    check d.kind == ockUpdate and d.decoded
    let cls = fieldIndex(d.fields, "class.id")
    check cls > 0 and d.fields[cls].uval == 19'u64
    check d.fields[cls + 1].name == "class.level" and
      d.fields[cls + 1].uval == 2'u64
    check d.fields[^1].name == "takesCommands"

  test "rejects other messages and truncated commands":
    expect LegacyProtocolError:
      discard parseGameObjUpdate("wrong")
    expect LegacyProtocolError:
      discard parseGameObjUpdate("\x50\x04\x01....body")
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('D'))
    w.writeByte(5'u8)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.stopReason.startsWith("truncated:")

proc updateHead(w: var CNWWriter; flags: uint32; typ = 5'u8) =
  ## A creature update command header.
  w.writeByte(byte('U'))
  w.writeByte(typ)
  w.writeObjectIdServer(0x80000221'u32)
  w.writeDword(flags)

proc command(flags: uint32; body: proc (w: var CNWWriter);
             typ = 5'u8): string =
  var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
  updateHead(w, flags, typ)
  body(w)
  w.finish()

suite "GameObjUpdate creature update flags":
  test "portrait: a table id alone, a custom id with its resref":
    for (id, resRef) in [(354'u16, ""), (PortraitCustomFemale, "po_hu_f_01_"),
                         (PortraitCustomMale, "po_hu_m_19_")]:
      proc body(w: var CNWWriter) =
        w.writeWord(id)
        if resRef != "":
          w.writeCResRef(resRef)
      let u = parseGameObjUpdate(command(UpdPortrait, body))
      check u.complete
      check u.stopReason == ""
      let f = u.commands[0].fields
      check f[0].name == "portrait.id" and f[0].uval == id.uint64
      check f.len == (if resRef == "": 1 else: 2)
      if resRef != "":
        check f[1].name == "portrait.resRef" and f[1].sval == resRef

  test "animation tail between the flag 0x40 halves; state with an object id":
    proc body(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(2'u16)
      w.writeByte(1'u8)
      w.writeWord(0'u16)
      w.writeWord(0x1234'u16)
      w.writeByte(MovementStateWithId)
      w.writeWord(7'u16)
      w.writeByte(3'u8)
      w.writeBool(true)
      w.writeObjectIdServer(0x80000456'u32)
    let u = parseGameObjUpdate(command(UpdCreatureAnimation or UpdMovement, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check names(f) == ["anim.float", "anim.wordA", "anim.byte", "anim.wordB", "c.8cc",
                       "c.8ce", "c.8d8", "reaction", "c.6f8", "c.8d0"]
    check f[9].uval == 0x456'u64 and f[8].uval == 1'u64
    check f[1].uval == 2'u64 and f[3].uval == 0'u64

  test "moving creature: path points behind a speed flag":
    proc body(w: var CNWWriter) =
      w.writeFloat(1.5'f32)
      w.writeWord(3'u16)
      w.writeByte(0'u8)
      w.writeWord(2'u16)
      w.writeBool(true)
      w.writeFloat(4.0'f32)
      for p in [(10.0'f32, 20.5'f32), (30.25'f32, 40.0'f32)]:
        w.writeFloat(p[0], 100.0'f32, 16)
        w.writeFloat(p[1], 100.0'f32, 16)
    let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check names(f) == ["anim.float", "anim.wordA", "anim.byte", "anim.wordB", "anim.flag8ec",
                       "anim.float8e4", "path.x", "path.y", "path.x", "path.y"]
    check f[3].uval == 2'u64 and f[4].uval == 1'u64 and f[5].fval == 4.0'f32
    check abs(f[6].fval - 10.0'f32) < 0.01 and abs(f[7].fval - 20.5'f32) < 0.01
    check abs(f[9].fval - 40.0'f32) < 0.01

  test "moving creature: the speed flag clear leaves the float out":
    proc body(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(0'u16)
      w.writeByte(0'u8)
      w.writeWord(1'u16)
      w.writeBool(false)
      w.writeFloat(5.0'f32, 100.0'f32, 16)
      w.writeFloat(6.0'f32, 100.0'f32, 16)
    let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
    check u.complete
    let f = u.commands[0].fields
    check names(f) == ["anim.float", "anim.wordA", "anim.byte", "anim.wordB", "anim.flag8ec",
                       "path.x", "path.y"]
    check f[4].uval == 0'u64

  test "a path count past the bound reads its flag and float, then stops":
    proc body(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(0'u16)
      w.writeByte(0'u8)
      w.writeWord(4097'u16)
      w.writeBool(false)                # anim.flag8ec
      # flag false: no speed float follows; the point payload itself is
      # sized by server path state, which a passive observer cannot know.
    let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
    check not u.complete
    check u.stopReason ==
        "animation path count 4097 exceeds 4096; the point payload is sized by server path state"
    check u.commands[0].fields.len == 5

  test "talk, sit and conjure animations read their own bodies; a bare head truncates":
    for anim in [15'u16, 17'u16, 20'u16, 0x3d'u16]:
      proc body(w: var CNWWriter) =
        w.writeFloat(1.0'f32)
        w.writeWord(anim)
      let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
      check not u.complete
      check u.stopReason.startsWith("truncated:")
      check u.commands[0].fields.len == 2
    # animation 9's 2-bit count reads from the trailing bit buffer, so it
    # lands a field before the attack entries hit the truncation.
    proc body9(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(9'u16)
    let u9 = parseGameObjUpdate(command(UpdCreatureAnimation, body9))
    check not u9.complete
    check u9.stopReason.startsWith("truncated:")
    check u9.commands[0].fields.len == 3
    for anim in [14'u16, 21'u16]:
      proc body(w: var CNWWriter) =
        w.writeFloat(1.0'f32)
        w.writeWord(anim)
        w.writeByte(0'u8)
        w.writeWord(0'u16)
      let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
      check u.complete

  test "rates and damage level":
    proc body(w: var CNWWriter) =
      w.writeFloat(1925.0'f32)
      w.writeFloat(3850.0'f32)
      w.writeByte(3'u8)
    let u = parseGameObjUpdate(command(UpdRates or UpdDamageLevel, body))
    check u.complete
    check names(u.commands[0].fields) == ["walkRate", "runRate", "damageLevel"]
    check u.commands[0].fields[0].fval == 1925.0'f32
    check u.commands[0].fields[2].uval == 3'u64

  test "class sheet: spellcaster and domain classes":
    proc body(w: var CNWWriter) =
      w.writeWord(6'u16)
      w.writeCExoString("Dell")
      w.writeCExoString("")
      w.writeByte(1'u8)
      w.writeShort(-5'i16)
      w.writeShort(50'i16)
      w.writeBool(true)
      w.writeBool(false)
      w.writeByte(2'u8)
      w.writeByte(1'u8)
      w.writeByte(5'u8)
      w.writeByte(2'u8)
      w.writeByte(2'u8)
      w.writeByte(3'u8)
      w.writeByte(1'u8)
      w.writeByte(4'u8)
    let table = [ClassLayout(cls: 1'u8, spellcaster: true),
                 ClassLayout(cls: 2'u8, domains: true)]
    let u = parseGameObjUpdate(command(UpdSheet, body), KnownBaseModelTypes, table)
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check names(f) == ["sheet.wordD20", "sheet.textD28", "sheet.textE58", "sheet.byteA4",
                       "sheet.shortDe4", "sheet.shortDe6", "c.f8", "c.4e0", "class.count",
                       "class.id", "class.level", "class.school",
                       "class.id", "class.level", "class.domain1", "class.domain2"]
    check f[1].sval == "Dell" and f[4].ival == -5 and f[6].uval == 1'u64
    check f[10].uval == 5'u64 and f[11].uval == 2'u64
    check f[12].uval == 2'u64 and f[13].uval == 3'u64
    check f[14].uval == 1'u64 and f[15].uval == 4'u64

  test "class sheet: a class outside the table stops before its extra bytes":
    proc body(w: var CNWWriter) =
      w.writeWord(0'u16)
      w.writeCExoString("")
      w.writeCExoString("")
      w.writeByte(0'u8)
      w.writeShort(0'i16)
      w.writeShort(0'i16)
      w.writeBool(false)
      w.writeBool(false)
      w.writeByte(1'u8)
      w.writeByte(9'u8)
      w.writeByte(1'u8)
    let u = parseGameObjUpdate(command(UpdSheet, body))
    check not u.complete
    check u.stopReason == "class 9 is not in the class layout table"
    check u.commands[0].fields[^1].name == "class.level"

  test "class sheet: class 14 ends at the level byte":
    # Class 14 joined the default table (0.32.6): a bare layout, no school
    # or domain bytes — like class 19 on cap_2.
    proc body(w: var CNWWriter) =
      w.writeWord(0'u16)
      w.writeCExoString("")
      w.writeCExoString("")
      w.writeByte(0'u8)
      w.writeShort(0'i16)
      w.writeShort(0'i16)
      w.writeBool(false)
      w.writeBool(false)
      w.writeByte(1'u8)               # class.count
      w.writeByte(14'u8)              # class.id
      w.writeByte(3'u8)               # class.level
    let u = parseGameObjUpdate(command(UpdSheet, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check f[^1].name == "class.level" and f[^1].uval == 3'u64
    check f[^2].uval == 14'u64

  test "flag 0x8000 comes before the damage level, sheet and associate blocks":
    proc body(w: var CNWWriter) =
      w.writeBool(true)
      w.writeBool(false)
      w.writeBool(true)
      w.writeByte(2'u8)
      w.writeWord(1'u16)
      w.writeCExoString("")
      w.writeCExoString("")
      w.writeByte(0'u8)
      w.writeShort(0'i16)
      w.writeShort(0'i16)
      w.writeBool(false)
      w.writeBool(false)
      w.writeByte(0'u8)
      w.writeObjectIdServer(0x80000ABC'u32)
      w.writeWord(4'u16)
      w.writeBool(true)
      w.writeBool(false)
      w.writeBool(true)
    let flags = UpdCreatureFlag8000 or UpdDamageLevel or UpdSheet or UpdAssociate
    let u = parseGameObjUpdate(command(flags, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check f[0].name == "flag8000.a" and f[0].uval == 1'u64
    check f[1].uval == 0'u64 and f[2].uval == 1'u64
    check f[3].name == "damageLevel" and f[3].uval == 2'u64
    check f[4].name == "sheet.wordD20" and f[4].uval == 1'u64
    check f[12].name == "class.count" and f[12].uval == 0'u64
    check f[13].name == "c.8f4" and f[13].uval == 0xABC'u64
    check f[14].name == "c.900" and f[14].uval == 4'u64
    check f[15].uval == 1'u64 and f[16].uval == 0'u64
    check f[17].name == "takesCommands" and f[17].uval == 1'u64
    check f.len == 18

  test "only creatures lock their orientation":
    proc body(w: var CNWWriter) =
      w.writeBool(false)
      w.writeFloat(90.0'f32, 10.0'f32, 12)
    let u = parseGameObjUpdate(command(UpdOrientation, body, typ = 9'u8))
    check u.complete
    check u.stopReason == ""
    check names(u.commands[0].fields) == ["orient.flag", "facing"]
    check u.commands[0].fields[1].fval == 90.0'f32

  test "live frame: hit points and party status (flags 0x4400)":
    let u = parseGameObjUpdate(fromHex(capSelfHitPointsParty))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockUpdate and c.decoded and c.flags == 0x4400'u32
    check names(c.fields) == ["hp.current", "c.e4", "c.e8", "hp.max",
                              "party.familiar", "party.bit6Of8cc",
                              "party.singleton", "party.isLeader",
                              "c.7d4", "c.8ac", "c.8a8"]
    check c.fields[0].kind == ofkInt and c.fields[0].ival == 11'i64
    check c.fields[1].ival == 12'i64
    check c.fields[2].ival == 0'i64
    check c.fields[3].ival == 11'i64
    check c.fields[4].uval == 1'u64 and c.fields[5].uval == 1'u64
    check c.fields[6].uval == 1'u64 and c.fields[7].uval == 1'u64
    check c.fields[8].uval == 0'u64 and c.fields[9].uval == 0'u64
    check c.fields[10].uval == 0'u64

  test "flag 0x4000 with a named object: its id and two localized names":
    proc body(w: var CNWWriter) =
      w.writeBool(false)
      w.writeBool(false)
      w.writeBool(true)
      w.writeBool(false)
      w.writeBool(true)
      w.writeObjectIdServer(0x80000ABC'u32)
      w.writeCExoLocString(CExoLocString(hasStrRef: true, strRef: 12902))
      w.writeCExoLocString(CExoLocString(text: "Davis"))
      w.writeBool(true)
      w.writeBool(false)
    let u = parseGameObjUpdate(command(UpdPartyStatus, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check names(f) == ["party.familiar", "party.bit6Of8cc", "party.singleton",
                       "party.isLeader", "c.7d4", "c.7d0", "c.7d0.first.strRef",
                       "c.7d0.last", "c.8ac", "c.8a8"]
    check f[2].uval == 1'u64 and f[3].uval == 0'u64
    check f[4].uval == 1'u64
    check f[5].uval == 0xABC'u64
    check f[6].uval == 12902'u64
    check f[7].kind == ofkLocString and f[7].sval == "Davis"
    check f[8].uval == 1'u64 and f[9].uval == 0'u64

  test "flag 0x10000 name: localized parts or one custom string":
    proc localized(w: var CNWWriter) =
      w.writeBool(true)
      w.writeCExoLocString(CExoLocString(text: "Dell"))
      w.writeCExoLocString(CExoLocString(text: "Davis"))
    let a = parseGameObjUpdate(command(UpdName, localized))
    check a.complete
    check a.stopReason == ""
    check names(a.commands[0].fields) == ["name.first", "name.last"]
    check a.commands[0].fields[0].sval == "Dell"
    check a.commands[0].fields[1].sval == "Davis"
    proc custom(w: var CNWWriter) =
      w.writeBool(false)
      w.writeCExoString("Tackl Dummy (Cld Immune)")
    let b = parseGameObjUpdate(command(UpdName, custom))
    check b.complete
    check b.stopReason == ""
    check names(b.commands[0].fields) == ["customName"]
    check b.commands[0].fields[0].sval == "Tackl Dummy (Cld Immune)"

  test "hit points, name and party status follow the rates, before flag 0x8000":
    proc body(w: var CNWWriter) =
      w.writeFloat(1925.0'f32)
      w.writeFloat(3850.0'f32)
      w.writeShort(11'i16)
      w.writeShort(12'i16)
      w.writeShort(-1'i16)
      w.writeShort(11'i16)
      w.writeBool(false)
      w.writeCExoString("X")
      for b in [true, false, true, false, false, false, false]:
        w.writeBool(b)
      for b in [true, true, false]:
        w.writeBool(b)
    let flags = UpdRates or UpdHitPoints or UpdName or UpdPartyStatus or
                UpdCreatureFlag8000
    let u = parseGameObjUpdate(command(flags, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check names(f) == ["walkRate", "runRate", "hp.current", "c.e4", "c.e8",
                       "hp.max", "customName", "party.familiar",
                       "party.bit6Of8cc", "party.singleton", "party.isLeader",
                       "c.7d4", "c.8ac", "c.8a8", "flag8000.a", "flag8000.b",
                       "flag8000.c"]
    check f[4].ival == -1'i64
    check f[14].uval == 1'u64 and f[16].uval == 0'u64

  test "update flags 0x100000 through 0x1000000 decode in writer order":
    ## The adopted blocks from the stock creature-update reader (5c8270):
    ## visual transform, the +0x2b0 entry list, the +0x24c block, the two
    ## resref-pair lists, the flag 0x10 and 0x80000 strings, the target id,
    ## the two 10-bit fields and the associate state word. No capture
    ## carries these yet; the shapes pin the transcription.
    proc body(w: var CNWWriter) =
      w.writeInt(1'i32)               # xform.count
      w.writeInt(7'i32)               # xform.key
      w.writeInt(1'i32)               # xform.countAgain
      w.writeInt(7'i32)               # xform.entry.key
      w.writeBool(true)               # xform.identity
      w.writeWord(1'u16)              # ent.count
      w.writeByte(2'u8)               # ent.kind
      for f in [1.0'f32, 2.0'f32, 3.0'f32, 4.0'f32]:
        w.writeFloat(f)
      w.writeCExoString("")
      w.writeCExoString("hey")
      w.writeWord(354'u16)            # portrait.id
      w.writeFloat(1.0'f32)           # c.24c
      w.writeFloat(2.0'f32)           # c.250
      w.writeFloat(3.0'f32)           # c.254
      w.writeInt(5'i32)               # c.258
      w.writeBool(true)               # c.25c
      w.writeInt(6'i32)               # c.264
      w.writeInt(7'i32)               # c.268
      w.writeCExoString("q")          # c.270
      w.writeDword(1'u32)             # res.count
      w.writeCResRef("aa")
      w.writeCResRef("bb")
      w.writeDword(1'u32)             # res2.count
      w.writeCResRef("cc")
      w.writeCResRef("dd")
      w.writeBool(true)               # flag10.present
      w.writeBool(false)              # f80000: clear BOOL, one DWORD follows
      w.writeDword(0x14e5'u32)        # f80000.ref
      w.writeWord(4'u16)              # c.8cc
      w.writeByte(1'u8)               # c.8ce: no object id follows
      w.writeWord(0'u16)              # c.8d8
      w.writeByte(0'u8)               # reaction
      w.writeBool(false)              # c.6f8
      w.writeFloat(2.0'f32)
      w.writeFloat(4.0'f32)
      w.writeObjectIdServer(0x800000ab'u32)
      w.writeUnsigned(0x2ab'u64, 10)  # f200.a
      w.writeUnsigned(0x1c3'u64, 10)  # f200.b
      for s in [11'i16, 12'i16, 13'i16, 14'i16]:
        w.writeShort(s)
      w.writeWord(3'u16)              # assoc.state
      w.writeByte(1'u8)               # damageLevel
    let flags = UpdVisualTransform or UpdEntries or UpdPortrait or
                UpdFlag400000 or UpdResRefs or UpdResRefs2 or UpdFlag10 or
                UpdFlag80000 or UpdMovement or UpdRates or UpdTargetObject or
                UpdFlag200 or UpdHitPoints or UpdAssociateState or
                UpdDamageLevel
    let u = parseGameObjUpdate(command(flags, body))
    check u.complete
    check u.stopReason == ""
    check u.commands[0].decoded
    let f = u.commands[0].fields
    check names(f) == ["xform.count", "xform.key", "xform.countAgain",
                       "xform.entry.key", "xform.identity",
                       "ent.count", "ent.kind", "ent.f0", "ent.f1", "ent.f2",
                       "ent.f3", "ent.strA", "ent.strB",
                       "portrait.id",
                       "c.24c", "c.250", "c.254", "c.258", "c.25c", "c.264",
                       "c.268", "c.270",
                       "res.count", "res.a", "res.b",
                       "res2.count", "res2.a", "res2.b",
                       "flag10.present", "f80000.ref",
                       "c.8cc", "c.8ce", "c.8d8", "reaction", "c.6f8",
                       "walkRate", "runRate", "target.id", "f200.a", "f200.b",
                       "hp.current", "c.e4", "c.e8", "hp.max",
                       "assoc.state", "damageLevel"]
    check f[7].fval == 1.0'f32 and f[12].sval == "hey"
    check f[37].name == "target.id" and f[37].uval == 0xab'u64
    check f[38].uval == 0x2ab'u64 and f[39].uval == 0x1c3'u64
    check f[40].ival == 11'i64 and f[43].ival == 14'i64
    check f[44].uval == 3'u64 and f[44].name == "assoc.state"

  test "animation 9 body: the combat round's trailing same-type attacks":
    ## `WriteGameObjUpdate_UpdateObject` 0x5c9f11: a 2-bit count (the
    ## writer scans only the round's last three attacks), then per attack
    ## the target, three raw WORDs, the +0x78 nibble (4-bit WriteBYTE),
    ## a WORD, 9-bit total damage, two BOOLs and the +0x56 nibble.
    ## Wire-verified 2026-12-31 (caplive_79/81): the nibble sites are
    ## 4-bit, not BOOLs — 1-bit reads left 6 trailing bits per frame.
    proc body(w: var CNWWriter) =
      w.writeFloat(2.5'f32)
      w.writeWord(9'u16)
      w.writeUnsigned(2'u64, 2)         # anim.attackCount
      for i in 0'u32 .. 1'u32:
        w.writeObjectIdServer(0x80000ab0'u32 + i)
        w.writeWord(1'u16)              # atk.wordA (+0xa)
        w.writeWord(2'u16)              # atk.wordC (+0xc)
        w.writeWord(3'u16)              # atk.word2 (+0x2)
        w.writeUnsigned(0xa'u64, 4)     # atk.nibble78 (+0x78)
        w.writeWord(4'u16)              # atk.word7a
        w.writeUnsigned(21'u64, 9)      # atk.damage
        w.writeBool(true)               # atk.bool5c
        w.writeBool(false)              # atk.bool68
        w.writeUnsigned(0x5'u64, 4)     # atk.nibble56 (+0x56)
      w.writeByte(0'u8)                 # tail
      w.writeWord(0'u16)
    let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
    check u.complete
    check u.stopReason == ""
    check u.commands[0].decoded
    let f = u.commands[0].fields
    check names(f) == ["anim.float", "anim.wordA", "anim.attackCount",
                       "atk.target", "atk.wordA", "atk.wordC", "atk.word2",
                       "atk.nibble78", "atk.word7a", "atk.damage",
                       "atk.bool5c", "atk.bool68", "atk.nibble56",
                       "atk.target", "atk.wordA", "atk.wordC", "atk.word2",
                       "atk.nibble78", "atk.word7a", "atk.damage",
                       "atk.bool5c", "atk.bool68", "atk.nibble56",
                       "anim.byte", "anim.wordB"]
    check f[3].uval == 0xab0'u64 and f[13].uval == 0xab1'u64
    check f[9].uval == 21'u64 and f[19].uval == 21'u64
    check f[7].uval == 0xa'u64 and f[17].uval == 0xa'u64
    check f[10].uval == 1'u64 and f[11].uval == 0'u64
    check f[12].uval == 0x5'u64

  test "animation 15 body: spell head without a cast target":
    proc body(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(15'u16)
      w.writeDword(42'u32)              # cast.spell210
      w.writeObjectIdServer(0x80000333'u32)
      w.writeBool(true)                 # cast.225bit4
      w.writeByte(0'u8)                 # tail
      w.writeWord(0'u16)
    let u = parseGameObjUpdate(command(UpdCreatureAnimation, body))
    check u.complete
    check u.stopReason == ""
    let f = u.commands[0].fields
    check names(f) == ["anim.float", "anim.wordA", "cast.spell210",
                       "cast.oid810", "cast.225bit4", "anim.byte", "anim.wordB"]
    check f[2].uval == 42'u64 and f[3].uval == 0x333'u64
    check f[4].uval == 1'u64

  test "animations 18 and 0x3d: cast target as object or point":
    proc objTarget(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(18'u16)
      w.writeDword(7'u32)               # cast.spell210
      w.writeObjectIdServer(0x80000444'u32)
      w.writeBool(false)                # cast.225bit4
      w.writeByte(1'u8)                 # cast.targetKind: object
      w.writeObjectIdServer(0x80000555'u32)
      w.writeDword(9'u32)               # cast.dword218
      w.writeByte(0'u8)                 # tail
      w.writeWord(0'u16)
    let a = parseGameObjUpdate(command(UpdCreatureAnimation, objTarget))
    check a.complete
    check a.stopReason == ""
    check names(a.commands[0].fields) == ["anim.float", "anim.wordA",
        "cast.spell210", "cast.oid810", "cast.225bit4", "cast.targetKind",
        "cast.target20c", "cast.dword218", "anim.byte", "anim.wordB"]
    check a.commands[0].fields[6].uval == 0x555'u64
    check a.commands[0].fields[7].uval == 9'u64
    proc pointTarget(w: var CNWWriter) =
      w.writeFloat(1.0'f32)
      w.writeWord(0x3d'u16)
      w.writeDword(7'u32)               # cast.spell210
      w.writeObjectIdServer(0x80000444'u32)
      w.writeBool(true)                 # cast.225bit4
      w.writeByte(2'u8)                 # cast.targetKind: point
      w.writeFloat(1.0'f32)
      w.writeFloat(2.0'f32)
      w.writeFloat(3.0'f32)
      w.writeDword(11'u32)              # cast.dword218
      w.writeByte(0'u8)                 # tail
      w.writeWord(0'u16)
    let b = parseGameObjUpdate(command(UpdCreatureAnimation, pointTarget))
    check b.complete
    check b.stopReason == ""
    check names(b.commands[0].fields) == ["anim.float", "anim.wordA",
        "cast.spell210", "cast.oid810", "cast.225bit4", "cast.targetKind",
        "cast.x200", "cast.y204", "cast.z208", "cast.dword218",
        "anim.byte", "anim.wordB"]
    let bf = b.commands[0].fields
    check bf[6].fval == 1.0'f32 and bf[8].fval == 3.0'f32
    check bf[9].uval == 11'u64

  test "creature update flags outside the decoded set stop by name":
    for (flags, reason) in [(0x02000000'u32, "0x02000000"),
                            (0x04000000'u32, "0x04000000")]:
      let u = parseGameObjUpdate(command(flags, proc (w: var CNWWriter) = discard))
      check not u.complete
      check u.stopReason == "update flags " & reason & " not decoded"
    let mixed = parseGameObjUpdate(command(UpdPortrait or 0x02000000'u32,
                                           proc (w: var CNWWriter) = discard))
    check mixed.stopReason == "update flags 0x02000000 not decoded"
    let other = parseGameObjUpdate(command(UpdPortrait,
                                           proc (w: var CNWWriter) = discard, typ = 9'u8))
    ## Placeables joined the door/item header carve-out (the combat-run
    ## updates header 0xFFFFFFF7): unknown flag bits carry no body, so
    ## the walk proceeds into the blocks — the empty body truncates on
    ## the portrait read instead of naming the flags.
    check not other.complete
    check other.stopReason == "truncated: CNW message body overflow"

suite "GameObjUpdate creature appearance flags":
  # Mask 0x2383 in the stock writer's emission order: 0x1, 0x2, 0x80, the 0x100
  # slot/model list, 0x2000, then the 0x200 inventory list with a 'D' and a 'U'
  # entry; a destroy command follows.  No narrow fields, so the bit byte is 0x60.
  const withLists = "500501430000005005ffffffff83232a0007100102012c01100000" &
                    "d800ffffffff02442c01000002000000" &
                    "552d0100001000000003000000000000000044052c01008090"

  test "appearance words, bytes, equipment list and inventory list":
    let u = parseGameObjUpdate(fromHex(withLists))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 2
    let c = u.commands[0]
    check c.kind == ockAppearance and c.decoded and c.flags == 0x2383'u32
    check c.fields.len == 20
    check c.fields[0].name == "app1.word" and c.fields[0].uval == 42'u64
    check c.fields[1].name == "app2.byte" and c.fields[1].uval == 7'u64
    check c.fields[2].name == "app80.word" and c.fields[2].uval == 272'u64
    check c.fields[3].name == "equip.changed" and c.fields[3].uval == 2'u64
    check c.fields[4].name == "equip.part" and c.fields[4].uval == 1'u64
    check c.fields[5].name == "equip.model" and c.fields[5].uval == 300'u64
    check c.fields[6].uval == 16'u64
    check c.fields[7].name == "equip.model" and c.fields[7].uval == 0'u64
    check c.fields[8].name == "app2000.word" and c.fields[8].uval == 216'u64
    check c.fields[9].kind == ofkInt and c.fields[9].ival == -1'i64
    check c.fields[10].name == "inventory.count" and c.fields[10].uval == 2'u64
    check c.fields[11].kind == ofkString and c.fields[11].sval == "D"
    check c.fields[12].name == "inventory.item" and c.fields[12].uval == 0x12C'u64
    check c.fields[13].name == "inventory.slotFlags" and c.fields[13].uval == 2'u64
    check c.fields[14].sval == "U"
    check c.fields[15].uval == 0x12D'u64
    check c.fields[16].uval == 16'u64
    check c.fields[17].name == "inventory.byte" and c.fields[17].uval == 3'u64
    check c.fields[18].name == "xform.count" and c.fields[18].ival == 0'i64
    check c.fields[19].name == "xform.countAgain" and c.fields[19].ival == 0'i64
    check u.commands[1].kind == ockDestroy and u.commands[1].decoded
    check u.commands[1].fields[0].name == "gone" and u.commands[1].fields[0].uval == 1'u64

test "inventory slot add: a cut-off item record is reported as truncated":
  # Base item 16 has 19 part words; the frame ends inside the first.
  const slotAdd = "5005011f0000005005ffffffff000201412c0100800200000010000000060060"
  let u = parseGameObjUpdate(fromHex(slotAdd))
  check not u.complete
  check u.stopReason.startsWith("truncated")
  check u.commands[0].fields[^1].name == "item.part"

  test "live frame: inventory slot add item record decodes up to the next command":
    let u = parseGameObjUpdate(fromHex(capSelfAppearance))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 3
    let c = u.commands[1]
    check c.decoded and c.kind == ockAppearance and c.flags == 0xFFFF'u32
    let f = c.fields
    let e = fieldIndex(f, "equip.changed")
    check f[e].uval == 19'u64
    for i, v in [1, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1, 1, 0, 0, 1, 1, 0]:
      check f[e + 1 + i].name == "equip.model" and f[e + 1 + i].uval == v.uint64
    check f[e + 20].name == "app2000.word" and f[e + 20].uval == 216'u64
    let b = fieldIndex(f, "item.base")
    check b > 0
    check f[b].uval == 16'u64
    for i, v in [6, 6, 16, 16, 4, 4, 17, 50, 0, 1, 1, 1, 1, 1, 0, 0, 1, 1, 0]:
      check f[b + 1 + i].name == "item.part" and f[b + 1 + i].uval == v.uint64
    for i, v in [0x0B, 0x0F, 0x0B, 3, 2, 0x0B]:
      check f[b + 20 + i].name == "item.color" and f[b + 20 + i].uval == v.uint64
    check f[b + 26].name == "item.layeredColor" and f[b + 26].uval == 255'u64
    check f[b + 139].name == "item.layeredColor" and f[b + 139].uval == 255'u64
    check f[b + 140].name == "xform.count" and f[b + 140].ival == 0
    check f[b + 142].name == "item.armorWord" and f[b + 142].uval == 0
    check f[b + 143].name == "item.hasLocalizedName" and f[b + 143].uval == 1
    check f[b + 144].name == "item.name.strRef" and f[b + 144].uval == 12902'u64
    check f[b + 145].name == "item.flag358" and f[b + 145].uval == 1
    check f[b + 146].name == "item.cost" and f[b + 146].uval == 1
    check f[b + 147].name == "item.dword44c" and f[b + 147].uval == 1
    check f[b + 152].name == "item.int2b0" and f[b + 152].ival == 0
    check f[b + 153].name == "item.text2b8" and f[b + 153].sval == ""
    check f[b + 154].name == "item.props.count" and f[b + 154].uval == 0
    check f[b + 156].name == "item.literal" and f[b + 156].uval == 255'u64
    check f.len == b + 165
    let up = u.commands[2]
    check up.kind == ockUpdate and up.decoded and up.flags == 0x3967'u32
    check up.id == 0x7FFFFFFF'u32
    let g = up.fields
    check g[0].name == "pos.x" and g[0].fval == 72.0'f32
    check g[1].fval == 8.0'f32
    check abs(g[2].fval - 5.0'f32) < 0.01'f32
    check g[3].uval == 0'u64 and g[4].fval == 0.0'f32
    check g[5].uval == 0'u64
    check g[6].name == "portrait.id" and g[6].uval == PortraitCustomMale.uint64
    check g[7].name == "portrait.resRef" and g[7].sval == "po_hu_m_19_"
    check g[8].name == "anim.float" and g[8].fval == 1.0'f32
    check g[9].name == "anim.wordA" and g[9].uval == 1'u64
    check g[10].uval == 0'u64 and g[11].uval == 0'u64
    check g[12].name == "c.8cc" and g[12].uval == 0xFFFF'u64
    check g[13].uval == 0'u64 and g[14].uval == 0'u64
    check g[15].name == "reaction" and g[15].uval == 0'u64
    check g[16].kind == ofkBool and g[16].uval == 0'u64
    check g[17].name == "walkRate" and g[17].fval == 1925.0'f32
    check g[18].name == "runRate" and g[18].fval == 3850.0'f32
    check g[19].name == "damageLevel" and g[19].uval == 0'u64
    check g[20].name == "sheet.wordD20" and g[20].uval == 6'u64
    check g[21].sval == "" and g[22].sval == ""
    check g[23].uval == 0'u64
    check g[24].ival == 15 and g[25].ival == 50
    check g[26].uval == 1'u64 and g[27].uval == 0'u64
    check g[28].name == "class.count" and g[28].uval == 1'u64
    check g[29].name == "class.id" and g[29].uval == 0'u64
    check g[30].name == "class.level" and g[30].uval == 1'u64
    check g[31].name == "c.8f4" and g[31].uval == 0x7F000000'u64
    check g[32].uval == 0'u64 and g[33].uval == 0'u64
    check g[34].uval == 0'u64
    check g[35].name == "takesCommands" and g[35].uval == 1'u64
    check g.len == 36

  test "item record: model types without parts":
    # base item 4 is made up here; only its ModelType matters.
    for (modelType, words, colors) in [(0'u8, 1, 0), (1'u8, 1, 6), (2'u8, 3, 0)]:
      let table = [BaseModelType(base: 4, modelType: modelType)]
      proc item(w: var CNWWriter) =
        w.writeDword(4)
        for i in 1 .. words:
          w.writeWord(uint16(7 + i))
        for i in 1 .. colors:
          w.writeByte(i.uint8)
        if modelType == 2:
          w.writeByte(0x5a'u8)          # item.byte45a, wire-verified on caplive_14
        itemState(w, localizedName = true, props = 0)
      let u = parseGameObjUpdate(slotAdd(item), table)
      check u.complete
      check u.stopReason == ""
      check u.commands.len == 2 and u.commands[1].kind == ockDestroy
      let f = u.commands[0].fields
      let b = fieldIndex(f, "item.base")
      check f[b + 1].name == "item.model" and f[b + 1].uval == 8'u64
      check f[b + words].name == "item.model"
      if colors > 0:
        check f[b + 2].name == "item.color" and f[b + 7].uval == 6'u64
      if modelType == 2:
        check f[b + 1 + words].name == "item.byte45a" and
          f[b + 1 + words].uval == 0x5a'u64
      check f.len == b + 1 + words + colors + 24 +
        (if modelType == 2: 1 else: 0)

  test "item record: custom name, properties and an unknown model type":
    proc item(w: var CNWWriter) =
      w.writeDword(4)
      w.writeWord(9)
      itemState(w, localizedName = false, props = 2)
    let u = parseGameObjUpdate(slotAdd(item), [BaseModelType(base: 4, modelType: 0)])
    check u.complete
    let f = u.commands[0].fields
    let b = fieldIndex(f, "item.base")
    check f[b + 4].name == "item.hasLocalizedName" and f[b + 4].uval == 0
    check f[b + 5].name == "item.customName" and f[b + 5].sval == "cloak"
    check f[b + 15].name == "item.props.count" and f[b + 15].uval == 2
    check f[b + 16].uval == 10'u64 and f[b + 17].uval == 11'u64 and
      f[b + 18].uval == 12'u64 and f[b + 19].uval == 1'u64
    check f[b + 20].uval == 20'u64 and f[b + 23].uval == 2'u64
    check f[^9].name == "item.literal"
    let v = parseGameObjUpdate(slotAdd(item))
    check not v.complete
    check v.stopReason == "item base 4 model type unknown"

  test "live frame: class 20 (commoner) sheet is bare; the enter stream decodes whole":
    ## caplive enter frame (2026-12-31 bait run): the shopkeep's class
    ## sheet carries class 20, level 1 — the writer emits no extra bytes
    ## for commoners, and with the bare entry the whole frame decodes.
    let u = parseGameObjUpdate(fromHex(capCast1Enter))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 6
    var sheet: ObjCommand
    for c in u.commands:
      if fieldIndex(c.fields, "class.count") >= 0:
        sheet = c
    check sheet.kind == ockUpdate and sheet.decoded
    check sheet.objType == GouTypeCreature and sheet.id == 0x221'u32
    let i = fieldIndex(sheet.fields, "class.count")
    check sheet.fields[i].uval == 1'u64
    check sheet.fields[i + 1].name == "class.id" and sheet.fields[i + 1].uval == 20'u64
    check sheet.fields[i + 2].name == "class.level" and sheet.fields[i + 2].uval == 1'u64
    check fieldIndex(sheet.fields, "class.school") < 0
    check fieldIndex(sheet.fields, "class.domain1") < 0

  test "live frame: the A item create body, four-field props, and the item U walk":
    ## Standalone `A` type-6 create (2026-12-31 bait run): base item 199
    ## (craft_magicrod, ModelType 2) — three model words, byte45a, an
    ## empty transform, the localized name "Rod of Change" and two props
    ## in the writer's four-field shape (WORDs +0x0/+0x2/+0x6, BYTE +0x9;
    ## 5a2a08-5a2a7b). The follow-up item `U` (complement header
    ## 0xFFFFFFF3) decodes the writer's whole non-creature walk
    ## (WriteGameObjUpdate_UpdateObject 5c7510, returns for non-creatures
    ## at 5c7b1a): position, facing, transform, entries, portrait
    ## 0xFFFF + resref, the +0x24c block, resref lists, the flag10
    ## block as FIVE BOOLs (items take the writer's 5c8886
    ## transition-null reputation walk, live-area sub-variant 5ca14b)
    ## and the 0x80000 name (the localized item takes the writer's set-
    ## BOOL locstring path; the custom-named one clear BOOL + CExoString,
    ## 5c8f8f — both variants wire-verified in this one frame). The
    ## second `A`/`U` pair (base 75 spellscroll,
    ## custom name) decodes too — before 0.32.11 the second `U` stopped
    ## at the transform guard because the parser read one flag10 BOOL
    ## where the writer sent five, shifting every later bit read (the
    ## kind bit landed on the previous create's flag450 and read
    ## "vector"). The frame holds a THIRD item create+update (base 36,
    ## id 0x22e, 0.32.12): its `A` localized name is the writer's
    ## *0xa0-null path — a bare strRef dword 90890 with NO hasStrRef bit
    ## (the speculative bit the parser eats is the record's flag358; the
    ## bit ledger closes only with the bare form). 0.32.19 closes the
    ## fragment: the per-site bare-name search also decodes U3's flag10
    ## as the *0xa0-null ZERO body (no flag10 bits) and its 0x80000 as
    ## the bare strRef dword — the frame decodes whole, which decides
    ## the fragment's open question: the update sends the name bare too.
    let u = parseGameObjUpdate(fromHex(capCast3Item))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 6
    let it = u.commands[0]
    check it.kind == ockCreate and it.decoded and it.objType == GouTypeItem
    check it.id == 0x235'u32
    let f = it.fields
    check f[0].name == "item.base" and f[0].uval == 199'u64
    check f[1].name == "item.model" and f[1].uval == 11'u64
    check f[4].name == "item.byte45a" and f[4].uval == 0'u64
    check f[5].name == "xform.count" and f[5].uval == 0'u64
    check f[7].name == "item.hasLocalizedName" and f[7].uval == 1'u64
    check f[8].sval == "Rod of Change"
    check f[9].name == "item.flag358" and f[9].uval == 1'u64
    check f[10].name == "item.cost" and f[10].uval == 56926'u64
    check fieldIndex(f, "item.props.count") == 18
    check f[19].name == "item.prop.word0" and f[19].uval == 15'u64
    check f[21].name == "item.prop.word6" and f[21].uval == 10'u64
    check f[22].name == "item.prop.byte9" and f[22].uval == 0'u64
    check f[27].name == "item.byte348"
    check f[28].name == "item.literal" and f[28].uval == 255'u64
    let up = u.commands[1]
    check up.kind == ockUpdate and up.decoded
    check up.objType == GouTypeItem and up.id == 0x235'u32
    check fieldIndex(up.fields, "portrait.id") == 8
    check up.fields[8].uval == 65535'u64
    check fieldIndex(up.fields, "flag10.faction") == 20
    check up.fields[20].uval == 1'u64
    check fieldIndex(up.fields, "f80000.name") == 25
    check up.fields[25].sval == "Rod of Change"
    let it2 = u.commands[2]
    check it2.kind == ockCreate and it2.decoded and it2.objType == GouTypeItem
    check it2.id == 0x231'u32
    let g = it2.fields
    check g[0].name == "item.base" and g[0].uval == 75'u64
    check g[1].name == "item.model" and g[1].uval == 1'u64
    check g[4].name == "item.hasLocalizedName" and g[4].uval == 0'u64
    check g[5].sval == "Deeper Darkness"
    let up2 = u.commands[3]
    check up2.kind == ockUpdate and up2.decoded
    check up2.objType == GouTypeItem and up2.id == 0x231'u32
    check up2.fields.len == 26
    check fieldIndex(up2.fields, "orient.flag") == 3
    check up2.fields[3].uval == 0'u64
    check fieldIndex(up2.fields, "portrait.id") == 8
    check up2.fields[8].uval == 65535'u64
    check fieldIndex(up2.fields, "f80000.customName") == 25
    check up2.fields[25].sval == "Deeper Darkness"
    let it3 = u.commands[4]
    check it3.kind == ockCreate and it3.decoded
    check it3.objType == GouTypeItem and it3.id == 0x22e'u32
    let h = it3.fields
    check h[0].name == "item.base" and h[0].uval == 36'u64
    check h[1].name == "item.model" and h[1].uval == 5'u64
    # the bare name: no hasLocalizedName field at all — the dword raw
    check h[4].name == "item.name.strRef" and h[4].uval == 90890'u64
    check h[5].name == "item.flag358" and h[5].uval == 1'u64
    check h[6].name == "item.cost" and h[6].uval == 90251'u64
    check h[7].name == "item.dword44c" and h[7].uval == 1'u64
    check h[14].name == "item.props.count" and h[14].uval == 0'u64
    check h[16].name == "item.literal" and h[16].uval == 255'u64
    check h.len == 25
    let up3 = u.commands[5]
    check up3.kind == ockUpdate and up3.decoded
    check up3.objType == GouTypeItem and up3.id == 0x22e'u32
    check fieldIndex(up3.fields, "orient.flag") == 3
    check up3.fields[3].uval == 0'u64
    check fieldIndex(up3.fields, "portrait.id") == 8
    check up3.fields[8].uval == 65535'u64
    # flag10's ZERO shape here (the *0xa0-null body): no flag10 fields
    # at all, and the 0x80000 site reads the bare strRef dword.
    check fieldIndex(up3.fields, "f80000.ref") == 20
    check up3.fields[20].uval == 90890'u64
    check u.complete and u.stopReason == ""

  test "live frame: vermin sheet (class 26) closes its ledger (attack run)":
    ## Attack-bait 2 run, 2026-12-31: the beetle that spawned mid-walk
    ## (strRef 12405, the area's NW_BEETLESP point). Its full sheet `U`
    ## 0x3967 stops the pre-0.32.14 parser on "class 26 is not in the
    ## class layout table"; with the bare vermin row the frame decodes to
    ## its exact end — the bit ledger closes, wire-verifying class 26
    ## (classes.2da row 26, no school/domain bytes).
    let u = parseGameObjUpdate(fromHex(capAtkVerminSheet))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 4
    let a = u.commands[1]
    check a.kind == ockCreate and a.decoded and a.objType == GouTypeCreature
    check a.id == 0x783'u32
    let p = u.commands[2]
    check p.kind == ockAppearance and p.decoded
    let up = u.commands[3]
    check up.kind == ockUpdate and up.decoded and up.id == 0x783'u32
    check up.flags == 0x3967'u32
    let f = up.fields
    let ci = fieldIndex(f, "class.id")
    check ci > 0
    check f[ci].uval == 26'u64
    check f[ci + 1].name == "class.level" and f[ci + 1].uval == 1'u64

  test "live frame: creature vector orientation, lock and the anim-9 attack body (combat run)":
    ## Combat-bait run, 2026-12-31: the beetle 0x783 closing on its
    ## target mid-fight. Wire-verifies the creature orientation vector
    ## branch (uobj_abs 5c764c), the lock pair, and animation 9's
    ## combat-round attack body (attackCount 1, the swing animation 14,
    ## damage 0 — a miss) on live bytes for the first time.
    let u = parseGameObjUpdate(fromHex(capCbtBeetleVectorAttack))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockUpdate and c.decoded and c.objType == GouTypeCreature
    check c.id == 0x783'u32 and c.flags == 0x7'u32
    let f = c.fields
    check fieldIndex(f, "orientationIsVector") == 3
    check f[3].uval == 1'u64
    check abs(f[4].fval - 0.95286'f32) < 0.001'f32
    check fieldIndex(f, "orientationLocked") == 7
    check f[7].uval == 1'u64
    check fieldIndex(f, "lockTarget") == 8
    check f[8].uval == 541'u64
    check fieldIndex(f, "anim.wordA") == 10
    check f[10].uval == 9'u64
    check fieldIndex(f, "anim.attackCount") == 11
    check f[11].uval == 1'u64
    check fieldIndex(f, "atk.target") == 12
    check f[12].uval == 541'u64
    check fieldIndex(f, "atk.wordA") == 13
    check f[13].uval == 14'u64
    check fieldIndex(f, "atk.damage") == 18
    check f[18].uval == 0'u64

  test "live frame: the creature 0x4 tail walks after the vfx block (combat run)":
    ## The tackle dummy 0x787's flags-0xF update. Pins the creature-U block
    ## order: the 0x4 head (float + animation word) writes before the 0x8
    ## looping-vfx block (writer 5c8790 exits to the 0x8 test at 5c77e5),
    ## and the 0x4 tail (sentinel byte + path count) is emitted by the
    ## creature-only section (5c8270) only after 0x8/0x10/0x80000 — the
    ## old head-adjacent tail read the vfx bytes as a path count (0x4100
    ## overflow). The 3 leading bit-buffer bits encode the final byte's
    ## bit count (4), so the ledger closes at 12 bits.
    let u = parseGameObjUpdate(fromHex(capCbtDummyVfxOrder))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockUpdate and c.decoded and c.objType == GouTypeCreature
    check c.id == 0x787'u32 and c.flags == 0xF'u32
    let f = c.fields
    check fieldIndex(f, "anim.wordA") == 7
    check f[7].uval == 0'u64
    check fieldIndex(f, "vfx.count") == 8
    check f[8].uval == 1'u64
    check fieldIndex(f, "vfx.id") == 10
    check f[10].uval == 0xb6'u64
    check fieldIndex(f, "xform.count") == 11
    check f[11].ival == 1'i64
    check fieldIndex(f, "xform.f4") == 16
    check abs(f[16].fval - 1.0'f32) < 0.001'f32
    check abs(f[25].fval) < 0.001'f32            # slot 3: all zero
    check abs(f[43].fval - 1.0'f32) < 0.001'f32  # slot 9
    check fieldIndex(f, "anim.byte") == 46
    check f[46].uval == 0'u64
    check fieldIndex(f, "anim.wordB") == 47
    check f[47].uval == 0'u64

  test "live frame: the placeable create and update decode whole (combat run)":
    ## A type-9 create (`CreateNewLastUpdateObject` placeable branch
    ## 5cbf20 + AddPlaceableAppearanceToMessage 5a25e0) and its full
    ## update (flags 0xFFFFFFF7, header noise above the emitted blocks —
    ## the non-creature carve-out). The writer sends the reputation BOOL,
    ## the +0x538 BYTE, two appearance WORDs, a render-as-object id
    ## behind a set BOOL, six + two BOOLs, and the transform; the update
    ## carries a custom portrait resref and its flag10 walks five (the
    ## *0x38-null branch), f80000 a set BOOL + strRef.
    let u = parseGameObjUpdate(fromHex(capCbtPlaceableWhole))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 2
    let plc = u.commands[0]
    check plc.kind == ockCreate and plc.decoded and plc.objType == GouTypePlaceable
    check plc.id == 0x7CC'u32
    let f = plc.fields
    check f[0].name == "plc.name.strRef" and f[0].uval == 40108'u64
    check fieldIndex(f, "plc.byte538") == 1
    check f[1].uval == 5'u64
    check fieldIndex(f, "plc.factionMismatch") == 2
    check f[2].uval == 1'u64
    check fieldIndex(f, "plc.appearance") == 3
    check f[3].uval == 200'u64
    check fieldIndex(f, "plc.wordD8") == 4
    check fieldIndex(f, "plc.objectId") == 5
    check f[5].uval == 0x7F000000'u64 and 0x7F000000'u64 ==
        (f[5].uval and not ObjectIdListTypeFlag)
    check fieldIndex(f, "plc.boolFc") == 6
    check f[6].uval == 1'u64
    check fieldIndex(f, "plc.bool4f4") == 11
    check f[11].uval == 0'u64
    check fieldIndex(f, "plc.hasLocText") == 12
    check f[12].uval == 1'u64
    check fieldIndex(f, "plc.lightOn") == 13
    check fieldIndex(f, "xform.count") == 14
    check f[14].ival == 0'i64
    let up = u.commands[1]
    check up.kind == ockUpdate and up.decoded
    check up.objType == GouTypePlaceable and up.id == 0x7CC'u32
    check up.flags == 0xFFFFFFF7'u32
    let g = up.fields
    check abs(g[0].fval - 75.76'f32) < 0.01'f32
    check fieldIndex(g, "orient.flag") == 3
    check g[3].uval == 0'u64
    check abs(g[4].fval - 270.0'f32) < 0.01'f32
    check fieldIndex(g, "portrait.id") == 8
    check g[8].uval == 65535'u64
    check fieldIndex(g, "portrait.resRef") == 9
    check g[9].sval == "PO_PLC_B04_"
    check fieldIndex(g, "anim.float") == 20
    check abs(g[20].fval - 1.0'f32) < 0.001'f32
    check fieldIndex(g, "flag10.faction") == 22
    check fieldIndex(g, "flag10.484") == 26
    check g[26].uval == 1'u64
    check fieldIndex(g, "f80000.name.strRef") == 27
    check g[27].uval == 40108'u64

  test "item flag10: per-site five/six walks and the mask search":
    ## The 0x800 block branches on the item's *0x38 getter (writer
    ## 5c8889): null → the 5c9793 five-BOOL walk, non-null → the 5c8886
    ## six-BOOL reputation walk (faction, +0x464, +0x41c==1, +0x420==1,
    ## +0x484, r13 = 1 at 5c8951 or LookupTarget!=null via 5ca2c2). The
    ## choice is wire-invisible and per object, so parseGameObjUpdate
    ## searches per-site assignments and keeps the run that decodes
    ## furthest — a mixed frame needs one site five and the next six,
    ## which no global variant decodes (attack2/atk_1 2027-01-01: the
    ## spurious "GUI panel 0x72" inside "Grand Rejuvenation Stone").
    proc bodyFive(w: var CNWWriter) =
      for i in 0 .. 4:
        w.writeBool(false)            # flag10: five-BOOL walk
      w.writeBool(true)               # f80000: set BOOL
      w.writeBool(false)              # locstring: inline text
      w.writeCExoString("abc")
    let five = parseGameObjUpdate(command(
        UpdFlag10 or UpdFlag80000, bodyFive, typ = GouTypeItem))
    check five.complete
    check fieldIndex(five.commands[0].fields, "flag10.484") == 4
    check fieldIndex(five.commands[0].fields, "f80000.name") == 5
    proc bodySix(w: var CNWWriter) =
      for i in 0 .. 4:
        w.writeBool(false)            # flag10: six-BOOL walk
      w.writeBool(true)               # r13
      w.writeBool(true)               # f80000: set BOOL
      w.writeBool(false)              # locstring: inline text
      w.writeCExoString("abc")
    let six = parseGameObjUpdate(command(
        UpdFlag10 or UpdFlag80000, bodySix, typ = GouTypeItem))
    check six.complete
    check fieldIndex(six.commands[0].fields, "flag10.r13") == 5
    check six.commands[0].fields[5].uval == 1'u64
    check fieldIndex(six.commands[0].fields, "f80000.name") == 6
    proc mixedBody(w: var CNWWriter) =
      updateHead(w, UpdFlag10 or UpdFlag80000, GouTypeItem)
      bodyFive(w)
      updateHead(w, UpdFlag10 or UpdFlag80000, GouTypeItem)
      bodySix(w)
    var mw = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    mixedBody(mw)
    let u = parseGameObjUpdate(mw.finish())
    check u.complete
    check u.commands.len == 2
    check u.commands[1].fields[5].name == "flag10.r13"
    check u.commands[1].fields[6].name == "f80000.name"

  test "item record: the localized name as a bare strRef dword (*0xa0-null path)":
    ## The writer's 5c9eb3 sends no hasStrRef bit; the speculative read's
    ## "length" outruns the small message's body and the parser takes the
    ## bare form, leaving the bit for the next field.
    proc item(w: var CNWWriter) =
      w.writeDword(4)
      w.writeWord(9)
      w.writeInt(0)                   # transform count
      w.writeInt(0)                   # count again
      w.writeBool(true)               # hasLocalizedName
      w.writeDword(90890'u32)         # the bare strRef, no hasStrRef bit
      w.writeBool(false)              # flag358 — a set bit would read as
                                      # hasStrRef=1 (full form wins; the
                                      # two are then indistinguishable)
      w.writeDword(1)
      w.writeDword(1)
      for i in 1 .. 4:
        w.writeBool(false)
      w.writeInt(0)
      w.writeCExoString("")
      w.writeByte(0)
      w.writeByte(0)
      w.writeByte(0xff)
      for i in 1 .. 8:
        w.writeByte(0)
    let u = parseGameObjUpdate(slotAdd(item),
                               [BaseModelType(base: 4, modelType: 0)])
    check u.complete
    let f = u.commands[0].fields
    let b = fieldIndex(f, "item.base")
    check f[b + 4].name == "item.hasLocalizedName" and f[b + 4].uval == 1'u64
    check f[b + 5].name == "item.name.strRef" and f[b + 5].uval == 90890'u64
    check f[b + 6].name == "item.flag358" and f[b + 6].uval == 0'u64

  test "item update 0x80000: a clear BOOL's dword is text or a bare strRef":
    ## The writer's 5c8f8f custom name against the *0xa0-null bare dword;
    ## a length that outruns the body decides (bait run 2026-12-31).
    proc bodyRef(w: var CNWWriter) =
      w.writeBool(false)
      w.writeDword(0xF0001234'u32)
    let r = parseGameObjUpdate(command(UpdFlag80000, bodyRef, typ = GouTypeItem))
    check r.complete
    check r.commands[0].decoded
    check fieldIndex(r.commands[0].fields, "f80000.ref") == 0
    check r.commands[0].fields[0].uval == 0xF0001234'u64
    proc bodyText(w: var CNWWriter) =
      w.writeBool(false)
      w.writeCExoString("nn")
    let t = parseGameObjUpdate(command(UpdFlag80000, bodyText, typ = GouTypeItem))
    check t.complete
    check t.commands[0].decoded
    check fieldIndex(t.commands[0].fields, "f80000.customName") == 0
    check t.commands[0].fields[0].sval == "nn"

  test "f80000 partner shapes: the flip mask swaps set/clear on one dword":
    ## The set and clear shapes share the strRef/custom dword bytes and
    ## differ only in bits (set+strRef 3, set+custom 2, clear 1), so a
    ## shifted decode cannot tell them apart by bytes — the caller's
    ## flip mask decodes the partner of the wire shape as the repair
    ## lever for frames whose ledger closes only under the opposite
    ## shape (cbt_1/atk_1 tails 2027-01-01).
    var sites = 0
    var f8s = 0
    var mvs = 0
    proc bodySet(w: var CNWWriter) =
      w.writeBool(true)               # f80000: set BOOL
      w.writeBool(true)               # locstring: strRef
      w.writeBool(false)              # noise bit
      w.writeDword(0xF0001234'u32)
    let wireSet = parseGameObjUpdateImpl(
        command(UpdFlag80000, bodySet, typ = GouTypeItem),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 0'u64, f8s, 0'u64, mvs)
    check wireSet.complete
    check fieldIndex(wireSet.commands[0].fields, "f80000.name.strRef") == 0
    let flipSet = parseGameObjUpdateImpl(
        command(UpdFlag80000, bodySet, typ = GouTypeItem),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 1'u64, f8s, 0'u64, mvs)
    check fieldIndex(flipSet.commands[0].fields, "f80000.ref") == 0
    check flipSet.commands[0].fields[0].uval == 0xF0001234'u64
    check not flipSet.complete          # two bits short of the ledger
    proc bodyClear(w: var CNWWriter) =
      w.writeBool(false)              # f80000: clear BOOL
      w.writeDword(0xF0005678'u32)
    let wireClear = parseGameObjUpdateImpl(
        command(UpdFlag80000, bodyClear, typ = GouTypeItem),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 0'u64, f8s, 0'u64, mvs)
    check wireClear.complete
    check fieldIndex(wireClear.commands[0].fields, "f80000.ref") == 0
    let flipClear = parseGameObjUpdateImpl(
        command(UpdFlag80000, bodyClear, typ = GouTypeItem),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 1'u64, f8s, 0'u64, mvs)
    check fieldIndex(flipClear.commands[0].fields, "f80000.name.strRef") == 0
    check flipClear.commands[0].fields[0].uval == 0xF0005678'u64
    check not flipClear.complete        # two bits over the ledger

  test "f80000 none shape: the writes-nothing path (writer 5c992c)":
    ## The *0xa0-null, *0x78-null, *0x38-null case emits nothing for the
    ## flag — the empty body closes only under shape 2.
    var sites = 0
    var f8s = 0
    var mvs = 0
    proc bodyEmpty(w: var CNWWriter) =
      discard
    let none = parseGameObjUpdateImpl(
        command(UpdFlag80000, bodyEmpty, typ = GouTypePlaceable),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 2'u64, f8s, 0'u64, mvs)
    check none.complete
    check none.commands[0].decoded
    check none.commands[0].fields.len == 0

  test "flag10 zero shape: the *0xa0-null body the writer skips (5c9793)":
    ## The five-BOOL walk opens on the *0xa0 getter; when it is null the
    ## writer emits nothing for flag 0x10 — five bits lighter than the
    ## all-five pass on the same bytes.
    var sites = 0
    var f8s = 0
    var mvs = 0
    proc bodyEmpty(w: var CNWWriter) =
      discard
    let base = parseGameObjUpdateImpl(
        command(UpdFlag10, bodyEmpty, typ = GouTypePlaceable),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 0'u64, f8s, 0'u64, mvs)
    check not base.complete             # five BOOLs read past the body
    let zero = parseGameObjUpdateImpl(
        command(UpdFlag10, bodyEmpty, typ = GouTypePlaceable),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        2'u64, sites, 0'u64, f8s, 0'u64, mvs)
    check zero.complete
    check zero.commands[0].decoded
    check zero.commands[0].fields.len == 0
    check sites == 1                    # the site counts structurally

  test "non-creature movement: the writer's single +0x460 BOOL, forced per mv site":
    ## The writer's 0x40 path branches on the *0x78 transition getter
    ## for every type (5c7dc8): null sends nothing, non-null writes ONE
    ## BOOL (5c7df0) and non-creatures are done. The full path-state
    ## block is creature-only (5c8a6e). The mv per-site force therefore
    ## selects the single +0x460 BOOL for items and placeables — the
    ## 6-byte block the 0.32.17 model forced has no writer counterpart.
    var sites = 0
    var f8s = 0
    var mvs = 0
    proc bodyMv(w: var CNWWriter) =
      w.writeBool(false)
    let skip = parseGameObjUpdateImpl(
        command(UpdMovement, bodyMv, typ = GouTypePlaceable),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 0'u64, f8s, 0'u64, mvs)
    check not skip.complete             # the BOOL bit reads as a letter
    let forced = parseGameObjUpdateImpl(
        command(UpdMovement, bodyMv, typ = GouTypePlaceable),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 0'u64, f8s, 1'u64, mvs)
    check forced.complete
    let f = forced.commands[0].fields
    check fieldIndex(f, "movement.bool460") == 0 and f[0].uval == 0'u64

  test "creature movement keeps the full path-state block":
    ## The creature-only section writes the block the non-creature path
    ## never does (writer 5c8a6e-5c8ad3) — unchanged by the 0.32.18
    ## shape fix.
    var sites = 0
    var f8s = 0
    var mvs = 0
    proc bodyCreature(w: var CNWWriter) =
      w.writeWord(0x0E57'u16)
      w.writeByte(0x02'u8)
      w.writeWord(0x3030'u16)
      w.writeByte(0x64'u8)
      w.writeBool(false)
      w.writeDword(0x7F000001'u32)
    let u = parseGameObjUpdateImpl(
        command(UpdMovement, bodyCreature, typ = GouTypeCreature),
        KnownBaseModelTypes, KnownClassLayouts, KnownBeamVfx,
        0'u64, sites, 0'u64, f8s, 0'u64, mvs)
    check u.complete
    let f = u.commands[0].fields
    check fieldIndex(f, "c.8cc") == 0 and f[0].uval == 0x0E57'u64
    check f[1].name == "c.8ce" and f[1].uval == 0x02'u64
    check f[4].name == "c.6f8" and f[4].uval == 0'u64
    check f[5].name == "c.8d0" and f[5].uval == 0x7F000001'u64

  test "live frame: cbt_1 combat-round start decodes whole (0.32.18 shapes)":
    ## The frame that anchored WP5's ledger hunt since 0.32.13. It closes
    ## only under the writer-true shapes re-walked this session: the
    ## flag10 five-BOOL walk's *0xa0-null ZERO body (5c9793 — three of
    ## its twelve U sites carry no flag10 bits at all), the f80000
    ## writes-nothing path beside the flip, the movement gate as the
    ## writer's single +0x460 BOOL (5c7dc8) for non-creatures, and the
    ## `W` WorkRemaining terminator (5a4dc0) closing the stream —
    ## 'W' + two raw counter bytes after the last placeable U. The
    ## production search (shallow sweep improving, then the deep 3-5
    ## site flag10 tiers) finds the assignment: zero sites 0/8/9, six
    ## sites 1/2, everything else base. cbt_1 == atk_1 by md5.
    let u = parseGameObjUpdate(fromHex(capCbtRoundStart))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 25
    # the tail: four placeable create+U pairs, then the W terminator
    check u.commands[22].objType == GouTypePlaceable and
        u.commands[22].id == 0x21C'u64
    check u.commands[23].letter == LUpdate and
        u.commands[23].id == 0x21C'u64
    check fieldIndex(u.commands[23].fields, "portrait.id") != -1
    let pid = u.commands[23].fields[fieldIndex(u.commands[23].fields,
        "portrait.id")].uval
    check pid == 397'u64
    check u.commands[24].letter == LWorkRemaining
    check u.commands[24].fields.len == 2
    check u.commands[24].fields[0].uval == 0x0E'u64
    check u.commands[24].fields[1].uval == 0x0E'u64

  test "item create bare name: the *0xa0-null body the writer skips":
    ## The writer's bare-strRef name path (bait run 0.32.12, cast_4
    ## 2027-01-01): no hasLocalized BOOL, no name bits at all — the
    ## strRef dword raw, two raw bytes and two bits lighter than the
    ## BOOL-led forms. Wire-invisible, so it is a per-site search
    ## dimension like the flag10/f80000 shapes.
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('A'))
    w.writeByte(GouTypeItem)
    w.writeObjectIdServer(0x80000225'u32)
    w.writeDword(52'u32)                # ring, ModelType 0
    w.writeWord(22'u16)
    w.writeInt(0'i32)                   # visual transform map size
    w.writeInt(0'i32)                   # ... and again
    w.writeDword(40088'u32)             # the bare name: no bits, dword raw
    w.writeBool(false)                  # flag358
    w.writeDword(1'u32)                 # cost
    w.writeDword(1'u32)                 # +0x44c
    w.writeBool(false)                  # canUseItem
    w.writeBool(false)                  # flag450
    w.writeBool(false)                  # flag448
    w.writeBool(false)                  # flag460
    w.writeInt(0'i32)                   # +0x2b0
    w.writeCExoString("")               # +0x2b8
    w.writeByte(0'u8)                   # props count
    w.writeByte(0'u8)                   # +0x348
    w.writeByte(0xFF'u8)                # the literal
    for i in 0 ..< 8:
      w.writeByte(0'u8)                 # +0x349
    let msg = w.finish()
    var sites = 0
    var f8s = 0
    var mvs = 0
    let base = parseGameObjUpdateImpl(msg, KnownBaseModelTypes,
        KnownClassLayouts, KnownBeamVfx, 0'u64, sites, 0'u64, f8s,
        0'u64, mvs)
    check not base.complete             # the flag358 bit reads as hasLocalized
    let bare = parseGameObjUpdateImpl(msg, KnownBaseModelTypes,
        KnownClassLayouts, KnownBeamVfx, 0'u64, sites, 0'u64, f8s,
        0'u64, mvs, 1'u64)
    check bare.complete
    let f = bare.commands[0].fields
    check fieldIndex(f, "item.name.strRef") != -1 and
        f[fieldIndex(f, "item.name.strRef")].uval == 40088'u64
    check fieldIndex(f, "item.cost") != -1 and
        f[fieldIndex(f, "item.cost")].uval == 1'u64

  test "live frame: cast_4 decodes whole (bare-name create search)":
    ## Three item creates carrying all three writer name shapes in one
    ## frame: the ring's inline localized name, "Man Eater +3" as the
    ## custom CExoString, and a bare strRef dword (40088, no name bits).
    ## The production search finds the bare site and closes the frame.
    let u = parseGameObjUpdate(fromHex(capCastBareName))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 6
    check u.commands[0].objType == GouTypeItem and
        u.commands[0].id == 0x227'u64
    check u.commands[2].id == 0x230'u64
    check u.commands[4].id == 0x232'u64
    let custom = u.commands[2].fields
    check fieldIndex(custom, "item.customName") != -1
    check custom[fieldIndex(custom, "item.customName")].sval ==
        "Man Eater +3"
    let bare = u.commands[4].fields
    check fieldIndex(bare, "item.name.strRef") != -1
    check bare[fieldIndex(bare, "item.name.strRef")].uval == 40088'u64

  test "live frame: cast_8 decodes whole (bare-create pair search)":
    ## The reachability pin: this frame closes only at a bare-create
    ## PAIR (0x225 and 0x234, strRefs 14190/3739) × an f80000 pair × a
    ## flag10 single — intermediate f80000 depths improve nothing, so
    ## the search must run every f80000 edit depth under every create
    ## mask. The localized "Lesser Rejuvenation Stone" create sits
    ## between the two bare ones.
    let u = parseGameObjUpdate(fromHex(capCastBareNamePair))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 7
    check u.commands[0].objType == GouTypeCreature
    check u.commands[1].id == 0x22A'u64
    let loc = u.commands[1].fields
    check fieldIndex(loc, "item.name") != -1
    check loc[fieldIndex(loc, "item.name")].sval ==
        "Lesser Rejuvenation Stone"
    check u.commands[3].id == 0x225'u64
    check u.commands[5].id == 0x234'u64
    for ci in [3, 5]:
      let f = u.commands[ci].fields
      check fieldIndex(f, "item.name.strRef") != -1
      check fieldIndex(f, "item.hasLocalizedName") == -1

suite "GameObjUpdate player update flags":
  proc playerHead(w: var CNWWriter; flags: uint16) =
    w.writeByte(byte('I'))
    w.writeObjectIdServer(0x7FFFFFFF'u32)
    w.writeWord(flags)

  proc count(f: seq[ObjField]; name: string): int =
    for x in f:
      if x.name == name:
        inc result

  test "live frame: the first full update 0xD5FF decodes to its exact end":
    let u = parseGameObjUpdate(fromHex(capFirstPlayerUpdate))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 2
    let c = u.commands[1]
    check c.kind == ockPlayerUpdate and c.decoded and c.flags == 0xD5FF'u32
    check c.fields.len == 179
    check c.fields[2].ival == 216 and c.fields[3].uval == 0'u64
    check c.fields[4].name == "guiSkills" and c.fields[4].uval == 0x5FD259FF'u64
    check c.fields[5].name == "playerState" and c.fields[5].uval == 0x800'u64
    # The three ints come before the spell slots.
    check c.fields[6].name == "c.9e0" and c.fields[6].ival == -1
    check c.fields[9].name == "slots.count" and c.fields[9].uval == 0'u64
    check count(c.fields, "l10.a.count") == PupdLists10Count
    check count(c.fields, "l10.b.count") == PupdLists10Count
    check count(c.fields, "spells.known.count") == PupdClassCount
    check count(c.fields, "spells.memorized.count") == PupdClassCount
    # 54 added feats, then 4 added bonus feats; then 7 feats with uses left.
    check c.fields[45].name == "feats.count" and c.fields[45].uval == 58'u64
    check c.fields[46].sval == "A" and c.fields[47].uval == 3'u64
    check c.fields[154].sval == "B" and c.fields[155].uval == 0xC47'u64
    check c.fields[162].name == "featUses.count" and c.fields[162].uval == 7'u64
    check c.fields[163].uval == 0x125'u64 and c.fields[164].uval == 1'u64
    check c.fields[176].uval == 100'u64
    check c.fields[177].name == "queue.count" and c.fields[177].uval == 0'u64
    check c.fields[178].name == "like.count" and c.fields[178].uval == 0'u64

  test "live frame: automap tiles, added visibility nodes and abilities (0x2A00)":
    let u = parseGameObjUpdate(fromHex(capAutoMapSightStats))
    check u.complete
    check u.stopReason == ""
    check u.commands.len == 1
    let c = u.commands[0]
    check c.kind == ockPlayerUpdate and c.decoded and c.flags == 0x2A00'u32
    check c.fields.len == 46
    check names(c.fields[0 ..< 3]) == @["map.whole", "map.cleared", "map.count"]
    check c.fields[2].uval == 4'u64
    check c.fields[3].uval == 1'u64 and c.fields[4].uval == 6'u64 and
      c.fields[5].uval == 0'u64
    check c.fields[12].uval == 1'u64 and c.fields[13].uval == 7'u64 and
      c.fields[14].uval == 1'u64
    check c.fields[15].name == "sight.dropped.count" and c.fields[15].uval == 0'u64
    check c.fields[16].name == "sight.added.count" and c.fields[16].uval == 4'u64
    check c.fields[17].uval == 0x7FFFFFFF'u64
    check c.fields[18].uval == 1'u64 and c.fields[19].uval == 1'u64 and
      c.fields[20].uval == 0'u64
    check c.fields[29].uval == 0x78C'u64
    check c.fields[30].uval == 0'u64 and c.fields[31].uval == 1'u64 and
      c.fields[32].uval == 0'u64
    check names(c.fields[33 ..< 40]) == @["stats.sent", "stats.base.str",
        "stats.base.dex", "stats.base.con", "stats.base.int", "stats.base.wis",
        "stats.base.cha"]
    check c.fields[34].uval == 18'u64 and c.fields[35].uval == 17'u64 and
      c.fields[36].uval == 9'u64
    check c.fields[45].name == "stats.effective.cha" and c.fields[45].uval == 8'u64

  test "live frame: the 0x8 creature update decodes whole":
    let u = parseGameObjUpdate(fromHex(capAutoMapWhole))
    check u.complete
    check u.commands.len == 2
    check u.commands[0].decoded and u.commands[0].fields.len == 46
    let c = u.commands[1]
    check c.decoded and c.flags == 0x8'u32
    var idx = -1
    for i, f in c.fields:
      if f.name == "vfx.id": idx = i
    check idx > 0
    check c.fields[idx - 2].name == "vfx.count" and c.fields[idx - 2].uval == 1'u64
    check c.fields[idx - 1].name == "vfx.op" and c.fields[idx - 1].sval == "A"
    check c.fields[idx].uval == 182'u64
    check c.fields[idx + 1].name == "xform.count" and c.fields[idx + 1].ival == 1
    check c.fields[idx + 4].name == "xform.entry.key" and c.fields[idx + 4].ival == 0
    check c.fields[idx + 5].name == "xform.identity" and
      c.fields[idx + 5].uval == 0'u64
    # Slots 0, 1, 2 and 9 carry a 1.0 float; the rest are zero.
    check c.fields[idx + 6].name == "xform.f4" and c.fields[idx + 6].fval == 1.0'f32
    check c.fields[idx + 9].name == "xform.f4" and c.fields[idx + 9].fval == 1.0'f32
    check c.fields[idx + 12].name == "xform.f4" and c.fields[idx + 12].fval == 1.0'f32
    check c.fields[idx + 15].name == "xform.f4" and c.fields[idx + 15].fval == 0.0'f32
    check c.fields[idx + 33].name == "xform.f4" and c.fields[idx + 33].fval == 1.0'f32
    check c.fields.len == idx + 36

  test "looping vfx beam entries carry a target and a type byte":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(UpdLoopingVfx)
    w.writeWord(1'u16)
    w.writeByte(byte('A'))
    w.writeWord(73'u16)             # visualeffects.2da row 73: Type_FD B
    w.writeObjectIdServer(0x80000444'u32)
    w.writeByte(2'u8)
    w.writeInt(0'i32)               # empty transform map
    w.writeInt(0'i32)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    let c = u.commands[0]
    check c.decoded
    var idx = -1
    for i, f in c.fields:
      if f.name == "vfx.id": idx = i
    check idx > 0
    check c.fields[idx + 1].name == "vfx.target" and
      c.fields[idx + 1].uval == 0x444'u64
    check c.fields[idx + 2].name == "vfx.type" and c.fields[idx + 2].uval == 2'u64

  test "looping vfx delete entries read the same shape":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(UpdLoopingVfx)
    w.writeWord(1'u16)
    w.writeByte(byte('D'))
    w.writeWord(182'u16)
    w.writeInt(0'i32)
    w.writeInt(0'i32)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    let c = u.commands[0]
    check c.decoded
    var hasD = false
    for f in c.fields:
      if f.name == "vfx.op" and f.sval == "D": hasD = true
    check hasD

  test "looping vfx count above the bound stops":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    w.writeByte(byte('U'))
    w.writeByte(5'u8)
    w.writeObjectIdServer(0x80000221'u32)
    w.writeDword(UpdLoopingVfx)
    w.writeWord(257'u16)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.stopReason == "looping vfx count 257 out of range"

  test "automap: every revealed tile, and the changed tile bytes":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    playerHead(w, 0x0200)
    w.writeBool(true)
    w.writeBool(false)
    w.writeDword(2'u32)
    for b in [6'u8, 0, 7, 1]:
      w.writeByte(b)
    var u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check names(u.commands[0].fields) == @["map.whole", "map.cleared", "map.count",
        "map.x", "map.y", "map.x", "map.y"]
    check u.commands[0].fields[5].uval == 7'u64
    w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    playerHead(w, 0x0200)
    w.writeBool(false)
    w.writeBool(true)
    w.writeByte(3)
    for b in [0x80'u8, 0xC0, 0]:
      w.writeByte(b)
    u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check names(u.commands[0].fields) == @["map.whole", "map.cleared", "map.count",
        "map.tile", "map.tile", "map.tile"]
    check u.commands[0].fields[4].uval == 0xC0'u64

  test "action queue ops carry what their action id asks for":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    playerHead(w, 0x0100)
    w.writeByte(6)
    w.writeByte(byte('D'))
    w.writeWord(5)
    w.writeWord(0x21)
    w.writeByte(byte('S'))
    w.writeWord(0x40)
    w.writeWord(7)
    w.writeObjectIdServer(0x80000ABC'u32)
    w.writeByte(byte('A'))
    w.writeWord(2)
    w.writeWord(1)
    for v in [0x3F800000'u32, 0, 0x40000000]:
      w.writeDword(v)
    w.writeByte(byte('A'))
    w.writeWord(4)
    w.writeWord(2)
    w.writeObjectIdServer(0x80000DEF'u32)
    for v in [1'u32, 2, 3, 9]:
      w.writeDword(v)
    w.writeByte(byte('A'))
    w.writeWord(0x13)
    w.writeWord(3)
    w.writeObjectIdServer(0x80000111'u32)
    for v in [4'u32, 5, 6, 7]:
      w.writeDword(v)
    w.writeByte(byte('A'))
    w.writeWord(0x14)
    w.writeWord(4)
    w.writeObjectIdServer(0x80000222'u32)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    let c = u.commands[0]
    check names(c.fields) == @["queue.count",
        "queue.op", "queue.action", "queue.group",
        "queue.op", "queue.action", "queue.group", "queue.target",
        "queue.op", "queue.action", "queue.group", "queue.x", "queue.y", "queue.z",
        "queue.op", "queue.action", "queue.group", "queue.target",
        "queue.x", "queue.y", "queue.z", "queue.dword",
        "queue.op", "queue.action", "queue.group", "queue.target",
        "queue.x", "queue.y", "queue.z", "queue.dword",
        "queue.op", "queue.action", "queue.group", "queue.target"]
    check c.fields[1].sval == "D" and c.fields[2].uval == 5'u64
    check c.fields[7].uval == 0xABC'u64 and c.fields[11].uval == 0x3F800000'u64
    check c.fields[21].uval == 9'u64 and c.fields[29].uval == 7'u64
    check c.fields[33].uval == 0x222'u64

  test "spell-like abilities, and abilities left out without a stat block":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    playerHead(w, 0x4800)
    w.writeBool(false)
    w.writeWord(2)
    w.writeByte(byte('S'))
    w.writeWord(3)
    w.writeByte(byte('U'))
    w.writeWord(1)
    w.writeBool(true)
    w.writeByte(0x80)
    w.writeWord(0x1F4)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    check names(u.commands[0].fields) == @["stats.sent", "like.count", "like.op",
        "like.size", "like.op", "like.index", "like.flag4", "like.byte8", "like.id"]
    check u.commands[0].fields[6].uval == 1'u64 and
      u.commands[0].fields[8].uval == 0x1F4'u64

  test "spell slots, paired lists, class spells, spells per day, effect icons, stats":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    playerHead(w, 0x0CF0)
    w.writeByte(2)
    w.writeByte(0)
    w.writeWord(0b101'u16)
    w.writeByte(1)
    w.writeByte(3)
    w.writeByte(5)
    w.writeWord(0b10'u16)
    w.writeByte(2)
    for i in 0 ..< PupdLists10Count:
      if i == 2:
        w.writeWord(1)
        w.writeDword(77'u32)
        w.writeWord(2)
        w.writeDword(5'u32)
        w.writeDword(6'u32)
      else:
        w.writeWord(0)
        w.writeWord(0)
    for i in 0 ..< PupdClassCount:
      if i == 1:
        w.writeWord(2)
        for b in [3'u8, 4, 5, 6]:
          w.writeByte(b)
        w.writeWord(1)
        w.writeDword(0x1234'u32)
        for b in [7'u8, 8]:
          w.writeByte(b)
        w.writeBool(true)
        w.writeBool(false)
        w.writeByte(9)
      else:
        w.writeWord(0)
        w.writeWord(0)
    w.writeByte(1)
    w.writeByte(3)
    w.writeWord(0b100'u16)
    w.writeByte(4)
    w.writeWord(1)
    w.writeWord(0x11)
    w.writeWord(1)
    w.writeWord(0x22)
    w.writeBool(true)
    w.writeBool(true)
    for b in [10'u8, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21]:
      w.writeByte(b)
    let u = parseGameObjUpdate(w.finish())
    check u.complete
    check u.stopReason == ""
    let c = u.commands[0]
    check c.fields.len == 75
    check names(c.fields[0 ..< 8]) == @["slots.count", "slots.class", "slots.levels",
        "slots.left", "slots.left", "slots.class", "slots.levels", "slots.left"]
    check c.fields[2].uval == 5'u64 and c.fields[7].uval == 2'u64
    check c.fields[13].name == "l10.a" and c.fields[13].uval == 77'u64
    check names(c.fields[32 ..< 35]) == @["spells.known.byte0", "spells.known.byte1",
        "spells.memorized.count"]
    check names(c.fields[35 ..< 41]) == @["spells.memorized.id",
        "spells.memorized.byteD", "spells.memorized.byteE",
        "spells.memorized.flag4", "spells.memorized.flag8",
        "spells.memorized.byteC"]
    check c.fields[39].uval == 0'u64 and c.fields[40].uval == 9'u64
    check names(c.fields[53 ..< 57]) == @["perDay.count", "perDay.class",
        "perDay.levels", "perDay.left"]
    check names(c.fields[57 ..< 62]) == @["icons.removed.count", "icons.removed",
        "icons.added.count", "icons.added", "icons.added.on"]
    check c.fields[58].uval == 0x11'u64 and c.fields[61].uval == 1'u64
    check names(c.fields[62 ..< 65]) == @["stats.sent", "stats.base.str",
        "stats.base.dex"]
    check c.fields[74].name == "stats.effective.cha"
    check c.fields[74].uval == 21'u64

  test "a player who can level up stops before the level-up tail":
    var w = initCNWWriter(DirServerToClient, 0x05'u8, 0x01'u8)
    playerHead(w, 0x0001)
    w.writeShort(13)
    w.writeDword(20'u32)
    w.writeInt(216)
    w.writeBool(true)
    let u = parseGameObjUpdate(w.finish())
    check not u.complete
    check u.commands.len == 1
    check u.commands[0].fields.len == 4
    check u.stopReason == "level-up tail not decoded"
