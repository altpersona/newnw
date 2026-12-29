#!/usr/bin/env python3
"""Print the executed instruction trace of one emulated writer run.

usage: dtrace.py <binary> <func-substr> [k=v ...]   k: type flags after=<write call idx>
       max=<lines> mode=ptr fill=0 rand=<seed>
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emu  # noqa: E402
import capstone
from capstone.x86 import X86_OP_MEM, X86_REG_RIP  # noqa: E402

BIN, SUB = sys.argv[1], sys.argv[2]
kv = dict(a.split('=', 1) for a in sys.argv[3:])
img = emu.Image(BIN)
typ = int(kv.get('type', '5'), 0)
flags = int(kv.get('flags', '0'), 0)
if SUB.startswith('UpdateAppearance'):
    regs = {'rdi': 'msg', 'rsi': 'obj', 'rdx': 'lu', 'rcx': flags, 'r8': 'player'}
    objreg = 'rsi'
else:
    regs = {'rdi': 'msg', 'rsi': 'player', 'rdx': 'obj', 'rcx': 'lu', 'r8': flags, 'r9': flags}
    objreg = 'rdx'
mode = kv.get('mode', 'ptr')
st = emu.run(img, SUB, regs=regs, typ=typ, objreg=objreg, ret=mode,
             fill=int(kv.get('fill', '0'), 0), maxins=20000, tr=True,
             rand_seed=int(kv['rand']) if 'rand' in kv else None)
after = int(kv.get('after', '0'))
md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
md.detail = True
uc = st['uc']
wl = [l for l in st['log'] if not l.startswith('  ')]
seen = 0
n = 0
NOISE = ('push', 'pop', 'nop', 'endbr64')
SKIP = ('mov rsp', 'mov rbp', 'lea rbp')
for addr, size, tag in st['tr']:
    isw = bool(tag) and tag.startswith('W ')
    if isw:
        seen += 1
    if seen <= after:
        continue
    if isw:
        print('   >> WRITE ' + wl[seen - 1])
    elif tag:
        print('   -> call ' + tag[2:].rsplit('::', 1)[-1])
    else:
        for i in md.disasm(bytes(uc.mem_read(addr, size)), addr):
            if i.mnemonic in NOISE or i.op_str.startswith(SKIP):
                continue
            extra = ''
            for op in i.operands:
                if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
                    target = addr + i.size + op.mem.disp
                    raw = bytes(uc.mem_read(target, 8))
                    if i.mnemonic.endswith('ss'):
                        extra += ' # f32=%s' % struct.unpack('<f', raw[:4])[0]
                    elif i.mnemonic.endswith('sd'):
                        extra += ' # f64=%s' % struct.unpack('<d', raw)[0]
                    else:
                        extra += ' # @%x u32=%#x' % (target, struct.unpack('<I', raw[:4])[0])
            txt = '%s %s%s' % (i.mnemonic, i.op_str, extra)
            txt = txt.replace('QWORD PTR ', 'q ').replace('DWORD PTR ', 'd ')
            txt = txt.replace('BYTE PTR ', 'b ').replace('WORD PTR ', 'w ').replace('XMMWORD PTR ', 'x ')
            print('  %x %s' % (addr, txt[:110]))
    n += 1
    if n >= int(kv.get('max', '160')):
        print('  ... (cut)')
        break
print('# done=%s err=%s' % (st['done'], st['err']))
