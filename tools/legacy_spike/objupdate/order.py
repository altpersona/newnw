#!/usr/bin/env python3
"""Which flag bits a writer emits, and in what order.

usage: order.py <binary> <P|U> <type> [fill=0] [mode=ptr] [mask...]
No masks: one run per single flag bit; prints each bit's block writes
with their call site inside the writer.
With masks: the emission order of the flag blocks for each mask.  Every
write site is labelled with the bit whose single-bit run wrote there,
then a multi-bit run is read off in emission order.  Call-site address
order is NOT the emission order (the compiler moves blocks), so the
order must come from a multi-bit run; bits that stay silent under the
chosen fill/mode are not placed.

Blocks whose shape depends on object state need several fills/modes;
runs that hit the instruction limit are skipped.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emu  # noqa: E402

BIN, FN, T = sys.argv[1], sys.argv[2], int(sys.argv[3])
FILL = sys.argv[4] if len(sys.argv) > 4 else '0'
MODE = sys.argv[5] if len(sys.argv) > 5 else 'ptr'
MASKS = [int(m, 0) for m in sys.argv[6:]]
img = emu.Image(BIN)
SUB = {'P': 'WriteGameObjUpdate_UpdateAppearance', 'U': 'WriteGameObjUpdate_UpdateObject'}
NB = {'P': 16, 'U': 32}


def short(n):
    return n.rsplit('::', 1)[-1][:14]


def ok(st):
    return st['done'] and st['err'] is None


def go(m):
    if FN == 'U':
        regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': emu.OBJ + 0x30000, 'r8': m, 'r9': m}
        objreg = 'rdx'
    else:
        regs = {'rdi': 'msg', 'rsi': 'obj', 'rdx': emu.OBJ + 0x30000, 'rcx': m, 'r8': 'player'}
        objreg = 'rsi'
    return emu.run(img, SUB[FN], regs=regs, typ=T, objreg=objreg, ret=MODE,
                   fill=FILL if FILL == 'self' else int(FILL), maxins=60000)


def split(st):
    """Block writes as [(call, site)]: after the command header, which may
    be preceded by a nested writer (the appearance 'P' inside 'U')."""
    nested = {s for n, i, s in st['nested']}
    k = 0
    while k < len(st['calls']) and st['sites'][k] in nested:
        k += 1
    return list(zip(st['calls'], st['sites']))[k + 4:], nested


def show(rest, nested):
    out = []
    for c, s in rest:
        if s in nested:
            out.append('[%x]>' % s)
            nested.discard(s)
        out.append('[%x]%s' % (s, short(c[0])))
    return ' '.join(out)


sitebit = {}
for b in range(NB[FN]):
    st = go(1 << b)
    rest, _ = split(st)
    for c, s in rest:
        sitebit.setdefault(s, set()).add(b)
    if not MASKS:
        print('bit %2d %#010x %s ins=%s' % (b, 1 << b, 'ok' if ok(st) else 'ERR %s' % st['err'],
                                            st.get('insns')))
        print('      ' + show(rest, set()))

for m in MASKS:
    st = go(m)
    rest, nested = split(st)
    seq, unknown = [], 0
    for c, s in rest:
        bits = sitebit.get(s, set())
        if len(bits) != 1:
            unknown += 1
            continue
        b = next(iter(bits))
        if not seq or seq[-1] != b:
            seq.append(b)
    missing = [b for b in range(NB[FN]) if m >> b & 1 and b not in seq]
    print('mask %#x %s ins=%s' % (m, 'ok' if ok(st) else 'ERR %s' % st['err'], st.get('insns')))
    print('   order: ' + ' '.join('%#x' % (1 << b) for b in seq))
    print('   not placed: ' + ' '.join('%#x' % (1 << b) for b in missing) +
          ('   unlabelled writes: %d' % unknown if unknown else ''))
