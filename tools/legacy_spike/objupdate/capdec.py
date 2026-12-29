#!/usr/bin/env python3
"""Decode captured 0x05/0x01 GameObjUpdate messages.

Default, per flag bit: the emulator runs the stock writer once per single
flag bit of a command under a battery of dummy inputs; every clean run
yields that bit's block as a token list (each Write* primitive with the
address of its call instruction, a '>' token where a nested writer begins).
Two shapes fold into loops: a call-site pattern that repeats with a backward
jump inside one function between the repeats (count = the integer written
just before it, when there is one), and a run of nested writers of one family
(WriteInventorySlot{Delete,Update,Add}; members the block runs never reach
are emulated on their own).  Blocks go out in emission order, read from
all-bits runs.  A backtracking walk sets the bits in that order, tries each
block variant found for a bit, and must consume every message exactly.

WHOLE=1: whole-command sampling instead (each command's exact type+flags
under the battery); it cannot reach the live path through many branches.

usage: capdec.py <binary> <capture.bin>...
env: TYPES=5,6,... RSEEDS=80 V=1 (shape per block) D=1 (decoded fields)
     DBG=1 (search trace) WHOLE=1 ORDERS=1 MAXINS=60000
     OBJUPD_CACHE=/tmp/objupd-cache.pkl
"""
import bisect
import os
import pickle
import re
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
BASECFG = CONFIGS[:6]
WHOLE = os.environ.get('WHOLE') == '1'
VERBOSE = os.environ.get('V') == '1'
FIELDS = os.environ.get('D') == '1'
MAXINS = int(os.environ.get('MAXINS', '60000'))
CACHE = os.environ.get('OBJUPD_CACHE', '/tmp/objupd-cache.pkl')
img = emu.Image(BIN)
cache = pickle.load(open(CACHE, 'rb')) if os.path.exists(CACHE) else {}
STARTS = sorted(img.syms)
HI = img.base + max(v + m for v, m, _, _ in img.segs)


def short(name):
    return name.rsplit('::', 1)[-1]


def fnum(x):
    return ('%.6g' % x) if isinstance(x, float) else str(x)


K1 = {'WriteCHAR': 'C', 'WriteBYTE': 'b', 'WriteWORD': 'w', 'WriteDWORD': 'd', 'WriteINT': 'i',
      'WriteSHORT': 'h', 'WriteBOOL': 'B', 'WriteFLOAT': 'f', 'WriteDOUBLE': 'F',
      'WriteCExoString': 'S', 'WriteCExoLocStringServer': 'LS', 'WriteOBJECTIDServer': 'O',
      'WriteCResRef': 'R'}
INTN = {'WriteBYTE', 'WriteWORD', 'WriteDWORD', 'WriteINT', 'WriteSHORT', 'WriteCHAR'}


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


SUB = {'U': ('WriteGameObjUpdate_UpdateObject', 'rdx'), 'P': ('WriteGameObjUpdate_UpdateAppearance', 'rsi'),
       'A': ('CreateNewLastUpdateObject', 'rdx'), 'I': ('WriteGameObjUpdate_PlayerUpdate', 'rdx')}
NB = {'P': 16, 'U': 32, 'I': 16}
HDRV = {'P': [('WriteCHAR', ()), ('WriteBYTE', (8, 1)), ('WriteOBJECTIDServer', ()), ('WriteWORD', ())],
        'U': [('WriteCHAR', ()), ('WriteBYTE', (8, 1)), ('WriteOBJECTIDServer', ()), ('WriteDWORD', ())],
        'I': [('WriteCHAR', ()), ('WriteOBJECTIDServer', ()), ('WriteWORD', ())]}
FNOFF = {'P': (6, 8), 'U': (6, 10), 'I': (5, 7)}    # where the flags sit in the header
TYPEOF = {v: k for k, v in emu.VT_CLS.items()}


def owner(a):
    i = bisect.bisect_right(STARTS, a) - 1
    if i < 0:
        return None
    s = STARTS[i]
    return s if a <= s + max(img.fsize.get(s, 0), 1) else None


def backedge(tr, t1, t2):
    """A taken jump to a lower address inside one function between trace indices (t1, t2]."""
    for j in range(t1 + 1, t2 + 1):
        a, b = tr[j - 1][0], tr[j][0]
        if b < a < HI:
            oa = owner(a)
            if oa is not None and oa == owner(b) and b != oa:
                return True
    return False


def toks(st):
    """Run tokens.  Primitive: ('p', call site, primitive, args, entry-level site, next token at
    that call site, backward jump before it); nested writer start: ('n', None, writer, (), ...)."""
    out, tri, nested, k, j = [], [], st['nested'], 0, 0
    tr = st['tr']
    for i, (full, a) in enumerate(st['calls']):
        while k < len(nested) and nested[k][1] <= i:
            out.append(['n', None, short(nested[k][0]), (), nested[k][2], None, False])
            tri.append(None)
            k += 1
        while not (tr[j][2] or '').startswith('W '):
            j += 1
        out.append(['p', tr[j - 1][0] if tr[j - 1][2] is None else None, short(full),
                    tuple(p for p in a[1:] if not isinstance(p, str)), st['sites'][i], None, False])
        tri.append(j)
        j += 1
    last = {}
    for i, x in enumerate(out):
        if x[0] != 'p' or x[1] is None:
            continue
        if x[1] in last:
            p = last[x[1]]
            out[p][5], out[p][6] = i, backedge(tr, tri[p], tri[i])
        last[x[1]] = i
    return [tuple(x) for x in out]


def regs_for(mn, t, key):
    """Registers for a direct run of a nested writer: pointer parameters by class."""
    name, args, has_this = emu.sig_of(img, mn)
    base = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': emu.OBJ + 0x30000, 'r8': key, 'r9': key}
    poke, objreg, ni, nx = [], 'rdx', 1 if has_this else 0, 0
    for a in args or []:
        a = a.strip()
        if re.search(r'\b(float|double|__m128d?|__m256)\b', a):
            continue
        r = emu.REGS[ni].lower()
        ni += 1
        m = re.search(r'\bC?NWS(\w+)\s*\*$', a)
        if not m:
            base[r] = key
        elif m.group(1) == 'Player':
            base[r] = 'player'
        elif 'LastUpdateObject' in m.group(1):
            base[r] = emu.OBJ + (0x60000 if 'Player' in m.group(1) else 0x30000)
        elif m.group(1) == 'Creature':
            base[r], objreg = 'obj', r
        else:
            p, nx = emu.OBJ + 0x80000 + 0x1000 * nx, nx + 1
            base[r] = p
            if TYPEOF.get('CNWS' + m.group(1)) is not None and img.vtable('CNWS' + m.group(1)) is not None:
                poke += [(p + 0xc, bytes([TYPEOF['CNWS' + m.group(1)]])),
                         (p, struct.pack('<Q', img.base + img.vtable('CNWS' + m.group(1)) + 16))]
    return base, objreg, poke


def trace(fn, t, key, mode, fill, nul, entry=None):
    """Tokens of one emulated writer run, None when it did not finish cleanly."""
    k = (entry or fn, t, key, mode, fill, nul)
    if k not in cache:
        lu, lu2 = (0 if nul else emu.OBJ + 0x30000), (0 if nul else emu.OBJ + 0x60000)
        if entry:
            regs, objreg, poke = regs_for(entry, t, key)
        elif fn == 'U':
            regs, objreg, poke = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': lu, 'r8': key, 'r9': key}, 'rdx', []
        elif fn == 'P':
            regs, objreg, poke = {'rdi': 'msg', 'rsi': 'obj', 'rdx': lu, 'rcx': key, 'r8': 'player'}, 'rsi', []
        elif fn == 'A':
            regs, objreg, poke = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': emu.OBJ + 0x40000,
                                  'r8': emu.OBJ + 0x50000}, 'rdx', []
        else:
            regs, objreg, poke = {'rdi': 'msg', 'rsi': 'player', 'rdx': lu2, 'rcx': lu, 'r8': key, 'r9': key}, 'rdx', []
        st = emu.run(img, entry or SUB[fn][0], regs=regs, typ=t, objreg=objreg, ret=mode, fill=fill,
                     maxins=MAXINS, rand_seed=fill if mode == 'rnd' else None, tr=True, poke=poke)
        # a run that stopped early (instruction limit, fault) still holds every write made
        # before it: keep it as a block prefix
        cache[k] = toks(st) if st['calls'] else None
    return cache[k]


def canon(T):
    return tuple((('>' + x[2]) if x[0] == 'n' else x[2], x[3]) for x in T)


def whole(fn, t, fl):
    """Whole-command variants: the exact type and flags under the battery."""
    out = []
    for m, f, n in CONFIGS:
        T = trace(fn, t, fl, m, f, n)
        if T and canon(T) not in out:
            out.append(canon(T))
    return out


def family(n):
    m = re.match(r'^(.+?)([A-Z][a-z0-9]+)$', n)
    return m.group(1) if m else n


BLOCKS, SITEBIT, SEGBODIES, EDGES, LOOPED, DONE = {}, {}, {}, {}, set(), set()
CURT = 0


def prevcount(out):
    return 'prev' if out and out[-1][0] == 'p' and out[-1][2] in INTN else None


def skey(nodes):
    return tuple(('L', n[1], skey(n[2])) if n[0] == 'L' else ('S', n[1], n[2]) if n[0] == 'S' else
                 (n[0], n[1] if n[0] == 'n' else compact([(n[2], n[3])])) for n in nodes)


def regbody(fam, name, nodes):
    SEGBODIES.setdefault((CURT, fam), {})[(name, skey(nodes))] = (name, nodes)


def fold(T, lo, hi):
    """Tokens [lo, hi) as nodes: ('p', site, primitive, args), ('n', writer), or a loop
    ('L'|'S', count, unit|family, repeats)."""
    out, i = [], lo
    while i < hi:
        if T[i][0] == 'n':
            segs, k = [], i
            while k < hi and T[k][0] == 'n':
                e = k + 1
                while e < hi and T[e][0] != 'n':
                    e += 1
                segs.append((k, fold(T, k + 1, e)))
                k = e
            fams = {family(T[m][2][1:]) for m, _ in segs}
            for m, nd in segs:
                regbody(family(T[m][2][1:]), T[m][2][1:], nd)
            if len(segs) >= 2 and len(fams) == 1:
                LOOPED.add((CURT, family(T[i][2][1:])))
                out.append(('S', prevcount(out), family(T[i][2][1:]), len(segs)))
            else:
                for m, nd in segs:
                    out.append(('n', T[m][2][1:]))
                    out.extend(nd)
            i = k
            continue
        L, hit = 1, 0
        while L <= (hi - i) // 2:
            if all(T[i + x][0] == 'p' and T[i + x][1] == T[i + L + x][1] and T[i + x][2] == T[i + L + x][2]
                   for x in range(L)):
                if T[i][5] is not None and T[i][5] <= i + L and T[i][6]:
                    hit = L
                break
            L += 1
        if hit:
            k = 2
            while i + hit * (k + 1) <= hi and all(
                    T[i + x][1] == T[i + hit * k + x][1] and T[i + x][2] == T[i + hit * k + x][2]
                    for x in range(hit)):
                k += 1
            out.append(('L', prevcount(out), fold(T, i, i + hit), k))
            i += hit * k
            continue
        out.append(('p', T[i][1], T[i][2], T[i][3]))
        i += 1
    return out


def block(fn, T):
    """Token range of the body: after the header, and after the appearance command the 'U'
    writer may emit first."""
    i = len(HDRV[fn])
    if fn == 'U':
        while i < len(T) and T[i][0] == 'n' and T[i][2].endswith('UpdateAppearance'):
            s = T[i][4]
            i += 1
            while i < len(T) and T[i][4] == s:
                i += 1
    return i, len(T)


def hdr_ok(fn, T):
    return bool(T) and [x[2] for x in T[:len(HDRV[fn])]] == [h[0] for h in HDRV[fn]]


def add_siblings(t):
    """Family members no block run reached: emulate each on its own."""
    names, subw = img.all_names(), img.subwriters()
    for (tt, fam), bodies in list(SEGBODIES.items()):
        if tt != t or (tt, fam) not in LOOPED:
            continue
        seen = {nm for nm, _ in bodies.values()}
        for a, full in names.items():
            n = full.rsplit('::', 1)[-1]
            if a not in subw or not n.startswith(fam) or n == fam or n in seen:
                continue
            seen.add(n)
            for key in (0, 2, 16, 32):
                for mode, fill, nul in CONFIGS:
                    T = trace(None, t, key, mode, fill, nul, entry=img.syms[a])
                    if T:
                        regbody(fam, n, fold(T, 0, len(T)))


def collect_bit(fn, t, b, cfgs):
    """Block variants of one flag bit from the runs in `cfgs` (first call wins the order)."""
    global CURT
    CURT = t
    for mode, fill, nul in cfgs:
        if (fn, t, b, mode, fill, nul) in DONE:
            continue
        DONE.add((fn, t, b, mode, fill, nul))
        T = trace(fn, t, 1 << b, mode, fill, nul)
        if not hdr_ok(fn, T):
            continue
        lo, hi = block(fn, T)
        nodes = fold(T, lo, hi)
        BLOCKS.setdefault((fn, t, b), {})[skey(nodes)] = nodes
        for x in T[lo:hi]:
            if x[0] == 'p' and x[1] is not None:
                SITEBIT.setdefault((fn, t, x[1]), set()).add(b)
    add_siblings(t)


def variants(fn, t, b):
    collect_bit(fn, t, b, CONFIGS)
    return list(BLOCKS.get((fn, t, b), {}).values())


def order_of(fn, t, fl=0):
    """Bits of a command in emission order, restricted to the flag bits set in `fl`.  Edges
    come from all-bits runs; a pair the all-bits runs never placed is run on its own."""
    global CURT
    CURT = t
    if (fn, t) not in EDGES:
        for b in range(NB[fn]):
            collect_bit(fn, t, b, BASECFG)
        edges, masks = {}, [(1 << NB[fn]) - 1]
    else:
        edges, masks = EDGES[(fn, t)], []
    bits = [b for b in range(NB[fn]) if fl >> b & 1]
    for a in bits:
        for b in bits:
            if a != b and b not in after(edges, a) and a not in after(edges, b):
                masks.append((1 << a) | (1 << b))
    for m in masks:
        for mode, fill, nul in BASECFG:
            T = trace(fn, t, m, mode, fill, nul)
            if not hdr_ok(fn, T):
                continue
            lo, hi = block(fn, T)
            seq = []
            for x in T[lo:hi]:
                bs = SITEBIT.get((fn, t, x[1]), set()) if x[0] == 'p' else set()
                if len(bs) == 1 and next(iter(bs)) not in seq:
                    seq.append(next(iter(bs)))
            for a in seq:
                edges[a] = set(seq[seq.index(a) + 1:]) | edges.get(a, set())
    EDGES[(fn, t)] = edges
    order = []
    while len(order) < len(bits):
        ready = [b for b in bits if b not in order and
                 all(b not in edges.get(a, ()) for a in bits if a not in order)]
        if not ready:
            break     # shared code emits both whichever way round: bit order for the rest
        order.append(min(ready))
    return order + [b for b in bits if b not in order]


def after(edges, a):
    seen, work = set(), list(edges.get(a, ()))
    while work:
        b = work.pop()
        if b not in seen:
            seen.add(b)
            work.extend(edges.get(b, ()))
    return seen


NODES = 0


def parse_loop(rd, count, alts, prev, t, cont):
    """Yield (reader, iterations) for a loop: exactly the integer written before it when the
    node is count-prefixed and that integer is usable (tried first), else any number."""
    n = prev if count == 'prev' and type(prev) is int and 0 <= prev < 8192 else None

    def rep(r, k, acc, closed):
        global NODES
        NODES += 1
        if NODES > 300000:
            raise RuntimeError('search too large')
        if closed:
            if k == n:
                for r2, _ in cont(r):
                    yield r2, acc
            return
        for r2, _ in cont(r):
            yield r2, acc
        for label, nodes in alts:
            for r2, v in parse_list(r, nodes, t):
                yield from rep(r2, k + 1, acc + [(label, nodes, v)], False)

    if n is not None:
        yield from rep(rd, 0, [], True)
    yield from rep(rd, 0, [], False)


def parse_list(rd, nodes, t):
    """Yield (reader, values) for every way `nodes` parse from rd; values line up with nodes."""
    def pl(r, k, prev):
        if k == len(nodes):
            yield r, []
        elif nodes[k][0] == 'n':
            for r2, v in pl(r, k + 1, prev):
                yield r2, [nodes[k][1]] + v
        elif nodes[k][0] == 'p':
            try:
                v = fld(r, nodes[k][2], nodes[k][3])
            except (EOF, IndexError, struct.error):
                return
            for r2, rest in pl(r, k + 1, v if type(v) is int else prev):
                yield r2, [v] + rest
        else:
            nd = nodes[k]
            alts = [(None, nd[2])] if nd[0] == 'L' else list(SEGBODIES.get((t, nd[2]), {}).values())
            for r2, v in parse_loop(r, nd[1], alts, prev, t, lambda x: pl(x, k + 1, None)):
                yield r2, [v]
    yield from pl(rd, 0, None)


LETTERS = {0x41: 'A', 0x50: 'P', 0x55: 'U', 0x49: 'I'}
FAIL = []


def decode(msg, limit=3):
    """Exact parses of one message: each a list of (tag, type, id, flags, shape, values)."""
    global NODES
    be = int.from_bytes(msg[3:7], 'little')
    body, bits = msg[7:be], msg[be:]

    def whole_cmd(rd, fn, t, fl):
        for var in whole(fn, t, fl):
            r = rd.clone()
            try:
                vals = run_fields(r, var)
            except (EOF, IndexError, struct.error):
                continue
            yield r, var, vals

    def gen_cmd(rd):
        if rd.p >= len(body):
            return
        ch = rd.body[rd.p]
        t = rd.body[rd.p + 1] if rd.p + 1 < len(body) else -1
        if ch == 0x44 and rd.p + 6 <= len(body):
            r = rd.clone()
            try:
                vals = run_fields(r, [('WriteCHAR', ()), ('WriteBYTE', (8, 1)), ('WriteOBJECTIDServer', ())])
            except (EOF, IndexError, struct.error):
                return
            yield r, ('D', t, vals[2], None, [('WriteCHAR', ()), ('WriteBYTE', (8, 1)), ('WriteOBJECTIDServer', ())], vals)
            return
        if ch == 0x41 and t in TYPES:
            for r, var, vals in whole_cmd(rd, 'A', t, 0):
                oid = int.from_bytes(rd.body[rd.p + 2:rd.p + 6], 'little') & 0x7fffffff
                yield r, ('A', t, oid, None, var, vals)
            FAIL.append(('novar', ch, t, None))
            return
        if ch == 0x41 or ch not in LETTERS:
            FAIL.append(('letter?', ch, t, None))
            return
        fn = LETTERS[ch]
        t = 0 if fn == 'I' else t
        if fn == 'U' and t not in TYPES:
            FAIL.append(('type?', ch, t, None))
            return
        a, e = FNOFF[fn]
        if rd.p + e > len(body):
            return
        fl = int.from_bytes(rd.body[rd.p + a:rd.p + e], 'little')
        oid = int.from_bytes(rd.body[rd.p + (1 if fn == 'I' else 2):rd.p + (5 if fn == 'I' else 6)],
                             'little') & 0x7fffffff
        r0 = rd.clone()
        try:
            run_fields(r0, HDRV[fn])
        except (EOF, IndexError, struct.error):
            return
        if WHOLE:
            for r, var, vals in whole_cmd(rd, fn, t, fl):
                yield r, (fn, t, oid, fl, var, vals)
            FAIL.append(('novar', ch, t, fl))
            return
        rem = order_of(fn, t, fl)

        def blocks(r, left, acc):
            if not left:
                yield r, acc
            for b in (left if FREE else left[:1]):
                vs = variants(fn, t, b)
                if not vs:
                    FAIL.append(('noblock', ch, t, 1 << b))
                for var in vs:
                    for r2, vals in parse_list(r, var, t):
                        yield from blocks(r2, [x for x in left if x != b], acc + [(b, var, vals)])

        def opened(r):
            yield from blocks(r, rem, [])
            if fn == 'U':    # a nested appearance command may open the body
                for r2, rec in gen_cmd(r):
                    if rec[0] == 'P':
                        yield from blocks(r2, rem, [('P', rec)])

        for r2, acc in opened(r0):
            yield r2, (fn, t, oid, fl, None, acc)

    def dfs(rd, out):
        global NODES
        if (rd.p, rd.bp) > best[0]:
            best[0], best[1] = (rd.p, rd.bp), out
        if len(results) >= limit:
            return
        if rd.p == len(body):
            if rd.bp == rd.nb:
                results.append(out)
            else:
                near.append((rd.nb - rd.bp, out))
            return
        NODES += 1
        if NODES > 300000:
            raise RuntimeError('search too large')
        for r2, rec in gen_cmd(rd):
            dfs(r2, out + [rec])

    best, where, near = [(0, 0), []], 'stuck at body offset 0', []
    for free in (False,) if WHOLE else (False, True):
        NODES, results = 0, []
        FREE = free
        try:
            dfs(Rd(body, bits), [])
        except RuntimeError as ex:
            return None, str(ex)
        if results:
            return results, 'free order' if FREE else ''
        if free is False:
            last = best[1][-1] if best[1] else None
            where = 'stuck at body offset %d after %s' % (
                best[0][0], ' '.join('%s %s' % (r[0], '%#x' % r[3] if r[3] is not None else '-') for r in best[1]) +
                (' +' + ' '.join('%#x' % (1 << i[0]) for i in last[5] if i[0] != 'P') if last and last[5] else ''))
    if near:    # every byte consumed: report the parse with the fewest bits left over
        return [min(near, key=lambda x: x[0])[1]], 'NEAR: bytes exact, %d bit(s) unconsumed' % min(
            near, key=lambda x: x[0])[0]
    return [], where


def ncompact(nodes):
    out = []
    for n in nodes:
        if n[0] == 'p':
            out.append(compact([(n[2], n[3])]))
        elif n[0] == 'n':
            out.append('>' + n[1][-18:])
        elif n[0] == 'L':
            out.append('%s[%s]' % ('#' if n[1] == 'prev' else '*', ' '.join(ncompact(n[2]))))
        elif n[0] == 'S':
            out.append('%s{%s}' % ('#' if n[1] == 'prev' else '*', n[2][-16:]))
    return ' '.join(out)


def fmtv(name, v):
    k = K1.get(name, name)
    if isinstance(v, (bytes, bytearray)):
        return '%s=%r' % (k, bytes(v[:24]))
    if isinstance(v, float):
        return '%s=%.6g' % (k, v)
    return '%s=%s' % (k, ('%#x' % v) if k == 'O' and type(v) is int else v)


def show(nodes, vals):
    out = []
    for n, v in zip(nodes, vals):
        if n[0] == 'p':
            out.append(fmtv(n[2], v))
        elif n[0] == 'n':
            out.append('|' + n[1][-20:])
        elif n[0] == 'L':
            out.append('x%d[%s]' % (len(v), ' ; '.join(' '.join(show(n[2], x)) for x in v[:5]) +
                                    (' ...' if len(v) > 5 else '')))
        elif n[0] == 'S':
            out.append('x%d[%s]' % (len(v), ' ; '.join('%s(%s)' % (nm[-10:], ' '.join(show(nd, x)))
                                                       for nm, nd, x in v[:5]) + (' ...' if len(v) > 5 else '')))
    return ' '.join(out)


def showf(vals, var):
    return ' '.join('|' + n[0][1:][:20] if n[0].startswith('>') else fmtv(n[0], v) for n, v in zip(var, vals))


USED = {}
for cap in CAPS:
    msg = open(cap, 'rb').read()
    name = os.path.basename(cap)
    if msg[2] != 1:
        print('%s: not 0x05/0x01 (minor %d subtype %d), skipped' % (name, msg[1], msg[2]))
        continue
    del FAIL[:]
    res, err = decode(msg)
    if not res:
        fails = sorted({(f[0], chr(f[1]) if 32 <= f[1] < 127 else '%#x' % f[1], f[2], f[3]) for f in FAIL}, key=repr)
        print('%s: NO PARSE%s len=%d fails=%s' % (name, ' (%s)' % err if err else '', len(msg),
                                                  ['%s %s t=%s fl=%s' % x for x in fails][:6]))
        continue
    print('%s: OK len=%d parses>=%d nodes=%d%s' % (name, len(msg), len(res), NODES, ' (%s)' % err if err else ''))
    for tag, t, oid, fl, shape, vals in res[0]:
        print('  %s t=%d id=%#x' % (tag, t, oid) + (' flags=%#x' % fl if fl is not None else ''))
        if shape is not None:
            if fl is not None:
                USED[(tag, t, fl)] = shape
            if VERBOSE or FIELDS:
                print('      ' + (showf(vals, shape) if FIELDS else compact(shape))[:900])
            continue
        for item in vals:
            if item[0] == 'P':
                print('      nested P t=%d id=%#x flags=%#x' % item[1][1:4])
                continue
            b, var, v = item
            USED[(tag, t, 1 << b)] = var
            print(('      %#08x: %s' % (1 << b, ncompact(var)))[:150])
            if FIELDS:
                print('          ' + show(var, v)[:1500])
pickle.dump(cache, open(CACHE, 'wb'))
if os.environ.get('LIST'):    # LIST=U:5:0x7,I:0:0x2000 — every block variant of those bits
    for spec in os.environ['LIST'].split(','):
        fn, t, fl = spec.split(':')
        t, fl = int(t), int(fl, 0)
        print('order %s t=%d: %s' % (fn, t, ' '.join('%#x' % (1 << b) for b in order_of(fn, t, fl))))
        for b in order_of(fn, t, fl):
            if fl >> b & 1:
                for var in variants(fn, t, b):
                    print('%s t=%d %#08x: %s' % (fn, t, 1 << b, ncompact(var))[:260])
if os.environ.get('TABLE', '1') == '1':
    print('--- block shapes used by exact parses ---')
    for (tag, t, fl), var in sorted(USED.items(), key=lambda x: (x[0][0], x[0][1], x[0][2] or 0)):
        print('%s t=%d %s: %s' % (tag, t, ('%#x' % fl) if fl is not None else '-', ncompact(var))[:600])
