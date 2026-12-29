import std/[options, strutils, unittest]

import newnw/cdkey

# Synthetic vectors: produced by the reference nwserver binary's own
# CDUtil::CalculateCRC + CDUtil::ScrambleKey and accepted by
# CDUtil::ValidateKey (formats/accounts.md). No real keys live in the repo.
const
  Vec1 = "UUAAN-NPPXX-TTFFW-WCQ9D-V9LAE-93KG7-YLJPH"  # pub UANPXTFW, check 9A9K7LP
  Vec2 = "G7Y4J-RH6KM-7949R-96MUA-NDPDX-HTGFY-WACDQ"  # pub 74R6M999
  Vec3 = "UMUMU-MUMUM-UMUMU-MUUUU-UDUVU-PUAUX-UYUNU"  # pub MMMMMMMM
  Vec4 = "93979-39743-47434-76666-3X3V3-73A7X-747J7"  # pub 37373737
  Vecs = [Vec1, Vec2, Vec3, Vec4]
  VecPubs = ["UANPXTFW", "74R6M999", "MMMMMMMM", "37373737"]

suite "cdkey scheme (reference: nwserver CDUtil)":
  test "reference vector validates and splits into the reference parts":
    let p = splitKey(Vec1).get
    check p.publicPart == "UANPXTFW"
    check p.middle == "UANPXTFWCQ9DVLE3GYJH"
    check p.check == "9A9K7LP"
    check checkCode(p) == "9A9K7LP"
    check validateKey(Vec1)

  test "public parts match the reference for every vector":
    for i, v in Vecs:
      check validateKey(v)
      check publicPart(v).get == VecPubs[i]

  test "spelling is case-insensitive and dash placement is free":
    check validateKey("uuaan-nppxx-ttffw-wcq9d-v9lae-93kg7-yljph")
    check publicPart("uuaan-nppxx-ttffw-wcq9d-v9lae-93kg7-yljph").get ==
          "UANPXTFW"
    check validateKey("UUA-ANNP-PXXTTFF-WWCQ9-DV9LAE93-KG7YLJ-PH")
    check publicPart(" UUA-ANNP-PXXTTFF-WWCQ9-DV9LAE93-KG7YLJ-PH ").get ==
          "UANPXTFW"

  test "tampered check code is rejected":
    check not validateKey("UUAAN-NPPXX-TTFFW-WCQ9D-V9LAE-93KG7-YLJPY")
    check publicPart("UUAAN-NPPXX-TTFFW-WCQ9D-V9LAE-93KG7-YLJPY").isNone

  test "every single-character substitution in the body is rejected":
    var tested = 0
    for v in Vecs:
      for i, ch in v:
        if ch == '-': continue
        let pos = KeyAlphabet.find(ch)
        var t = v
        t[i] = KeyAlphabet[(pos + 1) mod KeyAlphabet.len]
        check not validateKey(t)
        inc tested
    check tested == 4 * KeyBodyLength

  test "wrong length or alphabet is rejected":
    check not validateKey("UUAANNPPXXTTFFWWCQ9DV9LAE93KG7YLJPH")
    check not validateKey(Vec4 & "-")
    check not validateKey("")
    check not validateKey("AAAAA-AAAAA-AAAAA-AAAAA-AAAAA-AAAAA-AAAAA")
    check not validateKey("UUAAN_NPPXX_TTFFW_WCQ9D_V9LAE_93KG7_YLJPH")

  test "fingerprint is stable across spellings and separates keys":
    check keyFingerprint(Vec1) == keyFingerprint(Vec1.toLowerAscii)
    check keyFingerprint(Vec1) != keyFingerprint(Vec2)
    check keyFingerprint(Vec1).startsWith("sha1:")

suite "cdkey.ini import":
  test "active and #-disabled entries, CRLF, comments, other products":
    let ini = ";This is your CD Key for Neverwinter Nights.\n" &
              "[NWN1]\nYourKey=" & Vec1 & "\n#YourKey=" & Vec2 & "\r\n" &
              "[XP1]\r\nXP1Key = " & Vec3 & "\r\n"
    let cf = parseCdKeyIni(ini)
    check cf.entries.len == 3
    check cf.warnings.len == 0
    check cf.entries[0].product == "NWN1"
    check cf.entries[0].slot == "YourKey"
    check cf.entries[0].enabled
    check cf.entries[0].valid
    check cf.entries[0].publicPart == "UANPXTFW"
    check cf.entries[1].product == "NWN1"
    check not cf.entries[1].enabled
    check cf.entries[1].publicPart == "74R6M999"
    check cf.entries[2].product == "XP1"
    check cf.entries[2].slot == "XP1Key"
    check cf.entries[2].enabled
    check cf.entries[2].publicPart == "MMMMMMMM"

  test "duplicate active entries: first wins, later ones stay disabled":
    let cf = parseCdKeyIni("[NWN1]\nYourKey=" & Vec1 & "\nyourkey=" & Vec2 &
                           "\nYourKey=" & Vec3 & "\n")
    check cf.entries.len == 3
    check cf.entries[0].enabled
    check not cf.entries[1].enabled
    check not cf.entries[2].enabled
    check cf.warnings.len == 2

  test "invalid keys import as invalid without a public part":
    let cf = parseCdKeyIni("[NWN1]\nYourKey=AAAAA-AAAAA-AAAAA-AAAAA-AAAAA-AAAAA-AAAAA\njunk\n")
    check cf.entries.len == 1
    check not cf.entries[0].valid
    check cf.entries[0].publicPart == ""
    check cf.warnings == @["ignored line without '=': junk"]
