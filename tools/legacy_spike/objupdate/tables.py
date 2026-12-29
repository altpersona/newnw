#!/usr/bin/env python3
"""Field tables for the GameObjUpdate command writers, by emulation.

usage: tables.py <binary> <job> [k=v ...]
  job U   WriteGameObjUpdate_UpdateObject   per type x flag bit
  job I   WriteGameObjUpdate_PlayerUpdate   per flag bit
  job A   CreateNewLastUpdateObject          per type
  job P   WriteGameObjUpdate_UpdateAppearance  per type
  job D   DeleteLastUpdateObjectsForObject
  job x   one explicit run: fn=U|A|P|I|D type=5 flags=0x3967 pos=x,y,z ...
  job sig <substr>...                        print demangled signatures
options: types=5,6  modes=ptr,nptr  fills=0  allow=a,b  dump=1 (full traces)
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emu  # noqa: E402

BIN, JOB = sys.argv[1], sys.argv[2]
kv = dict(a.split('=', 1) for a in sys.argv[3:] if '=' in a)
img = emu.Image(BIN)

KIND = {'WriteCHAR': 'C', 'WriteBYTE': 'b', 'WriteWORD': 'w', 'WriteDWORD': 'd',
        'WriteINT': 'i', 'WriteSHORT': 'h', 'WriteBOOL': 'B', 'WriteFLOAT': 'f',
        'WriteDOUBLE': 'F', 'WriteCExoString': 'S', 'WriteCResRef': 'R',
        'WriteCExoLocStringServer': 'LS', 'WriteOBJECTIDServer': 'O',
        'WriteOBJECTIDClient': 'oc'}
SUB = {'U': 'WriteGameObjUpdate_UpdateObject', 'I': 'WriteGameObjUpdate_PlayerUpdate',
       'A': 'CreateNewLastUpdateObject', 'P': 'WriteGameObjUpdate_UpdateAppearance',
       'D': 'DeleteLastUpdateObjectsForObject'}


def fnum(x):
    return ('%.6g' % x) if isinstance(x, float) else str(x)


def compact(calls):
    out = []
    for full, a in calls:
        n = full.rsplit('::', 1)[-1]
        k = KIND.get(n)
        if k is None:
            out.append('>' + n)
            continue
        if k == 'C':
            out.append("C'%s'" % chr(a[0]) if 32 <= a[0] < 127 else 'C(%d)' % a[0])
            continue
        if k == 'O':
            out.append('O')
            continue
        if k == 'B':
            out.append('B' if a[0] == 1 else 'B(%d)' % a[0])
            continue
        rest = a[1:]
        if (k == 'b' and rest in ([8], [8, 1])) or (k == 'w' and rest == [16]) or \
           (k == 'd' and rest == [32]) or (k == 'h' and rest == [16]) or \
           (k == 'S' and rest == [32]) or (k == 'i' and rest == [32]):
            rest = []
        out.append(k + ('(%s)' % ','.join(fnum(x) for x in rest) if rest else ''))
    return ' '.join(out)


def hdr(st):
    return 'done=%s err=%s ins=%d' % (st['done'], st['err'], st['insns'])


types = [int(x, 0) for x in kv.get('types', '5,6').split(',')]
modes = kv.get('modes', 'ptr,nptr').split(',')
fills = [int(x, 0) for x in kv.get('fills', '0').split(',')]
allow = [a for a in kv.get('allow', '').split(',') if a]
DUMP = kv.get('dump') == '1'
OBJBASE = emu.OBJ + 0x20000


def pos_poke(pos):
    out = []
    if pos:
        x, y, z = [float(v) for v in pos.split(',')]
        for base in (0xa4, 0xb0):
            for i, v in enumerate((x, y, z)):
                out.append((OBJBASE + base + 4 * i, struct.pack('<f', v)))
    return out


def go(fn, t, flags, mode, fill=0, pos=None, extra_regs=None):
    poke = pos_poke(pos)
    if fn == 'U':
        regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': 'lu',
                'r8': flags, 'r9': flags}
        return emu.run(img, SUB['U'], regs=regs, typ=t, ret=mode, fill=fill,
                       allow=allow, poke=poke)
    if fn == 'I':
        regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': emu.OBJ + 0x60000,
                'rcx': 'lu', 'r8': flags, 'r9': flags}
        return emu.run(img, SUB['I'], regs=regs, typ=t, ret=mode, fill=fill,
                       allow=allow, poke=poke)
    if fn == 'A':
        regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj',
                'rcx': emu.OBJ + 0x40000, 'r8': emu.OBJ + 0x50000}
        return emu.run(img, SUB['A'], regs=regs, typ=t, ret=mode, fill=fill,
                       allow=allow, poke=poke)
    if fn == 'P':
        regs = {'rdi': 'msg', 'rsi': 'obj', 'rdx': 'lu', 'rcx': int(kv.get('why', '1'), 0),
                'r8': 'player'}
        return emu.run(img, SUB['P'], regs=regs, typ=t, objreg='rsi', ret=mode,
                       fill=fill, allow=allow, poke=poke)
    regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': int(kv.get('id', '0x80000123'), 0)}
    return emu.run(img, SUB['D'], regs=regs, ret=mode, fill=fill, allow=allow)


def dump(st, skip=0):
    for ln in st['log'][skip:]:
        print('     ' + ln)


def show_ctx(st, idx, n=10):
    import capstone
    from capstone.x86 import X86_OP_MEM, X86_REG_RIP
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
    md.detail = True
    uc = st['uc']
    print('   ctx of call %d: %s' % (idx, st['log'][[i for i, l in enumerate(st['log']) if not l.startswith('  ')][idx]]))
    for addr, size in st['ctx'][idx][-n:]:
        code = bytes(uc.mem_read(addr, size))
        for i in md.disasm(code, addr):
            extra = ''
            for op in i.operands:
                if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
                    target = addr + i.size + op.mem.disp
                    raw = bytes(uc.mem_read(target, 8))
                    if i.mnemonic.endswith('ss'):
                        extra += ' # @%x f32=%s' % (target, struct.unpack('<f', raw[:4])[0])
                    elif i.mnemonic.endswith('sd'):
                        extra += ' # @%x f64=%s' % (target, struct.unpack('<d', raw)[0])
                    else:
                        extra += ' # @%x u32=%#x' % (target, struct.unpack('<I', raw[:4])[0])
            print('       %x %s %s%s' % (addr, i.mnemonic, i.op_str, extra))


if JOB == 'sig':
    for sub in sys.argv[3:]:
        try:
            print(img.demangle(img.find(sub)[1]))
        except SystemExit as e:
            print(e)

elif JOB == 'x':
    fn = kv.get('fn', 'U')
    t = int(kv.get('type', '5'), 0)
    old_run = emu.run

    def run_ctx(*a, **k):
        k['ctx'] = 'ci' in kv
        return old_run(*a, **k)
    emu.run = run_ctx
    st = go(fn, t, int(kv.get('flags', '0'), 0), kv.get('mode', 'ptr'),
            int(kv.get('fill', '0'), 0), kv.get('pos'))
    print('# %s' % st['name'])
    print('# %s' % hdr(st))
    print(compact(st['calls']))
    dump(st)
    if 'ci' in kv:
        for ci in [int(x) for x in kv['ci'].split(',')]:
            show_ctx(st, ci, int(kv.get('n', '12')))

elif JOB in ('U', 'I'):
    print('# ' + img.demangle(img.find(SUB[JOB])[1]))
    for t in types:
        for fill in fills:
            for mode in modes:
                base = go(JOB, t, 0, mode, fill, kv.get('pos'))
                print('== %s t=%d fill=%d mode=%s %s' % (JOB, t, fill, mode, hdr(base)))
                print('   base: ' + compact(base['calls']))
                if DUMP:
                    dump(base)
                nb = 3
                if base['err'] or not base['done']:
                    continue
                for k in range(32):
                    st = go(JOB, t, 1 << k, mode, fill, kv.get('pos'))
                    c = st['calls']
                    if st['err'] or not st['done']:
                        print('  f%#010x: ERR %s' % (1 << k, hdr(st)))
                        continue
                    nb2 = nb if c[:nb] == base['calls'][:nb] else 0
                    d = c[nb2:]
                    if d:
                        print('  f%#010x: %s' % (1 << k, compact(d)))
                        if DUMP:
                            dump(st, nb2)

elif JOB in ('A', 'P'):
    print('# ' + img.demangle(img.find(SUB[JOB])[1]))
    for t in types:
        for fill in fills:
            for mode in modes:
                st = go(JOB, t, 0, mode, fill, kv.get('pos'))
                print('== %s t=%d fill=%d mode=%s %s' % (JOB, t, fill, mode, hdr(st)))
                print('   ' + compact(st['calls']))
                if DUMP:
                    dump(st)

elif JOB == 'Pb':
    print('# ' + img.demangle(img.find(SUB['P'])[1]))
    t = int(kv.get('type', '5'), 0)
    for mode in modes:
        base = emu.run(img, SUB['P'], regs={'rdi': 'msg', 'rsi': 'obj', 'rdx': 'lu', 'rcx': 0,
                                            'r8': 'player'}, typ=t, objreg='rsi', ret=mode)
        print('== Pb t=%d mode=%s %s' % (t, mode, hdr(base)))
        print('   base: ' + compact(base['calls']))
        nb = len(base['calls'])
        if not base['done'] or base['err']:
            continue
        for k in range(32):
            st = emu.run(img, SUB['P'], regs={'rdi': 'msg', 'rsi': 'obj', 'rdx': 'lu',
                                              'rcx': 1 << k, 'r8': 'player'},
                         typ=t, objreg='rsi', ret=mode)
            c = st['calls']
            d = c[nb:] if c[:nb] == base['calls'] else c
            if d:
                print('  m%#010x: %s' % (1 << k, compact(d)))
            elif st['err'] or not st['done']:
                print('  m%#010x: ERR %s' % (1 << k, hdr(st)))

elif JOB == 'D':
    print('# ' + img.demangle(img.find(SUB['D'])[1]))
    for mode in modes:
        st = go('D', 0, 0, mode)
        print('== D mode=%s %s' % (mode, hdr(st)))
        print('   ' + compact(st['calls']))
        dump(st)
