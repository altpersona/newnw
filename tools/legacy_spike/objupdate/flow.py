#!/usr/bin/env python3
"""Disassemble nwserver functions matched by a demangled-name regex and print
basic blocks with only the lines that matter for wire format: calls,
immediates, flag tests, branches and field loads.

usage: flow.py <binary> <name-regex> [--full] [--out FILE] [--max N]
"""
import bisect
import re
import subprocess
import sys

args = sys.argv[1:]
BIN, PAT = args[0], re.compile(args[1])
FULL = '--full' in args
OUT = args[args.index('--out') + 1] if '--out' in args else None
MAX = int(args[args.index('--max') + 1]) if '--max' in args else 0

nm = subprocess.check_output(['nm', '-S', '-C', BIN], text=True, errors='replace')
funcs = []
for line in nm.splitlines():
    p = line.split(None, 3)
    if len(p) == 4 and p[2] in 'TtWw':
        funcs.append((int(p[0], 16), int(p[1], 16), p[3]))
funcs.sort()
faddrs = [f[0] for f in funcs]


def symat(a):
    i = bisect.bisect_right(faddrs, a) - 1
    if i >= 0 and a < funcs[i][0] + max(funcs[i][1], 1):
        return funcs[i][2]
    return None


KEEP = re.compile(
    r'^(call|test |cmp |bt |j|set|cmov|loop|mov[a-z]* [a-z0-9]+,0x|lea r\d+,\[rip|lea r[a-z]+,\[rip'
    r'|mov[a-z]* [a-z0-9]+,\[|movzx|movs[a-z]|movss|muls|divs|add|sub|or |and |xor [a-z0-9]+,0x'
    r'|shl|shr|sar|imul|inc |dec |neg |not |pxor|xorp|ucomis|comis|cvt|round|blend|movmsk'
    r'|pextr|pinsr|insert|shuf|maxs|mins|andn|btr|bts|btc)')


def clean(t):
    t = re.sub(r'\s+', ' ', t.strip())
    t = re.sub(r'([0-9a-f]+) <[^>]*\+0x([0-9a-f]+)>', r'\1(+\2)', t)
    t = re.sub(r'([0-9a-f]+) <([^>]+)>', lambda m: m.group(1) + ('<' + m.group(2).split('+')[0][-40:] + '>' if m.group(2).startswith('_Z') or '::' in m.group(2) or 'OBJECT' in m.group(2).upper() else ''), t)
    t = t.replace('QWORD PTR ', 'q ').replace('DWORD PTR ', 'd ').replace('XMMWORD PTR ', 'x ')
    t = t.replace('WORD PTR ', 'w ').replace('BYTE PTR ', 'b ')
    return t


out = []
for addr, size, name in funcs:
    if not PAT.search(name):
        continue
    d = subprocess.check_output(
        ['objdump', '-d', '-M', 'intel', '--no-show-raw-insn',
         '--start-address=%#x' % addr, '--stop-address=%#x' % (addr + size), BIN],
        text=True, errors='replace')
    ins = []
    for line in d.splitlines():
        m = re.match(r'^\s*([0-9a-f]+):\s+(.*)$', line)
        if not m:
            continue
        t = clean(m.group(2))
        if not t or t.startswith(('(bad', 'nop', 'data16', 'cs ')) or t == 'endbr64':
            continue
        cm = re.match(r'(call|jmp|j[a-z]+) ([0-9a-f]+)(\(\+0x[0-9a-f]+\))?$', t)
        if cm and cm.group(1) == 'call':
            s = symat(int(cm.group(2), 16))
            if s:
                t = 'call ' + s
        ins.append((int(m.group(1), 16), t))
    out.append('\n######## %x size=%#x %s' % (addr, size, name))
    if FULL:
        for a, t in ins:
            out.append('%x: %s' % (a, t))
        continue
    # basic blocks
    leaders = set()
    amap = {a: i for i, (a, _) in enumerate(ins)}
    for i, (a, t) in enumerate(ins):
        m = re.match(r'(?:j[a-z]+|call) ([0-9a-f]+)', t)
        if m and int(m.group(1), 16) in amap:
            leaders.add(amap[int(m.group(1), 16)])
        if i + 1 < len(ins) and (t.startswith('jmp ') or t.startswith('ret')):
            leaders.add(i + 1)
        if i + 1 < len(ins) and t.startswith('call ') and ins[i + 1][1].startswith(('mov', 'cmp', 'test')) and False:
            pass
    leaders = sorted(leaders)
    bounds = leaders + [len(ins)]
    out.append('blocks=%d insns=%d' % (len(leaders), len(ins)))
    for bi in range(len(leaders)):
        s, e = bounds[bi], bounds[bi + 1]
        out.append('B%x' % ins[s][0])
        for a, t in ins[s:e]:
            if KEEP.match(t) or t.startswith(('ret', 'jmp')):
                out.append('  %x %s' % (a, t))

text = '\n'.join(out)
if OUT:
    open(OUT, 'w').write(text + '\n')
    print('wrote %s: %d lines' % (OUT, text.count('\n') + 1))
    sys.exit(0)
lines = text.split('\n')
for ln in lines[:MAX] if MAX else lines:
    print(ln)
