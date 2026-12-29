#!/usr/bin/env python3
"""List every site that writes a GameObjUpdate command letter (WriteCHAR with
an immediate) and the function containing it.

usage: cmdsites.py <binary> [function-name-regex]
"""
import bisect
import re
import subprocess
import sys

BIN = sys.argv[1]
PAT = re.compile(sys.argv[2] if len(sys.argv) > 2 else
                 'GameObjUpdate|Repository|StoreInventory|LastUpdate|GameObjectUpdate|SortObjects')
nm = subprocess.check_output(['nm', '-S', '--defined-only', BIN], text=True, errors='replace')
cf = subprocess.Popen(['c++filt'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)


def dem(n):
    cf.stdin.write(n + '\n')
    cf.stdin.flush()
    return cf.stdout.readline().strip()


funcs = sorted((int(p[0], 16), p[3]) for p in (l.split(None, 3) for l in nm.splitlines())
               if len(p) == 4 and p[2] in 'Tt' and int(p[0], 16))
fa = [f[0] for f in funcs]
od = subprocess.run(['objdump', '-d', '--no-show-raw-insn', '-M', 'intel', '-j', '.text', BIN],
                    capture_output=True, text=True, errors='replace').stdout
last = None
out = {}
for line in od.splitlines():
    m = re.match(r'^\s*([0-9a-f]+):\s+(.*)$', line)
    if not m:
        continue
    a = int(m.group(1), 16)
    t = re.sub(r'\s+', ' ', m.group(2).strip())
    mm = re.match(r'mov esi,0x([0-9a-f]+)$', t)
    if mm:
        last = a, int(mm.group(1), 16)
    if t.startswith('call') and 'WriteCHARE' in t and last and a - last[0] < 40:
        i = bisect.bisect_right(fa, a) - 1
        f = funcs[i][1] if i >= 0 else '?'
        out.setdefault(f, []).append((a, last[1]))
for f, sites in out.items():
    d = dem(f)
    if PAT.search(d):
        print(d.split('(')[0].replace('CNWSMessage::', ''),
              ' '.join('%x:%s' % (a, chr(c) if 32 <= c < 127 else '%02x' % c) for a, c in sites))
