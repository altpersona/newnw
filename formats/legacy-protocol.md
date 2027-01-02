# Legacy NWN:EE server protocol — P0.6 spike notes

Reverse-engineered from the stock server/client of build **8193.37.17**
(server binary sha256-build `26c6e573`, Steam client build r1284; both ship
the same `nwserver-linux` binary, md5 `0fa8c362e21f38321ec8fb9f6d885949`).
Local tests used the pinned docker image `nwnxee/unified:build8193.37.17`
running the stock binary with `NWN_LD_PRELOAD=` (no NWNX) on host networking.
The server binary is unstripped; symbol names below are from it. The client
binary is also unstripped.

This document records what the spike verified end-to-end (handshake, login,
frame envelope) and what remains to map. It describes the stock protocol, not
newnw's own `formats/net-protocol.md`.

## Layer 0 — UDP packet classification

All UDP payloads fall in three classes:

1. **Non-window messages** starting with a 4-byte ASCII tag (`BNER`, `BNES`,
   `BNXI`, `BNXR`, `BNCS`, `BNCR`, `BNVS`, `BNVR`, `BNK1`..`BNK4`, `BNLM`,
   `BNLR`, `BNLM`, `BNDM`, ...), dispatched by
   `CNetLayerInternal::NonWindowMessages` (big-endian tag compare).
   Discovery/app-level ones are plaintext; after the KX handshake the
   `BNC*`/`BNV*` ones are encrypted (see below).
2. **Plaintext KX packets** `BNK1` (4+32 B), `BNK2` (4+80 B), `BNK3` (4+48 B),
   `BNK4` (4+4 B) sent via `SendDirectMessage` (bypasses window/encryption).
3. **Encrypted frames** used for all gameplay traffic: `0x49` + 4-byte
   connection id + `hydro_secretbox` ciphertext.

Discovery messages (observed in the reference trace, not implemented in the
spike): the client periodically sends 7-byte `BNES` + 0x00? and receives
12-byte `BNER`; it also exchanges `BNXI`/`BNXR` (server-info request/response),
`BNLM`/`BNLR` (link keepalive/ack, 11 bytes each), and `BNDM` (4 bytes).

## Layer 1 — handshake (LibHydrogen "noise XX" variant)

The binary vendors an old **LibHydrogen** (matching upstream commit
`471b749`, 2019-01-23: `Noise_XXpsk0+psk3_hydro1`, context `"hydro_kx"`,
PSK = zero/NULL). The API is the old XX variant with packets of
32 / 80 / 48 bytes (no MAC on packet 1), not the current 48/80/48 bytes.

```
C -> S  BNK1  = "BNK1" + hydro_kx_xx_1 packet1 (32)
S -> C  BNK2  = "BNK2" + hydro_kx_xx_2 packet2 (80)
C -> S  BNK3  = "BNK3" + hydro_kx_xx_3 packet3 (48)
S -> C  BNK4  = "BNK4" + 4-byte connection id
```

- The client generates an ephemeral static keypair (`hydro_kx_keygen`);
  the server uses its configured static keypair; neither static key is
  verified by the handshake itself (XX is unauthenticated until BNVS).
- `hydro_kx_xx_3` yields a 32-byte rx + 32-byte tx session keypair.
  Subsequent client→server packets use `tx`; server→client use `rx`
  (the server's xx_4 swaps them).
- `BNK4`'s 4-byte payload is the connection id used in every encrypted
  packet header.

Verified in `tools/legacy_spike/legacy_spike.py`: BNK1→BNK4 against stock
`nwserver` build 8193.37.17 succeeds and yields keys accepted by the server.

## Layer 2 — encrypted UDP envelope

```
byte 0     0x49
bytes 1-4  connection id (LE bytes as sent in BNK4, raw 4 bytes)
bytes 5..  hydro_secretbox ciphertext
```

Old LibHydrogen secretbox: `hydro_secretbox_encrypt(c, m, len, 0, "player",
session_key)`; 36 bytes overhead (20-byte nonce/IV header + 16-byte MAC).
Context is the 8-byte zero-padded `"player"` (the binary names it
`NWCrypto::Masterserver::PLAYER_CONTEXTE` though it is used for player
traffic). `msg_id` is 0 for all observed packets.

## Layer 3 — frame header (inside decrypted plaintext)

`CExoNet::FRAME_HEADER_LENGTH = 12`, `MAX_MESSAGE_LENGTH = 512`,
`FRAME_CRC_INCREMENT = 3`. Observed header (`CNetLayerWindow::FrameReceive` /
`FrameSend`):

```
0      0x4d magic
1-2    CRC16: low 16 bits of raw CRC-32 (poly 0xedb88320, init 0, no final
       xor — NOT zlib crc32()) over bytes[3:], big-endian
       (CNetLayerInternal::CRCEncodeFrame/CRCVerifyFrame)
3-4    seq, 16-bit big-endian sender frame number
5-6    ack, 16-bit big-endian last received frame number (-1 = 0xffff initially)
7      type/flags:
         bits 4-5: 0 = DATA, 1 = ACK, 2 = NAK
         bit 6:    window/compression flag set by sender window (0x40)
         bits 0-3: 0x2 always; 0x1 single-recipient; 0x4 netlayer-compressed;
                   0x8 low-priority bit clear (not low priority)
8-9    chunk count? (observed 0x0001 for every single-frame message)
10-11  payload length, 16-bit big-endian
12..   payload (<= 500 bytes for one frame; multi-frame reassembly unverified)
```

ACK/NAK frames are 12 bytes (no payload; observed `4d .. .. seq ack 10 00 00 00 00`).
DATA payloads may be compressed: flag byte `0x0f` observed on a 115-byte
payload that began `c4 00 00 00 78 da ...` (4-byte little-endian 0xc4=196
followed by a zlib stream) — decompression not yet verified end-to-end.

## Layer 4 — CNWMessage (inside DATA payload)

The frame payload after the 12-byte frame header is one CNWMessage:

```
0      direction/flags: 0x70 = client->server, 0x50 = server->client
1      major message type
2      minor message type
3-6    uint32 little-endian = total CNWMessage length - 1
7..    byte-aligned field stream (full-byte/word/dword fields, little-endian)
last   bit-packed field buffer (fields narrower than 8 bits)
```

From `CNWMessage::WriteBits/WriteBYTE/WriteINT/...` and
`CNWMessage::SetReadMessage/GetWriteMessage`:

- Values with width >= 8 bits are appended byte-aligned to the main body.
- Values narrower than 8 bits are bit-packed MSB-first into a trailing bit
  buffer; its bytes are appended after the main body. `SetReadMessage`
  consumes the leading 3 bits as the bit-position/header and reads the rest
  at offsets/bit positions it records; `GetWriteMessage` writes the pending
  bit position into the top 3 bits of the first bit-buffer byte. Messages
  with no narrow fields still carry one trailing bit byte (e.g. chat
  messages end `0x66`/`0x76`/`0x7b` depending on low padding bits).
- Type-tag bytes are absent in this build (`WriteType`/`ExpectType` skip them
  when the engine's type-checking flag is disabled), so the body is just the
  fields in handler order.
- C strings are `uint32 length LE + bytes` (no NUL) in the main body.
- Example (client→server chat "abc12345", CNW len 20):
  `70 09 01 13 00 00 00 08 00 00 00 61 62 63 31 32 33 34 35 76`
  (`major=9 minor=1`, field `08 000000` + text, bit byte `76`).

Observed major/minor pairs from the reference trace (server/client):

| dir | major | minor | meaning / observed payload |
|---|---|---|---|
| both | 0x09 | 0x01 | chat; C→S = string; S→C = 4-byte speaker id (`feffffff` for server/system) + string |
| S→C | 0x11 | 0x02 | character list response |
| S→C | 0x12 | 0x0b | script log (`<c ...>` string) |
| C→S | 0x35 | 0x01 | UI config entry (string + value) |
| C→S | 0x36 | 0x01 | UI config entry |
| both | 0x36 | 0x02 | UI/session setting (observed `0b000000 00000000` in/out) |

`CNWSMessage::SendServerToPlayerChat_Talk` calls
`SendServerToPlayerMessage(player, major=9, minor=1, ...)` and writes
`WriteOBJECTIDServer` + `WriteCExoString(text)`. `HandlePlayerToServerChatMessage`
reads the string (and DM flag handling). Symbol names for every other handler
are present in the server binary (`HandlePlayerToServer*`, `SendServerToPlayer*`),
so message-by-message field mapping is mechanical from the unstripped binary
plus decrypted traces.

## Layer 5 — login/auth sequence (BNCS/BNCR/BNVS/BNVR)

After the KX handshake the client sends an encrypted `BNCS` message. The
stock server's `HandleBNCSMessage` parses (offsets verified for build
8193.37.17):

- bytes 0-3 `BNCS`
- byte 6 connect type (`0x10` = player; `CONNECTTYPE_PLAYER`)
- bytes 7-10 build number, uint32 LE (`8193` = `01 20 00 00`)
- bytes 14-17 4-byte client/session id (opaque; echoed? replayed in spike)
- byte 18 = player-name length, bytes 19.. name
- next length-prefixed string = 8-char public CD key (e.g. `QR4YQENJ`)
- remaining bytes contain an empty length-prefixed string, a 73-byte
  client-auth blob starting `H...`, the client build hash string
  (`26c6e573`, len 8), and revision/version ints (`0x11` = 17). The spike
  replayed this section from a reference capture; its generator is the main
  open item for a fully independent client (likely master-server ticket/
  client key material).

`SendBNCRMessage` success response:
```
"BNCR" + port_LE16 + 0x50 + 3 * (len=0x20 + 32-hex challenge)
```
The three challenges are stored in the player info slot (`+0x50/+0x60/+0x70`).
Failure response (`err != 0`): `"BNCR" + port_LE16 + 0x52 + errcode`.

Client `BNVS`:
```
"BNVS" + 0x50 + 0x01 + [40-char field1][32-char field2][32-char field3]
   each length-prefixed (0x28, 0x20, 0x20)
```
Verified formulas (spike accepted by stock server; matches reference trace
for fields 1 and 3):
- `field1 = public_cdkey_8 + MD5(private_cdkey + challenge[1])` (lowercase hex)
- `field2 = MD5(private_cdkey + challenge[2])` — accepted by the server;
  the reference trace's field2 differed (`bb9d...`), so either the stock
  server does not enforce it in the local path or the reference client used a
  different input; needs one more test before relying on it.
- `field3 = MD5(player_password + challenge[0])`

`SendBNVRMessage` success: `"BNVR" + 'A' (0x41) + 4-byte id + build(uint32 LE)
+ revision(uint32 LE) + postfix(uint32 LE)` = 21 bytes.
Failure: `"BNVR" + 'R' (0x52) + errcode` = 6 bytes. Error codes mapped from
`CNetLayer::CONNECT_ERR_*` (e.g. 3 PASSWORD_INCORRECT, 9 CD_KEY_IN_USE,
0x0c CDKEY_UNAUTHORIZED, 0x10 MASTERSERVER_CD_IN_USE, 0x13 CRYPTO_HANDSHAKE_FAILED).
In local tests with default `settings.tml` (`masterserver.key-authentication.mode
= "always"`), a key still leased by a previous session returned 0x10 until
the master-server listing lease expired (a few minutes).

With `-publicserver 0` the stock server still contacts the legacy master
server (`api.nwn.beamdog.net` / `nwmaster2.beamdog.net`) for a hidden listing
and key-auth requests.

## Listing API (legacy master server)

Base: `https://api.nwn.beamdog.net/v1/`. Documented on the index page:

| endpoint | description |
|---|---|
| `/v1/servers` | JSON array of all publicly listed servers |
| `/v1/servers/$kxPublicKey` | query one public server by identity |
| `/v1/servers/$ip/$port` | query by address |
| `/v1/me` | what nwmaster knows about your IP (includes hidden servers) |

`/v1/servers` returned 339 entries at spike time: 302 on build 8193 rev 37
(matches the pinned image), 16 rev 36, 7 rev 34, 7 rev 35, 3 rev 5, 2 build
8186, 1 rev 33, 1 rev 9 — version drift is real and must be handled in M3.5.
Entry fields include `session_name`, `module_name/description`, `passworded`,
`min/max_level`, `current/max_players`, `build`, `rev`, `pvp`, `servervault`,
`elc`, `ilr`, `one_party`, `player_pause`, `os`, `language`, `game_type`,
`latency`, `host`, `port`, optional `nwnx`, `nwsync` manifests, optional
`connecthint` ("relay"), `kx_pk` and `sign_pk` (base64 server keys), plus
`hidden` for unlisted entries on `/v1/me`.

## Open items for M3.5

- CNWMessage bit-buffer two-stream codec fully implemented/tested (writer and
  reader for widths 1..32/64, string/resref/JSON/SHA1 helpers).
- Message-table dispatch: map client→server message builders (login/character
  list request/select, input/move, chat, dialog reply, UI config) and ignore
  or decode server→client area snapshots (host/area/object packets) enough
  to reach in-world play.
- Frame reassembly: bytes 8-9 multi-chunk semantics, compression
  (4-byte length + zlib) decompression, sliding-window/ack/retransmit rules.
- Discovery/enumeration messages (BNES/BNER/BNXI/BNXR/BNLM/BNLR/BNDM) and
  direct-connect behavior.
- BNCS 73-byte auth blob / master ticket generation; CD key auth modes
  (`masterserver.key-authentication.mode`) and BNCR/BNVS field2 semantics.
- `kx_pk`/`sign_pk` handling, relay/NAT-punch (`connecthint`), direct vs
  relayed connections.

## WP1 — CNWMessage codec and message builders (2026-12-28, verified)

Pinned from `nwserver-linux` / `nwmain-linux` 8193.37.17 disassembly and
implemented in `src/newnw/legacy_cnw.nim` + `src/newnw/legacy_msg.nim`
(tests: `tests/legacy_tests.nim`).

### Codec semantics (CNWMessage)

- Header 7 bytes: `[dir, major, minor, bodyEnd:u32 LE]`. `bodyEnd` is
  7 + main-body byte count; the bit buffer begins at that offset and the
  total message ends at the end of the bit buffer.
- Main body fields are raw little-endian bytes at fixed widths:
  BYTE/CHAR 8-bit, WORD/SHORT 16-bit, INT/DWORD 32-bit, INT64/DWORD64
  64-bit. Non-standard widths route to signed/unsigned encodings.
- Bit buffer: creation reserves 3 zero bits (`WriteBYTE(0, width=3)`), so
  field bits start at bit index 3 (bit 4 of bit byte 0), packed MSB-first.
  On finalize (`GetWriteMessage`) the final bit index (0..7) is patched
  into the top 3 bits of bit byte 0; the engine leaves the low 5 bits of
  that byte as whatever was already in the buffer.
- `WriteUnsigned(v, width)`: width 64 = raw LE64; else split from the top
  into raw LE DWORD (if width > 31), raw LE WORD (if remaining > 15), raw
  BYTE (if remaining > 7), and the remaining 1..7 low bits go to the bit
  buffer.
- `WriteSigned(v, width)`: one sign bit in the bit buffer, then
  `|v|` in `width-1` bits (sign-magnitude). ReadSigned maps sign + zero
  magnitude to the minimum value.
- `BOOL` = unsigned width 1 (bit buffer).
- `WriteFLOAT(v, range, width)` / `WriteDOUBLE`: when range is 1.0 and
  width is 32/64 the raw IEEE-754 bits are written LE; otherwise
  `trunc(v * range)` is written unsigned `width` bits.
- `CExoString`: `INT(len)` (raw LE32 when width 32) then raw bytes, no
  NUL; read treats length -1 as a NUL-terminated body string.
- `CResRef`: fixed raw bytes (16 for CResRef fields, zero-padded), no
  length prefix.
- `VOIDPtr`: raw bytes with caller-supplied length. `SHA1`: 20 raw bytes
  (type tag `WriteSHA1` otherwise). `JSON`: DWORD length + `nlohmann`
  UBJSON bytes — deferred in Nim WP1 (not used by the WP1 messages).
- `GetWriteMessage` returns NULL when only the 3 creation bits exist
  (no fields); the send wrappers then transmit a 3-byte tag
  `[dir, major, minor]` only. All empty controls below use that form.
- Type-tag bytes (`WriteType`/`ExpectType`) are disabled in release
  builds and absent on the wire.

### Message table (major/minor, verified from both binaries)

All fields in order as written on the wire. OBJECTIDClient is a raw
4-byte LE id; OBJECTIDServer writes `id | 0x80000000` except invalid id
`0x7f000000` (ReadOBJECTIDServer masks `0x7fffffff`).

| dir | major/minor | message | fields |
|---|---|---|---|
| C→S | 0x02/0x01 | LoginLocalCharacter raw | DWORD len, VOIDPtr bytes |
| C→S | 0x02/0x02, 0x0e, 0x11 | LoginServerCharacter(resref, flags) | CResRef(16); variant picks 0x02/0x0e/0x11 |
| C→S | 0x02/0x04 | LoginDMCharacter raw | DWORD len, VOIDPtr bytes |
| C→S | 0x02/0x0b | LoginCharacterResponse | BOOL |
| C→S | 0x02/0x0d | LoginWaypointResponse | CExoString |
| C→S | 0x02/0x0f | LoginIFOCharacter | (empty 3-byte) |
| C→S | 0x02/0x13 | LoginLocalCharacter raw | DWORD len, VOIDPtr bytes |
| S→C | 0x02/0x05 | LoginConfirm | (empty) |
| S→C | 0x02/0x0c | LoginGetWaypoint | (empty) |
| S→C | 0x02/0x10 | LoginNeedCharacter | (empty) |
| S→C | 0x02/0x12 | LoginFail | DWORD error |
| C→S | 0x03/0x02 | ModuleLoaded | (empty) |
| C→S | 0x03/0x07 | ModuleRunModule | (empty) |
| C→S | 0x04/0x03 | AreaLoaded | (empty) |
| C→S | 0x06/0x01 | InputWalkToWayPoint | OBJECTIDClient, FLOAT x/y/z, BYTE, BOOL, BOOL, BYTE, OBJECTIDClient |
| C→S | 0x06/0x02 | InputAttack | OBJECTIDServer target (`HandlePlayerToServerInputMessage` 6655b0 → `AddAttackActions(target, 0, 1, 0)`; not wire-verified yet) |
| C→S | 0x06/0x23 | InputUseTalentOnObject | DWORD spell id (a spells.2da row — server gates on `CNWSpellArray::GetSpell`, null → silent exit before the action is queued), BYTE (passed to the talent action), BYTE flags (bit0 target id present, bit1 x/y/z floats present; the floats/id are read only per their bits and leftovers fail the underflow check), then per bits: OBJECTIDServer target and/or FLOAT ×3. Verified live 0.32.22: valid id queues the action (movement-block update, same as inputAttack), invalid id streams nothing. Cast execution wire-pending (needs a caster PC) |
| C→S | 0x06/0x1d | InputDriveControl | FLOAT x/y, OBJECTIDClient, WORD(12-bit), BYTE, BYTE |
| C→S | 0x09/0x01,0x02,0x03,0x06,0x0e | Chat Talk/Shout/Whisper/Party/DM | CExoString |
| C→S | 0x09/0x04 | ChatTell | BOOL(false), DWORD target, CExoString |
| S→C | 0x09/0x01 | Chat Talk | OBJECTIDServer speaker, CExoString |
| C→S | 0x11/0x01 | RequestServerCharacterList | (empty) |
| C→S | 0x11/0x03 | RequestCharacterListUpdate | BYTE, CResRef(16) |
| S→C | 0x11/0x02 | CharList response | WORD count, then entries (see below) |
| C→S | 0x14/0x03 | DialogReply | OBJECTIDClient creature, DWORD, BYTE, DWORD |
| C→S | 0x31/0x01,0x02 | PlayModuleCharacterList Start/Stop | (empty) |
| S→C | 0x31/0x03 | PlayModuleCharacterListResponse | BOOL, DWORD |

CharList response per entry (client `HandleServerToPlayerCharacterList`
minor 0x02, server `SendServerToPlayerCharList`): WORD count, then each
entry = CExoLocString, CExoLocString, CResRef(16), BYTE, WORD,
CResRef(16), BYTE, BYTE, then that many (INT, BYTE) pairs. The
CExoLocString wire helper and server-side Dialog entry/replies
builders/parsers are not implemented in WP1 (next WP).

Remaining open items: BNCS 73-byte auth blob generation, frame
reassembly/compression, CExoLocString + CharList response parsing,
server→client dialog and area snapshot handlers.

## WP2 — transport crypto, frames and BNCS auth (2026-12-28, verified)

Implemented in Nim: `src/newnw/legacy_crypto.nim` (vendored LibHydrogen
commit `471b749` under `vendor/libhydrogen/`), `src/newnw/legacy_frame.nim`,
`src/newnw/legacy_client.nim`; tests `tests/legacy_transport_tests.nim`;
live probe `tools/legacy_spike/legacy_probe.nim`.

### KX / envelope

- KX XX handshake as in Layer 1 (BNK1 32, BNK2 80, BNK3 48, BNK4 conn id).
  Session keypair: rx = first 32 bytes, tx = last 32 bytes; verified live
  against stock nwserver and in unit tests with a peer XX side.
- Envelope: `0x49` + conn id + secretbox(msg_id 0, ctx `"player\0\0"`),
  wrapping BNCS/BNCR/BNVS/BNVR and every gameplay frame.

### BNCS auth / platform identifier (correction)

The earlier "73-byte `H...` client-auth blob" was a misread: byte 0x48 is
a string length (72), not ASCII 'H'. Real structure from the client's
`SendBNCSMessage` / `GetPlatformSpecificIdentifier`:

- Platform-specific identifier: `hydro_secretbox_encrypt(m=NULL, mlen=0,
  msg_id=platformId, ctx="pisd\0\0\0\0", key=32 zero bytes)`, hex-encoded
  to 72 lowercase chars (20-byte secretbox header is random per call).
  The key getter returns a `.bss` buffer that is all zeros in stock
  8193.37.17 (verified in gdb at the real encrypt call).
  `ValidatePlatformSpec` decrypts the identifier with that zero key after
  checking `platformId == GetPlatformId()` (Linux = 0x0b); the stock
  server does not call it in `HandleBNCSMessage`, and self-generated
  identifiers are accepted live.
- BNCS layout (129 bytes for an 8-char name/key and empty third string):
  `BNCS` + source UDP port LE16 + connect type (0x10 player, 0x20 GM,
  0x40 admin) + build LE32 (8193) + word `3` + byte 0 + client/session id
  LE32 + `lp(name)` + `lp(public CD key, 8)` + `lp(third string, empty)`
  + platform id (`0x0b`) + `lp(platform identifier hex)` + revision LE32
  (37) + `lp(git commit, "26c6e573")` + build postfix LE32 (17).
  (`lp` = 1-byte length + bytes, no NUL.)
- BNCR: `BNCR` + port LE16 + `0x50` + three `lp(32-hex challenge)` on
  success (server has a player password). `0x52` + one error byte is
  failure. A stock server with an empty player password answered `0x56`
  with two challenges (alternate success path); the client requires the
  `0x50`/3-challenge path (configure a player password).
- BNVS: built as in Layer 5; field formulas confirmed live.
- BNVR success is 21 bytes: `BNVR` + `'A'` + session id LE32 + build LE32
  + revision LE32 + postfix LE32 (live: 8193 / 37 / 17). Failure is
  `BNVR` + `'R'` + one error byte. (The P0.6 note's "0x11 = 17" was the
  postfix; revision is 37.)

### Frame layer (`CNetLayerWindow`, `Packetize*MessageToPlayer`)

A decrypted gameplay datagram is one frame: 12-byte header + payload, max
960 bytes total (948 payload; `MAX_MESSAGE_LENGTH` 960, minimum desired
512). Header fields:

```
0     0x4d magic
1-2   CRC: low 16 bits of raw CRC-32 (poly 0xedb88320, init 0, no final
      xor) over bytes[3:], big-endian
3-4   seq (sender frame number, BE; starts at 0 per direction)
5-6   ack (last in-order received seq, BE; 0xffff before any frame)
7     bits 4-5 type: 0 DATA, 1 ACK, 2 NAK; bit 6 window flag (0x40);
      low nibble: 0x02 always set, 0x01 single recipient, 0x04 payload
      compressed, 0x08 normal priority (clear = low priority)
8-9   fragment count big-endian (1 = single-frame message; first frame of
      a fragmented message = total fragments)
10-11 length big-endian (single-frame: payload length; multi-fragment 0;
      engine small packetizer's extended form uses flag byte bit 7 +
      bytes 12-13 for >65535 lengths, not emitted for stock frames)
12..  payload (<= 948 bytes)
```

- ACK frames are 12 bytes with no payload (`byte7 = 0x10`, bytes 8-11
  zero); seq is the sender's current send sequence (ACKs do not consume a
  sequence number) and ack is the last accepted peer data seq. NAK frames
  are 12 bytes too.
- Messages > 948 bytes split into 948-byte fragments, one frame each with
  consecutive seq. Only the first fragment sets flags and fragment count;
  later fragments carry only bit `0x08` and count 0. The receiver
  concatenates `fragment count` frames' payloads in order before
  decompression/delivery.
- Compressed payloads (flag `0x04`; engine threshold 128 bytes, zlib level
  7): 4-byte LE uncompressed length followed by a zlib stream (max
  0x1400000 bytes).
- Live vectors captured against the stock server after a client-generated
  login and `requestServerCharacterList` (`70 11 01`): ACK
  `4d9782000000001000000000` (seq 0, ack 0), DATA
  `4d2f69000000000a0001000a50110209000000000071` (seq 0, ack 0, flags
  0x0a, fragment count 1, len 10; CNW `50 11 02` empty char list). The
  trailing bit byte varies (`0x60`/`0x71`) with engine bit-buffer padding.
- Live check: `nim c -r --path:src tools/legacy_spike/legacy_probe.nim
  127.0.0.1 5121 p06player x` → `login ok build=8193 rev=37 postfix=17
  challenges=3`, char-list message `50110209000000000060`.

Remaining open items: CExoLocString + char-list response parsing,
select/enter/area-snapshot handlers (multi-frame large responses),
server→client dialog entry/reply, UI-config and movement/chat live
handlers, relay/NAT (`connecthint`), `sign_pk`/listing registration,
key-auth offline modes.

## WP3 — in-world message handlers (2026-12-29, verified live)

Implemented in Nim: `src/newnw/legacy_cnw.nim` (`CExoLocString`),
`src/newnw/legacy_msg.nim` (`parseCharListResponse`, `parseAreaClientArea`,
`inputDialog`, `parseDialogEntry`, `parseDialogReplies`),
`src/newnw/legacy_frame.nim` (batched datagrams, persistent deflate
stream), `src/newnw/legacy_client.nim` (`requestCharacterList`,
`enterModule`, version guard); tests in `tests/legacy_tests.nim` and
`tests/legacy_transport_tests.nim`; live probe
`tools/legacy_spike/legacy_probe.nim`.

### CExoLocString on the wire (`WriteCExoLocStringServer`)

- `BOOL hasStrRef` in the bit buffer.
- false: `CExoString` (INT length + bytes) in the main body.
- true: 1-bit language flag (`WriteBYTE(lang, width=1)`) in the bit buffer,
  then `DWORD strRef` in the main body.
`legacy_cnw` has `writeCExoLocString` / `readCExoLocString`; inline text
and strref forms are both covered by tests.

### Character-list response (0x50/0x11/0x02)

`WORD count`, then per entry:
`CExoLocString firstName, CExoLocString lastName, CResRef(16) resref,
BYTE (0x02 observed), WORD portraitId (0xFFFF), CResRef(16) portrait,
BYTE classCount, classCount * (INT classId, BYTE level)`.
The `CResRef` fields are raw 16-byte zero-padded names (no length prefix).
Live parse of the six vault characters maps byteA=2, portraitId=0xFFFF,
portrait `po_hu_m_19_`, classes `(0,1)` etc.

### Batched datagrams and compression (corrections to WP2)

A single decrypted UDP datagram can carry **multiple frame entries** (the
server's small-message packetizer batches messages). The first 12-byte
header slot is the normal frame header (magic 0x4d, CRC, seq, ack, flags,
fragmentCount, length) and the CRC covers the whole datagram. Subsequent
entries reuse a 12-byte header slot with bytes 0-6 zero and only
flags (byte 7), fragmentCount (8-9), length (10-11) meaningful; payloads
follow directly. `parseFrames` walks all entries; `receiveDatagram`
delivers every entry of a single-fragment datagram under one window
sequence number. Entries with `length == 0` are fragmented frames whose
payload fills the rest of the datagram.

Compression is `4-byte LE uncompressed length + zlib`, but the stock
engine writes the stream with `deflate(..., Z_SYNC_FLUSH)` and does not
emit the final block/trailer; strict `uncompress` fails (`-5`). In
addition, entries with the single-recipient flag (`0x01`) share one
persistent deflate stream per connection: the first has the `78 DA` zlib
header, later entries are continuation blocks (e.g. `8C 53 ...`).
Non-single-recipient entries (e.g. flags `0x0E`) start a fresh zlib
stream. The receiver keeps a persistent inflate stream for flag-0x01
payloads and a fresh one otherwise.

### Enter-module sequence (verified live)

1. Client `LoginServerCharacter` (0x70/0x02/0x02, CResRef) selects a
   character from the list.
2. Server sends CC feedback (0x50/0x12/0x0b), `Login_Confirm`
   (0x50/0x02/0x05 empty), `Module_Info` (0x50/0x03/0x01, compressed)
   and `Login_GetWaypoint` (0x50/0x02/0x0c empty).
3. Client answers with `Login_WaypointResponse` (0x70/0x02/0x0d,
   CExoString, empty accepted) and `Module_Loaded` (0x70/0x03/0x02
   empty).
4. Server sends `Area_ClientArea` (0x50/0x04/0x01),
   `Resman_TlkOverrideList` (0x50/0x34/0x03), `PlayerList_Add` /
   `PlayerList_Full` (0x50/0x0a/0x02, 0x50/0x0a/0x01) and
   `GameObjUpdate_ObjList` (0x50/0x05/0x01) with the area's creatures and
   objects.
5. Client sends `Area_Loaded` (0x70/0x04/0x03 empty) and
   `Module_RunModule` (0x70/0x03/0x07 empty); server adds the PC to the
   area (own object update, PlayerList, ServerTell "You are now in a
   Full PVP Area.").

`Area_ClientArea` prefix (`parseAreaClientArea`):
`INT token, FLOAT x,y,z,facing, BOOL, OBJECTIDServer areaId, CResRef
areaResref, BOOL, CExoLocString areaName`; tile/object data follows and is
not decoded further. Live: token=190, pos=(72,8,5), areaId=535 (0x217),
resref `area001`, name `Area 001`.

Own PC updates use OBJECTIDServer id 0x7FFFFFFF (raw `FF FF FF FF`).
`GameObjUpdate_ObjList` 0x05/0x01 is a command stream: `'A'` (0x41)
creates a last-update object (BYTE type, OBJECTIDServer id, then x/y/z as
full floats and appearance/name fields); `'U'` (0x55) updates one
(BYTE type, OBJECTIDServer id, DWORD flags; flags bit 0 writes x/y as
16-bit `value*100` and z as an 18-bit quantized value in [-20,320]).
`legacy_probe` scans self 'U' updates for the quantized position.

### Dialog live exchange

- `Input_Dialog` (0x70/0x06/0x08): one OBJECTIDServer target id (the
  creature with a conversation; PRC8_Tester area001 shopkeeper id 552).
  Server sends `DialogEntry` (0x50/0x14/0x01): OBJECTIDServer creature,
  owner, player (self 0x7FFFFFFF) and CExoLocString text, plus
  `Chat_TokenTalk` (0x50/0x09/0x0c) with the same text.
- `DialogReplies` (0x50/0x14/0x02): DWORD nodeId, BOOL, BOOL,
  OBJECTIDServer objectId, DWORD totalReplies, DWORD baseReplyId, then
  per reply `CExoLocString text + DWORD id`.
- `DialogReply` (0x70/0x14/0x03): OBJECTIDClient creature, DWORD replyId,
  BYTE, DWORD nodeId. Live reply `(552, reply=0, byte=0, node=0)` produced
  the chosen-reply TokenTalk, feedback/script messages, Store open
  (0x50/0x07/0x04) and Dialog close (0x50/0x14/0x05).

### Movement live exchange

`Input_DriveControl` (0x70/0x06/0x1d): FLOAT destination x,y, OBJECTIDServer
**area id** (must equal the area object id, e.g. 535), WORD(12-bit), BYTE,
BYTE. Server adds a drive action and moves the PC toward `(x,y)`
(`CNWSCreature::DriveUpdateLocation`); self position updates in
`0x05/0x01` confirm movement (live: `(72,8) -> (74,8)` for dest
`(74,8)`). `Input_WalkToWayPoint` (0x06/0x01) remains implemented and
round-trip-tested; the live movement probe uses DriveControl.

### Version-drift guard

Protocol mapping is pinned to build 8193 / revision 37 (postfix 17):
`legacy_client` exposes `PinnedBuildNumber`, `PinnedRevision`,
`PinnedPostfix`, `isPinnedServerVersion`, `versionString`; `login()`
raises `LegacyClientError` when the BNVR build/rev differs from the pin.
Tests cover pinned and drifted values.

### Live verification

`nim c --path:src -o:/tmp/legacy_probe tools/legacy_spike/legacy_probe.nim`
against stock `nwnxee/unified:build8193.37.17` (PRC8_Tester, host net,
port 5122, six character files in the server vault):
`login ok build=8193 rev=37 postfix=17`, 6 parsed char-list entries,
select `delldavis` → entered area001 (id 535, pos 72,8,5), chat echo
`wp3 probe hello`, dialog entry + 2 replies from shopkeeper 552,
reply id 0 accepted, DriveControl moved to (74,8), `WP3 probe PASS`.

## WP4 — full Area_ClientArea payload and auxiliary handlers (2026-12-29, verified live)

Implemented in Nim: `src/newnw/legacy_msg.nim` (`parseAreaClientArea`
extended to the full payload; `guiEventDisable`/`parseGuiEventDisable`,
`deviceEcho`/`parseDeviceEcho`); `tools/legacy_spike/legacy_probe.nim`
validates the decoded area grid and device echo frames. Pinned from
`nwserver-linux` 8193.37.17 disassembly (`CNWSArea::PackAreaIntoMessage`,
`CNWSSoundObject::PackIntoMessage`, `SendServerToPlayerGuiEvent_Disable`,
`SendServerToPlayerDevice_EchoRequest`) and the captured PRC8_Tester
`area001` message.

### Area_ClientArea (0x04/0x01) full layout

Prefix (after the 7-byte CNW header): `INT token, FLOAT x,y,z,facing,
BOOL, OBJECTIDServer areaId, CResRef(16), BOOL, CExoLocString name`
(unchanged from WP3). `PackAreaIntoMessage` then continues:

1. `INT spawnX, spawnY, spawnZ` (entry position truncated to ints),
   `DWORD areaFlags, DWORD moonAmbientColor, DWORD moonDiffuseColor`,
   3 FLOATs (moon light), `DWORD fieldA0`, `BYTE moonFogAmount`,
   `BOOL boolA8`, `DWORD sunAmbientColor, DWORD sunDiffuseColor`,
   3 FLOATs (sun light), `DWORD sunFogColor`, `BYTE sunFogAmount`,
   `BOOL sunShadows, BOOL dayNightCycle, BOOL moonShadows`,
   `BYTE playerVsPlayer`, `BOOL bool100`, `BYTE shadowOpacity`,
   `FLOAT fogClipDist`, `INT envAudio`.
2. Ambient sound/music (`CNWSAmbientSound::PackIntoMessage`):
   `BOOL active, BOOL unknown, BOOL unknown`; 6 INTs
   (`musicDelay, musicDay, musicNight, musicBattle, ambientDay,
   ambientNight`); `BYTE ambientVolDay, BYTE ambientVolNight`.
3. `CNWSModule::GetTime` block: `BYTE, DWORD, BYTE, BYTE, BYTE, DWORD`
   (clock fields; values observed 1/0/13/1/6/1372); `BYTE, BYTE`
   (module bytes); `BYTE e0, BYTE e3, BYTE e4`; if `e4 == 3`, six
   additional FLOATs.
4. Tile-set block: `BYTE tilesetSelector` (0xff selects the alternate
   field), `BOOL tilesetFlag`, `INT width, INT height`,
   `CResRef(16) tileset`, `BOOL tilesetBool2`, `INT extraNodeCount`,
   per node `BYTE kind, CExoString name, 8 FLOATs`, then `BOOL gridFlag`.
5. Tile grid, `width * height` entries: `INT tileId, INT orientation,
   INT height, WORD flags`; if flags bit 0 `BYTE mainLight1`; bit 1
   `BYTE mainLight2`; always `BYTE sourceLight1, BYTE sourceLight2`;
   bit 4 `BYTE lightingByte`; bit 5 `BYTE animLoop1`; bit 6
   `BYTE animLoop2`; bit 7 `BYTE animLoop3`. Tile_ID/Orientation/Height
   match the ARE `Tile_List` row-major (verified: area001 8x8,
   Tile_ID 63/69/.../280).
6. Area object list: `INT count`, per entry `OBJECTIDServer,
   FLOAT x,y,z, BOOL, CExoLocString`.
7. Map pins (`NW_TOTAL_MAP_PINS` / `NW_MAP_PIN_*` area script variables):
   `INT count`, per pin `INT index, CExoString text, FLOAT x,y,z`.
8. Sound objects: `WORD count`, per object `OBJECTIDServer, 3 BOOLs,
   3 BYTEs, FLOAT, DWORD, BYTE, DWORD, DWORD, 2 FLOATs, 3 BOOLs,
   5 FLOATs, WORD resrefCount, resrefCount * CResRef(16)`.
9. Placeable lights: `WORD lightsOnCount`, per entry `OBJECTIDServer,
   WORD, 3 FLOATs`; `WORD specialLightCount`, per entry `OBJECTIDServer,
   WORD, 6 FLOATs`; `WORD 0, WORD 0`.

Live: area001 decoded to tileset `tno01` 8x8 / 64 tiles, Tile_ID 63
first, `flags=4`, PvP=2, shadowOpacity=50, fogClipDist=45.0, envAudio=89,
ambient music ints `[45000,2,4,35,110,111]`.

### Auxiliary handlers (0x35/0x36)

- `GuiEvent_Disable` (0x35/0x02): `INT eventId, BOOL disable,
  OBJECTIDServer objectId` (objectId present for build >= 8193).
- `Device_EchoRequest` (0x36/0x02) / `Device_EchoResponse` (0x36/0x03):
  `DWORD payloadLength`, then `payloadLength` opaque bytes. Captured live
  echo request body was length 0.

### Live verification (WP4)

`legacy_probe` against stock `nwnxee/unified:build8193.37.17`
(PRC8_Tester, host net, port 5122): login 8193/37/17, entered area001,
`area payload ok: tileset='tno01' grid=8x8 tiles=64 firstTile=63`,
chat echo, dialog shopkeeper 541 entry + 2 replies, reply 0 accepted,
DriveControl moved (72,8) → (74,8), `WP4 probe PASS`.

## WP5 — GameObjUpdate command stream (2026-12-29, in progress)

Implemented in Nim: `src/newnw/legacy_objupdate.nim`
(`parseGameObjUpdate`); tests `tests/legacy_objupdate_tests.nim`.
Tooling: `tools/legacy_spike/objupdate/` (see "Method" below).

### Command inventory (stock nwserver-linux 8193.37.17)

One 0x50/0x05/0x01 message carries a sequence of commands, each opened
by a raw letter:

| Letter | Writer | Meaning |
|---|---|---|
| `A` 0x41 | `CreateNewLastUpdateObject` | object enters the client's view |
| `P` 0x50 | `WriteGameObjUpdate_UpdateAppearance` | appearance |
| `U` 0x55 | `WriteGameObjUpdate_UpdateObject` | flagged field update |
| `D` 0x44 | `DeleteLastUpdateObjectsForObject` | object leaves |
| `I` 0x49 | `WriteGameObjUpdate_PlayerUpdate` | player state update |
| `W` 0x57 | `WriteGameObjUpdate_WorkRemaining` | not decoded |
| `G` + panel letter, `M` + letter | GUI panels, store inventory | not decoded |

`ComputeGameObjectUpdateForObject` emits `A` for a new object, then
`U`; the `U` writer calls the appearance writer first, so a new object
reads `A P U`.

### Headers (live-verified)

- `A`: `BYTE objectType, OBJECTIDServer id`, then a body per type.
- `P`: `BYTE objectType, OBJECTIDServer id, WORD appearanceMask`, then a
  body per mask bit.
- `U`: `BYTE objectType, OBJECTIDServer id, DWORD updateFlags`, then one
  block per flag.
- `D`: `BYTE objectType, OBJECTIDServer id`, then a `BOOL` (0.31.8,
  live-verified on `cap_5`): the object is gone, or is in another area
  than the player's. The stock writer sends it on every path.
- `I`: `OBJECTIDServer id, WORD playerFlags`, then a block per flag.
  Own-PC ids are 0x7FFFFFFF (raw `FF FF FF FF`: the top bit is the
  list-type flag and is masked, as `legacy_msg` does).

### Bodies decoded in Nim

- `A` creature (5): raw `FLOAT x,y,z`, raw `FLOAT ox,oy,oz`, `WORD`,
  then the visual-transform record (`ObjectVisualTransformData::Write`,
  clients of build 8193.35+): `INT n`, `n` × `INT key`, `INT n` again,
  then `INT key` + an entry record per entry. The entry record is not
  decoded, so `n > 0` stops the parse. Live: (72, 8, 5), (0, 1, 0),
  WORD 1, `n` = 0 twice.
- `P` creature, mask bit 0x400 (names, written before the other bits):
  `BOOL locStrings`; 1 → two `CExoLocString` (first, last name), 0 →
  one `CExoString`. Live: mask 0xFFFF, `04 00 00 00 "Dell"`,
  `05 00 00 00 "Davis"`.
- `P` creature, the other blocks, in emission order (0.31.4; 0.31.5 makes
  the captured mask 0xFFFF frame parse in Nim through its inventory
  list): 0x1 `WORD`; 0x2, 0x4
  `BYTE`; 0x80 `WORD`; 0x800, 0x1000 `DWORD`; 0x8, 0x10, 0x20, 0x40
  `BYTE`; 0x100 `BYTE n` + models (n = changed
  parts; n ≤ 9: n × (`BYTE` part, `WORD` model); n > 9: 19 × `WORD`
  model — live n = 19; 0.31.5, replaces the `(slot, model)` reading
  that only fit dummy-state runs); 0x2000 `WORD` (216), `INT` (-1); 0x4000 `BYTE`; 0x200 `BYTE n` + n slot
  changes, each opened by a letter of its own: `D` (id, `DWORD` slot
  flags), `U` (id, slot flags, `BYTE`, visual-transform record), `A`
    (`WriteGameObjUpdate_WriteInventorySlotAdd`: owner id, slot flags,
  then the item record, next bullet). Live n = 6: five `D` (id
  0x7F000000, flags 2, 1, 1, 0x20, 0x10) and one `A` (owner
  0x80000773, flags 2). 0x8000 writes nothing in any sampled state,
  and on the live frame the next command follows the list directly. In emulated dummy state the
  0x100 and 0x200 counts do not match the entries written; on live frames
  they do.
- `U` flag 0x1 (position): `FLOAT x,y` as `trunc(v*100)` unsigned 16;
  `z` as `trunc((z+20)/340*(2^18-1))` unsigned 18. Live: `20 1c 20 03
  d2 12` + 2 bits = (72.00, 8.00, 5.00).
- `U` flag 0x2 (orientation): `BOOL vector`; 1 → three `[-2,2]` floats
  unsigned 16; 0 → facing as `trunc(degrees*10)` unsigned 12. Then
  `BOOL locked`; 1 → `OBJECTIDServer lockTarget`.
- `U` flag 0x4 (creature): raw `FLOAT`, `WORD`, `BYTE`, `WORD`.
- `U` flag 0x8000 (creature): `BOOL, BOOL, BOOL` — two literal true
  flags, then a module list membership test. Live (`55 05 21 02 00 80
  00 80 00 00` + 3 bits): 1, 1, 0.
- `I` flags 0x1: `SHORT, DWORD, INT, BOOL`. Live: 13, 20, 215, 0.
- `I` flag 0x2000 (0.31.8, read from `WriteGameObjUpdate_PlayerUpdate`
  0x5ab360; live-verified on `cap_5` for one dropped and no added nodes):
  the player's visibility list against its last update. `DWORD` count of
  the nodes dropped and that many `OBJECTIDServer`; then `DWORD` count of
  the new or flag-changed nodes and, per node, `OBJECTIDServer` and three
  `BOOL`s (bits of the node's +0x4 byte). Live: 1, 0x8000078C, 0. Emitted
  after flag 0x1 and before 0x800.
- Item record of the `A` inventory entry (0.31.5, live-verified on
  `cap_0`; read from `AddItemAppearanceToMessage` 0x5a2ca0 and
  `AddActiveItemPropertiesToMessage` 0x5a27c0, for our client build:
  a `SatisfiesBuild` result picks 16-bit models, older clients get
  clamped bytes): `DWORD baseItem`; a body keyed by the base item's
  `ModelType` (`baseitems.2da`; the byte at base-item +0x16): 0 →
  `WORD` model, 1 → `WORD` model + 6 × `BYTE` colours, 2 → 3 × `WORD`
  model, 3 → 19 × `WORD` part + 6 × `BYTE` colour + 19 × 6 × `BYTE`
  layered colour; ModelType 2 ends with one extra `BYTE` (+0x45a;
  0.32.6, live-verified: the five item-47 frames stop without it, parse
  whole with it); the visual-transform record; then, only for base
  item 16 (armor), `SHORT`; `BOOL` localized name — true:
  `CExoLocString`, false: `CExoString` custom name; `BOOL`; `DWORD`
  cost; `DWORD`; `BOOL` ×4; for build 8193.36.2+ `INT` +
  `CExoString`; `BYTE n` + n × (`WORD`, `WORD`, `BYTE`) active
  properties; `BYTE`; literal `BYTE` 255; 8 × `BYTE`. `ModelType`s
  0–3 are on live bytes (3: armor; 2: the item-47 frames and base
  199; 0: bases 19/24/36/52/75 — 0.32.10/0.32.12). The parser takes
  a base → `ModelType` table (`KnownBaseModelTypes`) and stops on an
  unknown base. The localized name has two wire shapes: the full
  `WriteCExoLocStringServer` 543bb0 form (hasStrRef bit → lang bit +
  strRef dword, or inline text) and, when the item's *0xa0 name
  pointer is null, the writer's 5c9eb3 path — a BARE strRef dword
  with no bit (0.32.12, live-verified on the bait frame's base-36
  create: strRef 90890; the bit ledger closes only with the bare
  form). They are ambiguous on the wire; a first bit of 1 means the
  full form, a first bit of 0 whose "length" outruns the remaining
  body decides for the bare form (a bare form behind a set flag358
  bit is indistinguishable from the full form there).
  Live: base 16, parts 6, 6, 16, 16, 4, 4, 17, 50, 0, 1, 1, 1, 1, 1,
  0, 0, 1, 1, 0; colours 0x0B, 0x0F, 0x0B, 3, 2, 0x0B; layered 255;
  strref 12902; cost 1; no properties.
- `A` door (10, 0.32.6, live-verified on caplive_62; writer
  `CreateNewLastUpdateObject` + `AddDoorAppearanceToMessage` 5a2560):
  `DWORD` animation state (+ a second `DWORD` only when the state is
  0), the visual-transform record, `BOOL` name variant (+0x510) —
  true: localized name (`CExoLocString`), false: raw `CExoString`
  (the link target); then `BOOL` reputation mismatch (`GetReputation`
  compared against 0x59), `WORD` +0xd8, `BOOL` ×3 (+0x41c/+0x420/
  +0xfc), and `BOOL` has-transition (+0x3c8 set, or its
  `LookupTarget` resolves) — which ends the body (5cc20e writes it
  and jumps to the join). Live: state 243, empty transform,
  strRef 5349, mismatch 1, word 22, bools 0/0/0, transition 1.
- `U` door header (0.32.7/0.32.8, live-verified on caplive_62): doors
  header their update with a complement-style word the server fills
  wholesale — live 0xFFFFFFF7 (every bit but 0x8) while the door walk
  emits only a subset of blocks, so the header check is skipped for
  doors and the per-block decodes guard the body. The 0x2 orientation
  block for doors is the facing form (no lock: the lock target getter
  is null for doors — 0.32.8 corrected 0.32.7's guess). The walk decodes
  every block to the writer's door-walk end (5c7e01 returns for
  non-creatures): position, facing 89.9, transform 0/0, entries 0,
  portrait 558, the +0x24c block (-1.0f sentinels), resref lists, the
  animation head (1.0f, word 22 — flag 0x4 is set for doors), the
  transition bool (1), the 0x80000 block (clear BOOL + a strRef dword,
  5349) and the movement bool (0). Six trailing bit-buffer bits remain
  unexplained.
- 0x80000 name shapes are wire-invisible under a shifted decode
  (0.32.17): the set shapes (set+strRef 3 bits, set+custom 2 bits) and
  the clear shape (1 bit) all read the same dword bytes and differ only
  in the bit ledger, and the placeable create's name BOOL has the same
  property — `parseGameObjUpdateImpl`'s `f8FlipMask` decodes a site's
  partner shape (bit k = the k-th f80000 or placeable-create name site;
  partner-of-clear length-tests the dword into strRef vs inline text).
  The movement block has the same per-object invisibility: items and
  placeables gate it on the *0x78 transition-link getter (null on every
  frame verified through 0.32.16), but cbt_1's last placeable `U`
  carries it (6 bytes + the frame's final ledger bit), so `mvMask`
  (bit k = the k-th item/placeable `U` with the movement flag) forces
  it.
- `U` item (0.32.10, live-verified on the bait-run frame's first item
  update): items header with the same complement style — live
  0xFFFFFFF3 (bits 0x4 creature-animation and 0x8 looping-vfx clear,
  the rest set) — and join doors in the header carve-out. The body is
  `WriteGameObjUpdate_UpdateObject` 5c7510's non-creature walk (the
  function returns for non-creatures at 5c7b1a), in writer order:
  position (x/y WORD + z 18-bit), facing (12-bit), transform, entries,
  portrait (`WORD`; items send 0xFFFF + a 16-byte resref), the +0x24c
  block, resref lists, the transition bool, the 0x80000 name — items
  take the custom-name variant (clear BOOL + `CExoString`, writer
  5c8f8f) — and no movement block (the writer's *0x78 transition-link
  gate is null for ground items). Live: "Rod of Change" decodes
  byte-exact to the next command. The frame's second `U`'s set vector
  bit resolved with 0.32.11's five-BOOL flag10 (the variance was the
  parser's, not the writer's). 0.32.12: the *0xa0-null 0x80000 path
  (5c8a0b/5c9eb3) and the locstring-with-text body of
  `WriteCExoLocStringServer` 543bb0 are implemented — the third item
  update of the bait frame walks to its own flag10 and stops at its
  0x80000 BOOL bit (the fragment cut the bit-buffer bytes); its name
  strRef 90890 sits as the body's last dword, and the clear branch
  discriminates the custom name against a bare strRef by the same
  length test as the create (bare vs clear-BOOL+DWORD not decidable
  from this fragment).
- `U` creature flags (0.31.6, live-verified: `cap_0`'s own-PC `U`
  0x3967 parses byte- and bit-exact; read from
  `WriteGameObjUpdate_UpdateObject` 0x5c7510), in emission order after
  position and orientation:
  - 0x20 portrait: `WORD` id (`CNWSObject::GetPortraitId`). Ids above
    the portrait table (> 0xFFFD) add a 16-byte `CResRef`
    (`CNWSCreature::GetPortrait`); the id written is 0xFFFE for
    `GetGender` 1 (female), else 0xFFFF (male). Live: 0xFFFF,
    `po_hu_m_19_`.
  - 0x4 head: raw `FLOAT` (+0xDC), `WORD` animation (+0xD8). Animation
    9, 15–20 and 0x3D then add their own data (not decoded).
  - 0x40, first part: for items only (`AsNWSItem()` non-null) a `BOOL`
    at item +0x460; creatures skip it.
  - 0x4 tail (emitted inside the 0x40 block): `BYTE` (+0x528 → +0x20
    when the object is the last-update object, else 0), `WORD` = path
    points left. A nonzero count brings `BOOL` (+0x8EC), a raw `FLOAT`
    (+0x8E4) when it is set, then count × (`FLOAT` x, `FLOAT` y, both
    `trunc(v*100)` unsigned 16). Live: `BYTE` 0, `WORD` 0.
  - 0x40, rest (creatures): `WORD` +0x8CC, `BYTE` +0x8CE, `WORD` +0x8D8,
    `BYTE` `CNWSObject::GetAIStateReaction(object id)` on the viewer's
    area (2 without a viewer object), `BOOL` +0x6F8, and
    `OBJECTIDServer` +0x8D0 when +0x8CE is 2. Live: 0xFFFF, 0, 0, 0, 0.
  - 0x100: raw `FLOAT` `GetWalkRate()`, raw `FLOAT` `GetRunRate()`.
    Live: 1925.0, 3850.0.
  - 0x400 hit points (0.31.7, live-verified on `cap_2`): `SHORT`
    `GetCurrentHitPoints(1)`, `SHORT` +0xE4, `SHORT` +0xE8, `SHORT`
    `GetMaxHitPoints(1)`. Live: 11, 12, 0, 11.
  - 0x8000: as above (tested before 0x800/0x1000/0x2000).
  - 0x10000 name (0.31.7, disassembly and emulation only): `BOOL`; true:
    two `CExoLocString`, the creature's first and last name; false:
    `CExoString` (+0x8B8, length +0x8C0).
  - 0x4000 party status (0.31.7; live-verified on `cap_2` for the own PC,
    whose +0x7D4 flag is clear): `BOOL` (+0x894 set, or
    `GetIsPossessedFamiliar`), `BOOL` bit 6 of +0x8CC, `BOOL` the
    faction's `GetSingletonParty`, `BOOL` the faction leader is this
    object, `BOOL` +0x7D4; when that is set `OBJECTIDServer` +0x7D0 and
    two `CExoLocString` (that creature's names, +0xB08 +0x48 and +0x58;
    two empty strings when the lookup fails); then `BOOL` +0x8AC, `BOOL`
    +0x8A8. Live: 1, 1, 1, 1, 0, 0, 0.
  - 0x800: `BYTE` `GetDamageLevel()`. Live: 0.
  - 0x1000 class sheet: `WORD` stats +0xD20; `CExoString` +0xD28;
    `CExoString` +0xE58; `BYTE` +0xA4; `SHORT` +0xDE4; `SHORT` +0xDE6;
    `BOOL` object +0xF8; `BOOL` object +0x4E0; `BYTE` count
    (`GetClass` entries); per class `BYTE` class, `BYTE` level, then
    `BYTE` `GetSchool` when the class row's +0x4F8 is set
    (`g_pRules+0x110`, stride 0x530) and `BYTE` `GetDomain1`,
    `BYTE` `GetDomain2` when +0x4F4 is set. The wire does not say which
    classes these are: `parseGameObjUpdate` takes a `ClassLayout` table
    and stops on a class outside it; `KnownClassLayouts` has class 0
    (no extra bytes), the one class on live bytes. Live: 6, "", "", 0,
    15, 50, 1, 0; one class (0, level 1).
  - 0x2000: `OBJECTIDServer` +0x8F4 (`OBJECT_INVALID` for a PC);
    `WORD` +0x900; `BOOL` +0x908; `BOOL` +0x90C; and for players of
    build 8193.31+ (`SatisfiesBuild(0x2001, 0x1F, 0)`) `BOOL`
    `GetTakesCommandsFromPlayer`. Live: 0x7F000000, 0, 0, 0, 1.
  - 0x2 correction: the lock `BOOL` + `OBJECTIDServer` come only when
    `AsNWSCreature()` is non-null.
  The primitives (`CNWMessage::Write*`): `BYTE/CHAR` of 8 bits, `WORD`
  of 16, `DWORD/INT/SHORT` of their full width and `FLOAT` with range
  1.0 and 32 bits go raw into the body; every other field puts its
  whole bytes in the body and its low `n mod 8` bits, MSB first, in the
  trailing bit buffer. `WriteFLOAT(v, max, bits)` quantizes
  `trunc(v * max)`; the four-argument form rounds
  `(v - min) / (max - min)` to the nearest step. The bit buffer spans
  the whole message, so count leftovers with the parser.


`WriteGameObjUpdate_UpdateObject` writes flag blocks in its own test
order, not ascending: 0x1, 0x2, 0x100000, 0x200000, 0x20, 0x400000,
0x800000, 0x1000000, 0x4, 0x8, 0x10, 0x80000, 0x40, the creature-only
blocks, 0x100, 0x40000, 0x200, 0x400, 0x10000, 0x4000, 0x8000, 0x20000,
0x800, 0x1000, 0x2000. The 0x4 block is **split**: its head (the
animation float + word + body, writer 5c8790) writes at its test
position — *before* 0x8, whose test (5c77e5) every head exit path jumps
to — while its tail (sentinel byte + path count + points, writer
5c8270, gated on the saved flags&0x4) is emitted by the creature-only
section *after* 0x8/0x10/0x80000 and ahead of the 0x40 movement block;
both entry paths (0x40 clear via 5c7b06, set via 5c7e09) land there
first. Non-creatures never get the tail. Wire-verified on cbt_47
(flags 0xF: head float+word, the 141-byte vfx transform, then tail
byte + zero count). Any flag or mask bit outside the layouts above
makes `parseGameObjUpdate` stop with `stopReason`.

0.32.16 correction: the 0x800 flag10 block is **per-object** — writer
5c8889 branches on the object's *0x38 getter: null → the 5c9793
five-BOOL walk, non-null → the 5c8886 six-BOOL reputation walk (the
sixth BOOL is r13: 1 when +0x3c8 != 0, else `LookupTarget() != null`
via 5ca2c2; the +0x470 gate and 5ca14b only steer values, never the
count). The 0.32.11 "five-BOOL sub-variant" and the 0.32.14 "six-BOOL
+0x470 gate" were two partial readings of this one choice, and a
frame can mix both (attack2/atk_1: the first four stones five, then a
six) — so `parseGameObjUpdate` searches per-site assignments instead
of one global variant. The old "GUI panel 0x72" stop was ASCII "Gr"
inside "Grand Rejuvenation Stone" behind a one-bit-short flag10 read,
not a panel command. New type-9 shapes: the placeable create body
(`CreateNewLastUpdateObject` 5cbf20 + `AddPlaceableAppearanceToMessage`
5a25e0 — name BOOL → custom `CExoString` (0) or locstring (1), +0x538
`BYTE`, reputation `BOOL`, appearance + state `WORD`s, render-as-
object id behind a set `BOOL`, six + two `BOOL`s, transform) and the
placeable `U` (non-creature header carve-out, custom portrait resref
after id 65535, flag10 like items, movement block behind the *0x78
getter — null on every frame verified through 0.32.16, present on
cbt_1's last U, forceable per site via `mvMask`).

### Method: emulate the stock writer

`tools/legacy_spike/objupdate/` runs the real writer functions from
`nwserver-linux` in Unicorn with dummy objects. Every callee is stubbed
and `CNWMessage::Write*` calls are logged with their arguments, so bit
widths and quantization constants come from the binary. Nested writers
run in place: a callee executes when it reaches a `CNWMessage::Write*`
primitive through direct calls, never creates a message of its own, and
is handed the message pointer (`emu.py` `Image.subwriters`; a name
prefix is not enough — `ObjectVisualTransformData::Write` is not a
`CNWSMessage` member). Helpers whose primitive is inlined
(`WriteOBJECTIDServer`) stay stubbed and logged by name, or their bytes
would be invisible. Every logged write carries its call site inside the
entry function. `setup.sh` makes the venv (unicorn, capstone, pyelftools).

- `emu.py <nwserver> <WriterName> type=5 r8=0x3967` — one run.
- `tables.py <nwserver> U|P|Pb|I|A|D` — per-type / per-flag tables.
- `dtrace.py` — the instructions one run executes.
- `order.py <nwserver> P|U <type> [fill] [mode] <mask>...` — each flag
  bit's block writes, and the emission order for the given masks.
- `capdec.py <nwserver> <cap_N.bin>...` — decodes captured frames per flag
  bit (block variants from single-bit runs, loops folded from call-site
  repeats, emission order from all-bits and pair runs; see the module
  docstring) and requires exact consumption of bytes and bits.
  `LIST=U:5:0x7` lists a bit's block variants, `D=1` prints decoded
  fields, `WHOLE=1` is the older whole-command sampling.

The harness gives dummy objects their class vtable (the writers compare
vtable slots), relocates GOT and vtables for its load base, and can
randomize object memory and per-function return values (`ret=rnd`).
`fill=self` makes every qword hold its own address minus 16, so std::map
members read as empty and rb-tree loops end; zero fill loops on them to
the instruction limit, and the self fill breaks virtual calls on
secondary objects. Use both as variants.

### Open items (block decoding whole captured frames)

Solved 2026-12-29 (#26): nested writers run in the harness, and both
unexplained byte runs are decoded — the 8 bytes after the own PC's `A`
are the visual-transform record, and the `U` 0x8000 frame is header +
3 `BOOL` bits (the trailing byte is the bit buffer, not a body byte).
`capdec.py` decodes `cap_6`/`cap_7` exactly and the `A` record of
`cap_0`.

Still open:

- Flag blocks go out in **emission order**, which is not call-site
  address order (for `P` the address order is close to the reverse).
  `order.py` labels every write site with the bit whose single-bit run
  wrote there, then reads a multi-bit run off. Creature type 5:
  - `P` mask 0xFFFF: 0x400, 0x1, 0x2, 0x4, 0x80, 0x800, 0x1000, 0x8,
    0x10, 0x20, 0x40, 0x100, 0x2000, 0x4000, 0x200 (0x8000 wrote
    nothing in any sampled state). Blocks seen: 0x400 names (`BOOL`,
    `CExoLocString` ×2 — or `BOOL`, `CExoString`), 0x1 `WORD`,
    0x2/0x4/0x8/0x10/0x20/0x40/0x4000 `BYTE`, 0x80 `WORD`, 0x800 and
    0x1000 `DWORD`, 0x100 `BYTE count` + count × (`BYTE`, `WORD`),
    0x2000 `WORD`, `INT`, 0x200 inventory slots (nested
    `WriteGameObjUpdate_WriteInventorySlot*` writers). `cap_0` fits this
    layout through the 0x100 count byte (19).
  - `U` 0x3967: 0x1, 0x2, 0x20, {0x4 and 0x40 share code}, 0x100, 0x800,
    0x1000, 0x2000. `U` 0x1e0f0000: 0x80000, 0x40000, 0x10000, 0x20000.
  - Under dummy state `U` traces start with a nested `P` command; live
    frames with flags 0x7 and 0x8000 have none (the gate is a stubbed
    call, not identified).
- The `P` body for mask 0xFFFF (`cap_0`) and the multi-flag `U`/`I`
  bodies (`cap_0` `U` 0x3967, `cap_2` `U` 0x4400, `cap_3`/`cap_5` `I`
  0x2A00/0x2000) do not decode: whole-command sampling cannot hit the
  live path through that many branches. Next: a per-bit block decoder in
  `capdec.py` — single-bit runs give each bit's variants and `order.py`
  the order; the decode walks the set bits in order trying that bit's
  variants (backtracking, exact consumption of the whole message), and a
  nested appearance writer inside `U` is parsed as a recursive `P`.
- The visual-transform entry record
  (`CAurObjectVisualTransformData::Write`, unsymboled, `0x61f930`) is
  not decoded.
- `I` takes a `CNWSPlayerLastUpdateObject*`; null and non-null pick
  different bodies (the live `I` flags 0x1 frame matches the null path).
- Captures `Saved/legacy-wp5/cap_0..7.bin` (git-ignored) come from
  `wp5_capture.nim`; `cap_1` is 0x05/0x02 (15-byte body, undecoded).
- Update 2026-12-29 (#27): the per-bit decoder reads `cap_0`'s 470 body
  bytes end to end in the order above. Still open: the slot-add item
  record's bit fields (22 bits left unconsumed in `cap_0`; the record
  starts `DWORD` 16, `WORD` 6, then a tail no emulated shape matches);
  the `U` 0x4000 body of `cap_2` (the bytes after the four 0x400 `SHORT`s
  do not fit `BOOL ×5, id, CExoLocString ×2`); the `I`
  0x200/0x800/0x2000 blocks of `cap_3`/`cap_5` (almost no emulated
  variants: zero fill loops, self fill faults before the first write).
  `U` creature blocks seen in single-bit runs, not live-verified, for the
  next port: 0x8 `WORD`; 0x10 `BOOL`; 0x20 `WORD`; 0x40 `BOOL, WORD, BYTE,
  WORD, BYTE, BOOL`; 0x100 two raw `FLOAT`s; 0x200 `INT, INT`; 0x400 four
  `SHORT`s; 0x800 `BYTE`; 0x1000 `WORD, CExoString ×2, BYTE, SHORT ×2,
  BOOL ×2, BYTE` [, `BYTE, BYTE` × n]; 0x2000 id, `WORD, BOOL ×3`; 0x4000
  `BOOL ×5` [, id, `CExoLocString ×2`], `BOOL ×2`; 0x10000 `BOOL`,
  [`CExoLocString ×2` | `CExoString`]; 0x20000 `WORD`; 0x40000 id;
  0x80000 `BOOL, CExoString`; 0x100000 `INT` × n; 0x200000 `WORD`;
  0x400000 raw `FLOAT ×3, INT, BOOL, INT, INT, CExoString`; 0x800000 and
  0x1000000 `DWORD` [, `CResRef` pairs × n].

- Update 2026-12-29 (#28): the slot-add item record and the equipment
  block are decoded; `cap_0` parses in Nim up to the own PC's `U` 0x3967.
  The #27 "22 bits unconsumed" was an artifact of `capdec.py`'s
  permissive list loop, not a field. Still open: `U` 0x3967 (`cap_0`:
  0x20, 0x40, 0x100, 0x800, 0x1000, 0x2000), `U` 0x4400 (`cap_2`), `I`
  0x2A00/0x2000 (`cap_3`/`cap_5`). Reading the writer's disassembly
  settled in three calls what random-seed emulation had not (the stubbed
  base-item struct always reads `ModelType` 0): disassemble a block
  first, then emulate for values.

- Update 2026-12-30 (#30): `U` 0x4400 of `cap_2` is decoded (0x400,
  0x4000; 0x10000 with it). The #27 note that its bytes after the four
  `SHORT`s "do not fit" came from reading the `I` header as a body: the
  0x4000 block is seven bit-buffer flags for the own PC, no body bytes.
  `cap_2` now stops at its next command, the player update `I` 0xD5FF
  (13 flags, its body runs to offset 0x7D with `BYTE n` + n × (`BYTE`
  0x41/0x42, `WORD`) lists). Still open: the `I` writer's flags — 0x1,
  0x2, 0x4, 0x8, 0x10, 0x20, 0x40, 0x80, 0x100, 0x200, 0x400, 0x800,
  0x2000, 0x4000 on live frames (`cap_2` 0xD5FF, `cap_3` 0x2A00, `cap_5`
  0x2000) — and the `U` flags 0x8, 0x10, 0x200, 0x20000 and up.
- Update 2026-12-30 (#30, later): `I` 0x2000 and the destroy's `BOOL`
  are decoded and `cap_5` parses whole. `I` 0x800 (`BOOL` under dummy
  state) and 0x200 (`BOOL`, `BOOL`, `DWORD`) are next; `cap_3` stops at
  `0x00000A00`, `cap_2` at 0xD5FF. `scratch/iupd.txt` is a trace of one
  run, not a full disassembly — disassemble the range from the binary
  (0x200 at 0x5ac89e, 0x2000 at 0x5abea4, 0x800 at 0x5ac0ed), and pass
  the flags to `urun.py` as `regs=r8=0x...`.
