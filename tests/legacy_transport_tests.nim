## M3.5 WP2 transport tests: LibHydrogen KX/envelope, platform identifier,
## BNCS/BNCR/BNVS/BNVR login fields, frame header/CRC/compression/fragments.

import std/[options, strutils, unittest]
import checksums/md5

import newnw/legacy_crypto
import newnw/legacy_frame
import newnw/legacy_client
import ../vendor/libhydrogen/hydrogen_shim

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i in 0 ..< s.len: result[i] = byte(s[i].ord)

proc hexOf(data: openArray[byte]): string =
  for b in data: result.add toHex(b, 2).toLowerAscii()

proc hexToStr(s: string): string =
  var i = 0
  while i + 1 < s.len:
    result.add char(parseHexInt(s[i .. i + 1]))
    i += 2

suite "legacy transport crypto":
  test "KX XX handshake derives matching session keys and envelopes":
    var serverKp: array[64, byte]
    var serverState: array[KxStateLen, byte]
    var serverSess: array[64, byte]
    var serverPeer: array[32, byte]
    hydro_kx_keygen(addr serverKp[0])
    var (client, pkt1) = startKx()
    var pkt2: array[KxPacket2Len, byte]
    check hydro_kx_xx_2(addr serverState[0], addr pkt2[0], addr pkt1[0], nil,
                        addr serverKp[0]) == 0
    var pkt3 = client.completeKx(pkt2)
    check hydro_kx_xx_4(addr serverState[0], addr serverSess[0],
                        addr serverPeer[0], addr pkt3[0], nil) == 0
    # client tx -> server rx, client rx <- server tx
    for i in 0 ..< 32:
      check client.sessionKp[32 + i] == serverSess[i]
      check client.sessionKp[i] == serverSess[32 + i]
    let goodId = [1'u8, 2, 3, 4]
    client.setConnId(goodId)
    var server = KxClient(sessionKp: serverSess)
    server.setConnId(goodId)
    let env = client.sealEnvelope("hello legacy")
    check env.len == 5 + "hello legacy".len + SecretboxOverhead
    check byte(env[0].ord) == EnvelopeTag
    let opened = server.openEnvelope(env)
    check opened.isSome and opened.get == "hello legacy"

    # wrong connection id / tampered ciphertext are rejected
    var wrongId = [9'u8, 9, 9, 9]
    var other = server
    other.setConnId(wrongId)
    check other.openEnvelope(env).isNone
    var tampered = env
    tampered[^1] = char(byte(tampered[^1].ord) xor 1)
    check server.openEnvelope(tampered).isNone

  test "platform identifier is the pisd secretbox with a zero key":
    let ident = platformIdentifier()
    check ident.len == 72
    check ident == ident.toLowerAscii
    check verifyPlatformIdentifier(ident)
    check not verifyPlatformIdentifier(ident, 0x0a'u8)
    check verifyPlatformIdentifier(platformIdentifier(0x0a'u8), 0x0a'u8)
    check not verifyPlatformIdentifier("zz" & ident[2 .. ^1])
    check not verifyPlatformIdentifier(ident[0 .. ^2])
    # randomized header: two calls differ but both verify
    check platformIdentifier() != ident

  test "BNCS layout matches SendBNCSMessage field order":
    let bncs = buildBncsMessage("p06player", "QR4YQENJ", 0xab21'u16,
                                platformIdentifierOverride = "00".repeat(36))
    check bncs.len == 129
    check bncs[0 .. 3] == "BNCS"
    check byte(bncs[4].ord) == 0x21
    check byte(bncs[5].ord) == 0xab
    check byte(bncs[6].ord) == 0x10
    check (uint16(byte(bncs[7].ord)) or (uint16(byte(bncs[8].ord)) shl 8)) ==
      8193
    check bncs[11] == '\x03' and bncs[12] == '\x00'
    check bncs[13] == '\x00'
    check bncs[14 .. 17] == "\0\0\0\0"
    check byte(bncs[18].ord) == 9
    check bncs[19 .. 27] == "p06player"
    check byte(bncs[28].ord) == 8
    check bncs[29 .. 36] == "QR4YQENJ"
    check byte(bncs[37].ord) == 0
    check byte(bncs[38].ord) == 0x0b
    check byte(bncs[39].ord) == 72
    check bncs[40 .. 111] == "00".repeat(36)
    # revision 37 LE, commit len + "26c6e573", postfix 17 LE
    check uint32(byte(bncs[112].ord)) == 37
    check bncs[113 .. 115] == "\0\0\0"
    check byte(bncs[116].ord) == 8
    check bncs[117 .. 124] == "26c6e573"
    check uint32(byte(bncs[125].ord)) == 17
    check bncs[126 .. 128] == "\0\0\0"

    # default identifier is a live platform identifier
    let bncs2 = buildBncsMessage("p06player", "QR4YQENJ", 1)
    check bncs2.len == 129
    check verifyPlatformIdentifier(bncs2[40 .. 111])

  test "BNCS DM connect type rides the same layout (offset 6 = 0x20)":
    # DM logins pass ConnectTypeGamemaster; the stock server skips master
    # key-auth for them (HandleBNVSMessage accepts via the connect-type
    # compare at playerinfo+0x80).
    let bncs = buildBncsMessage("p06observer", "QR4YQENJ", 0xab21'u16,
                                connectType = ConnectTypeGamemaster,
                                platformIdentifierOverride = "00".repeat(36))
    check bncs.len == 131  # same layout, name two chars longer
    check byte(bncs[6].ord) == 0x20
    check byte(bncs[18].ord) == 11
    check bncs[19 .. 29] == "p06observer"

  test "BNCR/BNVS/BNVR login message parsing and generation":
    let cr = parseBncr("BNCR\x01\x14\x50\x20" & "a".repeat(32) &
                       "\x20" & "b".repeat(32) & "\x20" & "c".repeat(32))
    check cr.ok
    check cr.marker == 0x50
    check cr.port == 0x1401          # LE bytes 01 14 -> 5121
    check cr.challenges == @["a".repeat(32), "b".repeat(32), "c".repeat(32)]

    let alt = parseBncr("BNCR\x01\x14\x56\x20" & "d".repeat(32) &
                        "\x20" & "e".repeat(32))
    check alt.ok and alt.marker == 0x56 and alt.challenges.len == 2

    let fail = parseBncr("BNCR\x01\x14\x52\x03")
    check not fail.ok and fail.errorCode == 3

    let priv = "CQ6RH-4MYHQ-NEPNK-J6KXD-LWCPT-79MCR-F3DNP"
    let pub = "QR4YQENJ"
    let bnvs = buildBnvsMessage(priv, pub, "x", cr.challenges)
    check bnvs[0 .. 5] == "BNVS\x50\x01"
    var off = 6
    var fields: seq[string]
    while off < bnvs.len:
      let n = byte(bnvs[off].ord).int
      inc off
      fields.add bnvs[off ..< off + n]
      off += n
    check fields.len == 3
    check fields[0].len == 40
    check fields[0][0 .. 7] == pub
    check fields[0][8 .. ^1] == getMD5(priv & cr.challenges[1])
    check fields[1] == getMD5(priv & cr.challenges[2])
    check fields[2] == getMD5("x" & cr.challenges[0])

    let okVr = parseBnvr("BNVRA" & "\x4d\xbe\x0c\x01" &
                         "\x01\x20\x00\x00" & "\x25\x00\x00\x00" &
                         "\x11\x00\x00\x00")
    check okVr.ok
    check okVr.build == 8193 and okVr.revision == 37 and okVr.postfix == 17
    let badVr = parseBnvr("BNVRR\x03")
    check not badVr.ok and badVr.errorCode == 3

suite "legacy frame layer":
  test "documented server frame parses and re-encodes byte-for-byte":
    # Captured live from stock nwserver 8193.37.17: ACK for client seq 0,
    # then DATA seq 0 carrying CNWMessage 50 11 02 (empty char list).
    let ackFrame = hexToStr("4d9782000000001000000000")
    let ack = parseFrame(ackFrame)
    check ack.isSome
    check ack.get.kind == FrameTypeAck
    check ack.get.seq == 0 and ack.get.ack == 0
    check ack.get.payload.len == 0
    check encodeAckFrame(0, 0) == ackFrame

    let dataFrameHex = "4d2f69000000000a0001000a50110209000000000071"
    let dataFrame = hexToStr(dataFrameHex)
    let fr = parseFrame(dataFrame)
    check fr.isSome
    check fr.get.seq == 0 and fr.get.ack == 0
    check fr.get.kind == FrameTypeData
    check fr.get.rawFlags == 0x0a
    check fr.get.fragmentCount == 1
    check fr.get.lengthField == 10
    check hexOf(toBytes(fr.get.payload)) == "50110209000000000071"
    check encodeFrame(0, 0, FrameTypeData, 0x0a, fr.get.payload, 1, 10) ==
      dataFrame

  test "CRC and header validation reject corrupt frames":
    let good = encodeFrame(7, 0xffff, FrameTypeData, 0x0b, "abc")
    check parseFrame(good).isSome
    var badCrc = good
    badCrc[^1] = char(byte(badCrc[^1].ord) xor 0x40)
    check parseFrame(badCrc).isNone
    var badMagic = good
    badMagic[0] = 'X'
    check parseFrame(badMagic).isNone
    check parseFrame(good[0 ..< 11]).isNone
    check parseFrame("").isNone

  test "compression roundtrip uses 4-byte LE length + zlib":
    let text = "The quick brown fox jumps over the lazy dog. ".repeat(20)
    let packed = compressPayload(text)
    check packed.len >= 4
    let statedLen = uint32(byte(packed[0].ord)) or
                    (uint32(byte(packed[1].ord)) shl 8) or
                    (uint32(byte(packed[2].ord)) shl 16) or
                    (uint32(byte(packed[3].ord)) shl 24)
    check statedLen == uint32(text.len)
    check packed.len < text.len  # repetitive text compresses
    check decompressPayload(packed) == text
    check decompressPayload(compressPayload("")) == ""

  test "frames fragment at 948 payload bytes and reassemble in order":
    var sender = initFrameSender()
    var receiver = initFrameReceiver()
    let msg = "0123456789".repeat(200)     # 2000 bytes -> 3 fragments
    let frames = sender.buildMessageFrames(InitialAck, msg, compress = false)
    check frames.len == 3
    check sender.sendSeq == 3
    let f0 = parseFrame(frames[0]).get
    let f1 = parseFrame(frames[1]).get
    let f2 = parseFrame(frames[2]).get
    check f0.fragmentCount == 3'u16
    check f1.fragmentCount == 0'u16 and f2.fragmentCount == 0'u16
    check f0.payload.len == 948
    check f1.payload.len == 948
    check f2.payload.len == 104
    check f0.seq == 0 and f1.seq == 1 and f2.seq == 2
    check f0.ack == InitialAck
    check (f0.rawFlags and FlagSingleRecipient) != 0
    check (f1.rawFlags and FlagSingleRecipient) == 0
    # deliver one at a time: only the third completes the message
    check receiver.receiveFrame(f0).len == 0
    check receiver.lastAcked() == 0
    check receiver.receiveFrame(f1).len == 0
    check receiver.lastAcked() == 1
    let got = receiver.receiveFrame(f2)
    check got.len == 1 and got[0] == msg
    check receiver.lastAcked() == 2
    # duplicate/out-of-order frames are ignored
    check receiver.receiveFrame(f0).len == 0
    check receiver.nextSeq == 3

  test "compressed message frames decompress on receive":
    var sender = initFrameSender()
    var receiver = initFrameReceiver()
    let msg = "abracadabra ".repeat(30)    # 360 bytes >= 128 threshold
    let frames = sender.buildMessageFrames(0xffff'u16, msg, compress = true)
    check frames.len == 1
    let fr = parseFrame(frames[0]).get
    check (fr.rawFlags and FlagNetCompressed) != 0
    check fr.payload.len < msg.len
    let got = receiver.receiveFrame(fr)
    check got.len == 1 and got[0] == msg
    # below threshold stays uncompressed
    var s2 = initFrameSender()
    let small = s2.buildMessageFrames(0'u16, "tiny", compress = true)
    let smallFr = parseFrame(small[0]).get
    check (smallFr.rawFlags and FlagNetCompressed) == 0
    check smallFr.payload == "tiny"

  test "ACK frames do not consume sequence numbers or deliver messages":
    var receiver = initFrameReceiver()
    let ackFrame = parseFrame(encodeAckFrame(0, 0xffff)).get
    check receiver.receiveFrame(ackFrame).len == 0
    check receiver.nextSeq == 0
    check receiver.lastAcked() == 0xffff'u16

suite "M3.5 WP3 batched datagrams and version guard":
  test "batched datagram entries parse and deliver every message":
    # The stock server batches small CNW messages into one datagram: the
    # first 12-byte header carries magic/CRC/seq/ack, later entries reuse
    # the same 12-byte header slot with zero bytes 0-6 and their own
    # flags/fragment-count/length.
    let first = encodeFrame(0, 0, FrameTypeData, 0x0a, "first", 1, 5)
    var second = newString(FrameHeaderLen)
    second[7] = char(0x0a)
    second[8] = char(0)
    second[9] = char(1)
    second[10] = char(0)
    second[11] = char(7)
    second.add "second!"
    var batch = first & second
    let crc = uint16(rawCrc32(batch.toOpenArrayByte(3, batch.len - 1)) and
                     0xFFFF'u32)
    batch[1] = char((crc shr 8) and 0xFF)
    batch[2] = char(crc and 0xFF)

    let frames = parseFrames(batch)
    check frames.len == 2
    check frames[0].kind == FrameTypeData
    check frames[0].seq == 0 and frames[0].ack == 0
    check frames[0].rawFlags == 0x0a
    check frames[0].payload == "first"
    check frames[1].kind == FrameTypeData
    check frames[1].rawFlags == 0x0a
    check frames[1].payload == "second!"
    check hexOf(toBytes(frames[1].payload)) == hexOf(toBytes("second!"))

    var rx = initFrameReceiver()
    let got = rx.receiveDatagram(frames)
    check got.len == 2
    check got[0] == "first"
    check got[1] == "second!"
    check rx.nextSeq == 1
    # Re-delivering the same datagram is ignored (sequence consumed once).
    check rx.receiveDatagram(frames).len == 0
    check rx.nextSeq == 1

  test "truncated batched datagram is rejected":
    let first = encodeFrame(0, 0, FrameTypeData, 0x0a, "first", 1, 5)
    var second = newString(FrameHeaderLen)
    second[7] = char(0x0a)
    second[9] = char(1)
    second[11] = char(9)
    second.add "short"
    let batch = first & second
    check parseFrames(batch).len == 0

  test "BNVR build/rev version guard accepts only pinned server":
    let pinned = LoginResult(buildNumber: PinnedBuildNumber,
                             revision: PinnedRevision,
                             postfix: PinnedPostfix, challenges: 3)
    check isPinnedServerVersion(pinned)
    check versionString(pinned) == "build=8193 rev=37 postfix=17"
    var revDrift = pinned
    revDrift.revision = 36
    check not isPinnedServerVersion(revDrift)
    var buildDrift = pinned
    buildDrift.buildNumber = 8186
    check not isPinnedServerVersion(buildDrift)
