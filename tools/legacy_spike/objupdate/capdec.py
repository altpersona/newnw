#!/usr/bin/env python3
"""Decode captured 0x05/0x01 GameObjUpdate messages.

For every command in a capture the emulator runs the stock writer with that
exact (type, flags) under a battery of dummy inputs; a backtracking decoder
must consume every message exactly.  A trace covers the whole command,
nested writers included (the 'U' writer emits a 'P' command before its own
header when appearance bits are set), and entries starting '>' mark where a
nested writer begins; they consume nothing.

usage: capdec.py <binary> <capture.bin>...
env: TYPES=5,6,... RSEEDS=80 V=1 (variant per command) D=1 (decoded fields)
     DBG=1 (search trace) MAXINS=60000 OBJUPD_CACHE=/tmp/objupd-cache.pkl
"""
import os
import pickle
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emu  # noqa: E402

BIN, CAPS = sys.argv[1], sys.argv[2:]
TYPES = [int(x) for x in os.environ.get('TYPES', '5,6,7,9,10,3').split(',')]
# (stub return policy, dummy fill, null last-update pointers): zero fill
# leaves std::map members malformed (rb-tree loops never end), the self fill
# makes every map empty but breaks virtual calls; random seeds explore branches.
CONFIGS = [('ptr', 0, 0), ('nptr', 0, 0), ('ptr', 'self', 0), ('nptr', 'self', 0),
           ('ptr', 255, 0), ('nptr', 255, 0), ('ptr', 0, 1), ('nptr', 0, 1)] + \
          [('rnd', s, 0) for s in range(int(os.environ.get('RSEEDS', '80')))]
VERBOSE = os.environ.get('V') == '1'
FIELDS = os.environ.get('D') == '1'
MAXINS = int(os.environ.get('MAXINS', '60000'))
CACHE = os.environ.get('OBJUPD_CACHE', '/tmp/objupd-cache.pkl')
img = emu.Image(BIN)
cache = {}
if os.path.exists(CACHE):
    cache = pickle.load(open(CACHE, 'rb'))


def short(name):
    return name.rsplit('::', 1)[-1]


def canon(st):
    """Primitive writes with args (minus `this`), '>' markers at nested writers."""
    out, nested, k = [], st['nested'], 0
    for full, a in st['calls']:
        while k < len(nested) and nested[k][1] <= len(out):
            out.append(('>' + short(nested[k][0]), ()))
            k += 1
        out.append((short(full), tuple(p for p in a[1:] if not isinstance(p, str))))
    return tuple(out)


def trace(fn, t, key, mode, fill, nul):
    global cache
    k = (fn, t, key, mode, fill, nul)
    if k not in cache:
        lu = 0 if nul else emu.OBJ + 0x30000
        if fn == 'U':
            regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': lu, 'r8': key, 'r9': key}
            sub, objreg = 'WriteGameObjUpdate_UpdateObject', 'rdx'
        elif fn == 'P':
            regs = {'rdi': 'msg', 'rsi': 'obj', 'rdx': lu, 'rcx': key, 'r8': 'player'}
            sub, objreg = 'WriteGameObjUpdate_UpdateAppearance', 'rsi'
        elif fn == 'A':
            regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': emu.OBJ + 0x40000,
                    'r8': emu.OBJ + 0x50000}
            sub, objreg = 'CreateNewLastUpdateObject', 'rdx'
        else:
            regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': (0 if nul else emu.OBJ + 0x60000),
                    'rcx': lu, 'r8': key, 'r9': key}
            sub, objreg = 'WriteGameObjUpdate_PlayerUpdate', 'rdx'
        st = emu.run(img, sub, regs=regs, typ=t, objreg=objreg, ret=mode, fill=fill,
                     maxins=MAXINS, rand_seed=fill if mode == 'rnd' else None)
        cache[k] = canon(st) if st['done'] and st['err'] is None else None
    return cache[k]


def union(ts):
    return [x for i, x in enumerate(ts) if x and x not in ts[:i]]


FAIL = []


def fnum(x):
    return ('%.6g' % x) if isinstance(x, float) else str(x)


K1 = {'WriteCHAR': 'C', 'WriteBYTE': 'b', 'WriteWORD': 'w', 'WriteDWORD': 'd', 'WriteINT': 'i',
      'WriteSHORT': 'h', 'WriteBOOL': 'B', 'WriteFLOAT': 'f', 'WriteDOUBLE': 'F',
      'WriteCExoString': 'S', 'WriteCExoLocStringServer': 'LS', 'WriteOBJECTIDServer': 'O',
      'WriteCResRef': 'R'}


def compact(var):
    out = []
    for n, a in var:
        if n.startswith('>'):
            out.append(n)
            continue
        k = K1.get(n, '>' + n)
        a = list(a)
        if k in ('O', 'B', 'LS', 'S') or (k == 'b' and a in ([8], [8, 1])) or \
           (k == 'w' and a == [16]) or (k == 'd' and a == [32]) or (k == 'h' and a == [16]) or \
           (k == 'i' and a == [32]):
            out.append(k)
        else:
            out.append(k + '(%s)' % ','.join(fnum(x) for x in a))
    return ' '.join(out)


class EOF(Exception):
    pass


class Rd:
    def __init__(s, body, bits):
        s.body, s.bits = body, bits
        s.p = 0
        s.nb = 8 * (len(bits) - 1) + (bits[0] >> 5) if bits else 0
        s.bp = 3

    def clone(s):
        r = Rd.__new__(Rd)
        r.__dict__.update(s.__dict__)
        return r

    def bit(s):
        if s.bp >= s.nb:
            raise EOF()
        b = (s.bits[s.bp >> 3] >> (7 - (s.bp & 7))) & 1
        s.bp += 1
        return b

    def raw(s, n):
        if n < 0 or s.p + n > len(s.body):
            raise EOF()
        v = s.body[s.p:s.p + n]
        s.p += n
        return v

    def u(s, w):
        rem, res = w, 0
        if rem > 31:
            res = int.from_bytes(s.raw(4), 'little')
            rem -= 32
        if rem > 15:
            res = (res << 16) | int.from_bytes(s.raw(2), 'little')
            rem -= 16
        if rem > 7:
            res = (res << 8) | s.raw(1)[0]
            rem -= 8
        for _ in range(rem):
            res = (res << 1) | s.bit()
        return res

    def sg(s, w):
        neg = s.bit()
        m = s.u(w - 1)
        return -m if neg else m


def fld(rd, n, a):
    a = list(a)
    w = a[0] if a else None
    if n == 'WriteCHAR':
        return rd.raw(1)[0]
    if n == 'WriteBYTE':
        return rd.u(w if w is not None and w < 8 else 8)
    if n == 'WriteWORD':
        return rd.u(w if w is not None else 16)
    if n == 'WriteDWORD':
        return rd.u(w if w is not None else 32)
    if n == 'WriteINT':
        return int.from_bytes(rd.raw(4), 'little', signed=True) if w in (None, 32) else rd.sg(w)
    if n == 'WriteSHORT':
        return int.from_bytes(rd.raw(2), 'little', signed=True) if w in (None, 16) else rd.sg(w)
    if n == 'WriteBOOL':
        return rd.bit()
    if n == 'WriteFLOAT':
        if len(a) == 2:
            rng, bits = a
            if rng == 1.0 and bits == 32:
                return struct.unpack('<f', rd.raw(4))[0]
            return rd.u(bits) / rng
        lo, hi, bits = a
        return lo + rd.u(bits) * (hi - lo) / ((1 << bits) - 1)
    if n == 'WriteDOUBLE':
        rng, bits = a
        if rng == 1.0 and bits == 64:
            return struct.unpack('<d', rd.raw(8))[0]
        return rd.u(bits) / rng
    if n == 'WriteCExoString':
        ln = int.from_bytes(rd.raw(4), 'little', signed=True)
        if ln < 0:
            raise EOF()
        return rd.raw(ln)
    if n == 'WriteCExoLocStringServer':
        if rd.bit():
            return ('ref', rd.bit(), rd.u(32))
        ln = int.from_bytes(rd.raw(4), 'little', signed=True)
        if ln < 0:
            raise EOF()
        return rd.raw(ln)
    if n == 'WriteOBJECTIDServer':
        return rd.u(32)
    if n == 'WriteCResRef':
        return rd.raw(16)
    raise EOF()


def run_fields(rd, var):
    vals = []
    for n, a in var:
        if n.startswith('>'):
            vals.append(n)
            continue
        vals.append(fld(rd, n, a))
    return vals


NODES = 0
LETTERS = {0x41: 'A', 0x50: 'P', 0x55: 'U', 0x49: 'I'}


def decode(msg, limit=3):
    global NODES
    NODES = 0
    be = int.from_bytes(msg[3:7], 'little')
    body, bits = msg[7:be], msg[be:]
    results = []

    def gen_cmd(rd):
        ch = rd.body[rd.p]
        t = rd.body[rd.p + 1] if rd.p + 1 < len(body) else -1
        if ch == 0x44 and rd.p + 6 <= len(body):
            r = rd.clone()
            vals = run_fields(r, [('WriteCHAR', ()), ('WriteBYTE', (8, 1)), ('WriteOBJECTIDServer', ())])
            yield r, ('D', t, vals[2], None, [], vals, 0)
            return
        if ch == 0x41 and t in TYPES:
            cands = [v for v in union([trace('A', t, 0, m, f, n) for m, f, n in CONFIGS])]
            fl = None
        elif ch == 0x50 and t in TYPES and rd.p + 8 <= len(body):
            fl = int.from_bytes(rd.body[rd.p + 6:rd.p + 8], 'little')
            cands = [v for v in union([trace('P', t, fl, m, f, n) for m, f, n in CONFIGS])]
        elif ch in (0x55, 0x49) and rd.p + (10 if ch == 0x55 else 7) <= len(body):
            fn = 'U' if ch == 0x55 else 'I'
            tt = t if fn == 'U' else 0
            fl = int.from_bytes(rd.body[rd.p + 6:rd.p + 10 if fn == 'U' else rd.p + 8], 'little')
            if fn == 'U' and tt not in TYPES:
                FAIL.append(('type?', ch, t, fl, rd.p))
                return
            cands = [v for v in union([trace(fn, tt, fl, m, f, n) for m, f, n in CONFIGS])]
        else:
            FAIL.append(('letter?', ch, t, None, rd.p))
            return
        if os.environ.get('DBG'):
            print('DBG p=%d ch=%s t=%d cands=%d' % (rd.p, LETTERS.get(ch, '%#x' % ch), t, len(cands)))
            for c in cands[:6]:
                print('      ' + compact(c)[:200])
        for vi, var in enumerate(cands):
            r = rd.clone()
            try:
                vals = run_fields(r, var)
            except (EOF, IndexError, struct.error):
                continue
            if ch in (0x41, 0x50, 0x55):
                oid = int.from_bytes(rd.body[rd.p + 2:rd.p + 6], 'little') & 0x7fffffff
            else:
                oid = int.from_bytes(rd.body[rd.p + 1:rd.p + 5], 'little') & 0x7fffffff
            yield r, (LETTERS[ch], t, oid, fl, var, vals, vi)
        FAIL.append(('novar', ch, t, fl, rd.p))

    def dfs(rd, out):
        global NODES
        if len(results) >= limit:
            return
        if rd.p == len(body) and rd.bp == rd.nb:
            results.append(out)
            return
        NODES += 1
        if NODES > 300000:
            raise RuntimeError('search too large')
        for r2, rec_ in gen_cmd(rd):
            dfs(r2, out + [rec_])

    try:
        dfs(Rd(body, bits), [])
    except RuntimeError as e:
        return None, str(e)
    return results, None


def show(rd_vals, var):
    out = []
    for n, v in zip(var, rd_vals):
        if n[0].startswith('>'):
            out.append('|' + n[0][1:][:34])
            continue
        name, a = n
        if isinstance(v, (bytes, bytearray)):
            s = '%s=%r' % (K1.get(name, name), bytes(v[:24]))
        elif isinstance(v, float):
            s = '%s=%.6g' % (K1.get(name, name), v)
        else:
            s = '%s=%s' % (K1.get(name, name), ('%#x' % v) if K1.get(name) == 'O' else v)
        if K1.get(name) in ('b', 'w', 'd', 'h', 'i', 'f', 'F', 'LS'):
            s += '{%s}' % ','.join(fnum(x) for x in a)
        out.append(s)
    return ' '.join(out)


USED = {}
for cap in CAPS:
    msg = open(cap, 'rb').read()
    if msg[2] != 1:
        print('%s: not 0x05/0x01 (minor %d subtype %d), skipped' % (os.path.basename(cap), msg[1], msg[2]))
        continue
    del FAIL[:]
    res, err = decode(msg)
    if not res:
        fails = sorted({(f[0], chr(f[1]) if 32 <= f[1] < 127 else '%#x' % f[1], f[2], f[3]) for f in FAIL}, key=repr)
        print('%s: NO PARSE (%s) len=%d fails=%s' % (os.path.basename(cap), err, len(msg),
                                                   ['%s %s t=%s fl=%s' % x for x in fails][:6]))
        continue
    print('%s: OK len=%d parses>=%d nodes=%d' % (os.path.basename(cap), len(msg), len(res), NODES))
    for tag, t, oid, fl, var, vals, vi in res[0]:
        line = '  %s t=%d id=%#x' % (tag, t, oid) + (' flags=%#x' % fl if fl is not None else '')
        line += ' [%d bytes]' % sum(len(v) for v in vals if isinstance(v, (bytes, bytearray)))
        print(line[:100])
        key = (tag, t, fl)
        if key not in USED:
            USED[key] = (var, cap)
        if VERBOSE:
            print('      ' + compact(var)[:600])
        if FIELDS:
            print('      ' + show(vals, var)[:900])
pickle.dump(cache, open(CACHE, 'wb'))
if os.environ.get('TABLE', '1') == '1':
    print('--- live field table (variants used by exact parses) ---')
    for (tag, t, fl), (var, cap) in sorted(USED.items(), key=lambda x: (x[0][0], x[0][1], x[0][2] or 0)):
        print('%s t=%d flags=%s: %s' % (tag, t, ('%#x' % fl) if fl is not None else '-', compact(var))[:900])
