#!/usr/bin/env python3
"""P0.6 legacy protocol spike against a stock NWN:EE nwserver.

Verified flow (see reports/p0.6-legacy-protocol-spike.md):
  1. Hydro KX XX handshake: BNK1 (32B) -> BNK2 (80B) -> BNK3 (48B) -> BNK4
     (4-byte connection id).  Noise_XXpsk0+psk3_hydro1, psk = zero.
  2. Encrypted transport: UDP payload = 0x49 + conn_id(4) +
     hydro_secretbox(plain, msg_id=0, ctx="player", key=session.tx/rx).
  3. Login: BNCS -> BNCR (3 challenges) -> BNVS -> BNVR success.
     BNVS values (accepted by stock 8193.37.17 server):
       title1 = public CD key (8) + MD5(private_key + challenge[1])
       title2 = MD5(private_key + challenge[2])
       title3 = MD5(player_password + challenge[0])
  4. Optional: send a frame (12-byte header + payload) and decrypt replies.

The BNCS body is replayed from a reference client capture (--bncs-file, hex):
its 73-byte client-auth blob is not generated here yet.
"""
import argparse
import ctypes
import hashlib
import os
import re
import socket
import struct
import sys

BNCS_TEMPLATE = None  # loaded from --bncs-file


def load_hydro(path):
    lib = ctypes.CDLL(path)
    lib.hydro_kx_keygen.argtypes = [ctypes.c_void_p]
    lib.hydro_kx_xx_1.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
    lib.hydro_kx_xx_3.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p,
                                  ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p,
                                  ctypes.c_void_p]
    lib.hydro_kx_xx_3.restype = ctypes.c_int
    lib.hydro_secretbox_encrypt.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                            ctypes.c_size_t, ctypes.c_uint64,
                                            ctypes.c_char_p, ctypes.c_void_p]
    lib.hydro_secretbox_encrypt.restype = ctypes.c_int
    lib.hydro_secretbox_decrypt.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                            ctypes.c_size_t, ctypes.c_uint64,
                                            ctypes.c_char_p, ctypes.c_void_p]
    lib.hydro_secretbox_decrypt.restype = ctypes.c_int
    return lib


def read_cdkey(path):
    key = None
    with open(path) as f:
        for line in f:
            m = re.match(r'\s*YourKey\s*=\s*(\S+)', line)
            if m:
                key = m.group(1)
                break
    if not key:
        raise SystemExit('no YourKey in ' + path)
    return key


def length_prefixed(data, off):
    out = []
    while off < len(data):
        n = data[off]
        off += 1
        out.append(data[off:off + n].decode())
        off += n
    return out


def lp(s):
    b = s.encode()
    return bytes([len(b)]) + b


def crc16_frame(frame):
    """CNetLayerInternal::CRCBlock: raw CRC-32 (poly 0xedb88320) over bytes[3:]
    with init 0 and no final xor; low 16 bits stored big-endian at [1..2]."""
    crc = 0
    for b in frame[3:]:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0xEDB88320 if crc & 1 else crc >> 1
    crc &= 0xFFFFFFFF
    return bytes([frame[0], (crc >> 8) & 0xFF, crc & 0xFF]) + frame[3:]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--host', default='127.0.0.1')
    ap.add_argument('--port', type=int, default=5121)
    ap.add_argument('--hydrogen-lib', default='/tmp/nwn-legacy-libhydrogen/libhydrogen.so')
    ap.add_argument('--cdkey-ini',
                    default=os.path.expanduser('~/.local/share/Neverwinter Nights/cdkey.ini'))
    ap.add_argument('--bncs-file', required=True,
                    help='hex of the reference client BNCS plaintext message')
    ap.add_argument('--public-key', required=True, help='8-character public CD key')
    ap.add_argument('--password', default='x')
    ap.add_argument('--frame-hex', default=None,
                    help='optional client frame plaintext to send after login')
    ap.add_argument('--timeout', type=float, default=3.0)
    args = ap.parse_args()

    lib = load_hydro(args.hydrogen_lib)
    key = read_cdkey(args.cdkey_ini)
    md5 = lambda s: hashlib.md5(s.encode()).hexdigest()
    addr = (args.host, args.port)

    # 1. Hydro KX XX handshake
    state = ctypes.create_string_buffer(160)
    static_kp = ctypes.create_string_buffer(64)
    lib.hydro_kx_keygen(static_kp)
    pkt1 = ctypes.create_string_buffer(32)
    lib.hydro_kx_xx_1(state, pkt1, None)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(args.timeout)
    s.sendto(b'BNK1' + pkt1.raw, addr)
    resp, _ = s.recvfrom(4096)
    if resp[:4] != b'BNK2' or len(resp) != 84:
        raise SystemExit('bad BNK2: %r' % resp[:16])
    pkt3 = ctypes.create_string_buffer(48)
    sess = ctypes.create_string_buffer(64)
    peer_pk = ctypes.create_string_buffer(32)
    if lib.hydro_kx_xx_3(state, sess, pkt3, peer_pk, resp[4:], None, static_kp) != 0:
        raise SystemExit('hydro_kx_xx_3 failed')
    s.sendto(b'BNK3' + pkt3.raw, addr)
    resp, _ = s.recvfrom(4096)
    if resp[:4] != b'BNK4' or len(resp) != 8:
        raise SystemExit('bad BNK4: %r' % resp[:16])
    conn = resp[4:]
    rx, tx = sess.raw[:32], sess.raw[32:]
    print('handshake ok conn=%s' % conn.hex())

    def send_enc(plain, key_bytes):
        c = ctypes.create_string_buffer(len(plain) + 36)
        if lib.hydro_secretbox_encrypt(c, plain, len(plain), 0, b'player\x00\x00',
                                       key_bytes) != 0:
            raise SystemExit('secretbox encrypt failed')
        s.sendto(b'\x49' + conn + c.raw, addr)

    def recv_enc(timeout):
        s.settimeout(timeout)
        try:
            d, _ = s.recvfrom(65535)
        except socket.timeout:
            return None
        if d[:1] != b'\x49' or d[1:5] != conn:
            return ('raw', d)
        c = d[5:]
        out = ctypes.create_string_buffer(len(c))
        if lib.hydro_secretbox_decrypt(out, c, len(c), 0, b'player\x00\x00', rx) != 0:
            return ('decrypt_fail', d)
        return out.raw[:len(c) - 36]

    # 2. BNCS -> BNCR
    bncs = bytes.fromhex(open(args.bncs_file).read().strip())
    send_enc(bncs, tx)
    bncr = None
    for _ in range(10):
        r = recv_enc(args.timeout)
        if r is None:
            break
        if isinstance(r, tuple):
            raise SystemExit('unexpected %s %s' % r)
        if r[:4] == b'BNCR':
            bncr = r
            break
    if bncr is None or len(bncr) <= 8 or bncr[6] != 0x50:
        raise SystemExit('login rejected at BNCS/BNCR: %r' % (bncr,))
    challenges = length_prefixed(bncr, 7)
    if len(challenges) != 3:
        raise SystemExit('unexpected BNCR challenges: %r' % challenges)
    print('BNCR ok challenges=%d port=%d' %
          (len(challenges), struct.unpack('<H', bncr[4:6])[0]))

    # 3. BNVS -> BNVR
    f1 = args.public_key + md5(key + challenges[1])
    f2 = md5(key + challenges[2])
    f3 = md5(args.password + challenges[0])
    bnvs = b'BNVS' + bytes([0x50, 0x01]) + lp(f1) + lp(f2) + lp(f3)
    send_enc(bnvs, tx)
    bnvr = None
    for _ in range(10):
        r = recv_enc(args.timeout)
        if r is None:
            break
        if isinstance(r, tuple):
            raise SystemExit('unexpected %s %s' % r)
        if r[:4] == b'BNVR':
            bnvr = r
            break
    if bnvr is None or len(bnvr) != 21 or bnvr[4] != 0x41:
        raise SystemExit('login rejected at BNVS/BNVR: %r' % (bnvr,))
    build, rev = struct.unpack('<II', bnvr[9:17])
    print('BNVR login ok build=%d rev=%d' % (build, rev))

    # 4. Optional frame transport check
    if args.frame_hex:
        frame = crc16_frame(bytes.fromhex(args.frame_hex))
        send_enc(frame, tx)
        print('sent frame len=%d' % len(frame))
        for _ in range(10):
            r = recv_enc(1.0)
            if r is None:
                break
            if isinstance(r, tuple):
                print('frame raw %s %d' % (r[0], len(r[1])))
            else:
                print('frame pt len=%d %s' % (len(r), r[:4].hex()))


if __name__ == '__main__':
    main()
