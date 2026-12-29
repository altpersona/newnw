## Legacy CD-key identity (M3.1): the EE-compatible `cdkey.ini` layout and
## the key scheme ported from nwserver's `CDUtil` (validate, public part).
## Spec and reference vectors: formats/accounts.md.

import std/[options, strutils, tables]

import checksums/sha1

const
  KeyAlphabet* = "UANPXTFWCQ9DVLE3GYJHK74R6M"
  KeyLength* = 41          # 35 key characters plus dashes
  KeyBodyLength* = 35
  PublicKeyLength* = 8

type
  CdKeyParts* = object
    publicPart*: string    # 8 chars: what servers and scripts see
    middle*: string        # 20 chars
    check*: string         # 7 chars: base-26 CRC-32 over public + middle

  CdKeyEntry* = object
    product*: string       # ini section, e.g. "NWN1"
    slot*: string          # entry name, e.g. "YourKey"
    key*: string           # normalized private key; never log or store it
    publicPart*: string    # "" when the key does not validate
    valid*: bool
    enabled*: bool         # false for disabled duplicates

  CdKeyFile* = object
    entries*: seq[CdKeyEntry]
    warnings*: seq[string]

# Positions in the 35-character body (dashes removed).
const
  PublicIdx = [1, 3, 5, 7, 9, 11, 13, 15]
  CheckIdx = [21, 23, 25, 27, 29, 31, 33]
  MiddleIdx = [0, 2, 4, 6, 8, 10, 12, 14, 16, 17, 18, 19, 20, 22, 24, 26, 28, 30,
               32, 34]

let crcTable = block:
  var t: array[256, uint32]
  for i in 0'u32 .. 255'u32:
    var c = i
    for _ in 0 ..< 8:
      c = (c shr 1) xor (if (c and 1) != 0: 0xEDB88320'u32 else: 0'u32)
    t[i] = c
  t

proc crc32Raw(data: string): uint32 =
  ## CRC-32 (reflected, 0xEDB88320) with no initial value and no final xor.
  for ch in data:
    result = crcTable[(result xor uint32(ch.ord)) and 0xFF'u32] xor (result shr 8)

proc encodeBase26(value: uint64, length: int): string =
  result = newString(length)
  var v = value
  for i in 0 ..< length:
    result[length - 1 - i] = KeyAlphabet[v mod 26]
    v = v div 26

proc normalizeKey*(key: string): string =
  key.strip.toUpperAscii

proc splitKey*(key: string): Option[CdKeyParts] =
  ## Structural split of a normalized key: 41 characters, dashes skipped
  ## wherever they sit, every other character in the key alphabet.
  if key.len != KeyLength: return none(CdKeyParts)
  var body = ""
  for ch in key:
    if ch == '-': continue
    if ch notin KeyAlphabet: return none(CdKeyParts)
    body.add ch
  if body.len != KeyBodyLength: return none(CdKeyParts)
  var p = CdKeyParts()
  for i in PublicIdx: p.publicPart.add body[i]
  for i in MiddleIdx: p.middle.add body[i]
  for i in CheckIdx: p.check.add body[i]
  some(p)

proc checkCode*(p: CdKeyParts): string =
  encodeBase26(crc32Raw(p.publicPart & p.middle), CheckIdx.len)

proc validateKey*(key: string): bool =
  ## True when the key has the legacy shape and a matching check code.
  ## Comparison is case-insensitive; dash placement is free.
  let p = splitKey(normalizeKey(key))
  p.isSome and p.get.check == p.get.checkCode

proc publicPart*(key: string): Option[string] =
  ## The 8-character public CD key of a valid key.
  if not validateKey(key): return none(string)
  splitKey(normalizeKey(key)).get.publicPart.some

proc keyFingerprint*(key: string): string =
  ## Change-detection tag for import bookkeeping (not a secret).
  "sha1:" & $secureHash(normalizeKey(key))

proc parseCdKeyIni*(text: string): CdKeyFile =
  ## Parses `cdkey.ini`. `;` lines are comments. A `#Name=Value` line is a
  ## disabled duplicate of that slot; among active entries for one slot the
  ## first wins and later ones are kept as disabled duplicates.
  var section = ""
  var active = initCountTable[string]()
  for rawLine in text.splitLines:
    let line = rawLine.strip
    if line.len == 0 or line.startsWith(";"): continue
    if line.startsWith("[") and line.endsWith("]"):
      section = line[1 .. ^2].strip
      continue
    var enabled = true
    var body = line
    if line.startsWith("#"):
      enabled = false
      body = line[1 .. ^1].strip
    let eq = body.find('=')
    if eq < 0:
      result.warnings.add "ignored line without '=': " & line
      continue
    let slot = body[0 ..< eq].strip
    if slot.len == 0:
      result.warnings.add "ignored entry without a name: " & line
      continue
    let key = normalizeKey(body[eq + 1 .. ^1])
    let valid = validateKey(key)
    let dupKey = section.toUpperAscii & "\0" & slot.toUpperAscii
    if enabled and active.contains(dupKey):
      enabled = false
      result.warnings.add("duplicate " & section & "/" & slot &
                          " entry kept disabled (first active entry wins)")
    elif enabled:
      active.inc dupKey
    result.entries.add CdKeyEntry(product: section, slot: slot, key: key,
      publicPart: (if valid: key.publicPart.get else: ""),
      valid: valid, enabled: enabled)

proc importCdKeyIni*(path: string): CdKeyFile =
  parseCdKeyIni(readFile(path))
