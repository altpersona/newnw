#!/usr/bin/env python3
"""Sandboxed emulation of nwserver message writers.

Runs one function from the binary with dummy objects; every call target
except an allow-list is stubbed; CNWMessage::Write* calls are logged with
their arguments.  Nested writers (functions that reach a Write* primitive
without creating a message of their own) run for real when handed the
message pointer, so fields written by ObjectVisualTransformData::Write,
WriteGuiEffectIconsUpdate and the like land in the trace at their true
position.  Import as a module (Image, run) or use the CLI.

usage: emu.py <binary> <mangled-name-substr> [k=v ...]
  rdi/rsi/rdx/rcx/r8/r9=<int|msg|player|obj|lu>   (default msg,player,obj,lu,0,0)
  type=<n>        poke the object type byte at [objreg+0xc]   (objreg default rdx)
  ret=ptr|nptr|zero|once|m1    stub return policy (default ptr)
  fill=<n>        byte value filling the dummy object memory (default 0)
  fill=self       every qword holds its own address - 16: std::map members
                  read as empty (begin() == end()), so rb-tree loops end
  real=1          run the genuine CNWMessage writer on a fake message object
  dump=<n>        hexdump the first n bytes of the message object after the run
  logall=1        log every stubbed call
  allow=a,b       functions (mangled substrings) to execute for real
  maxins=200000
"""
import bisect
import random
import re
import struct
import subprocess
import sys

import unicorn.x86_const as _xc

if hasattr(_xc, 'make_XMMregs'):
    _xc.make_XMMregs()
from unicorn import (Uc, UcError, UC_ARCH_X86, UC_MODE_64, UC_HOOK_CODE,
                     UC_HOOK_MEM_INVALID, UC_PROT_ALL)

R = lambda n: getattr(_xc, 'UC_X86_REG_' + n)  # noqa: E731
XMM = [getattr(_xc, 'UC_X86_REG_XMM%d' % i) for i in range(8)]

STUB, SENT, STACK, TLS, OBJ, RETP, HEAP = (0x40000000, 0x50000000, 0x7ff00000000,
                                           0x30000000, 0x20000000, 0x20080000,
                                           0x60000000)
NAMES = {'msg': OBJ, 'player': OBJ + 0x10000, 'obj': OBJ + 0x20000, 'lu': OBJ + 0x30000}
REGS = ['RDI', 'RSI', 'RDX', 'RCX', 'R8', 'R9']
INT_REGS = {n.lower(): R(n) for n in REGS}
INT_LIST = [R(n) for n in REGS]
VT_CLS = {0: 'CNWSModule', 2: 'CNWSArea', 3: 'CNWSStore', 4: 'CNWSWaypoint',
          5: 'CNWSCreature', 6: 'CNWSItem', 7: 'CNWSTrigger', 9: 'CNWSPlaceable',
          10: 'CNWSDoor', 11: 'CNWSAreaOfEffectObject', 12: 'CNWSEncounter'}


class Image:
    def __init__(self, path):
        self.f = open(path, 'rb')
        from elftools.elf.elffile import ELFFile
        from elftools.elf.relocation import RelocationSection
        elf = ELFFile(self.f)
        self.segs = [(s['p_vaddr'], s['p_memsz'], s['p_offset'], s['p_filesz'])
                     for s in elf.iter_segments() if s['p_type'] == 'PT_LOAD']
        lowv = min(v for v, _, _, _ in self.segs)
        self.base = 0x1000000 if lowv < 0x100000 else 0
        nm = subprocess.check_output(['nm', '-S', '--defined-only', path],
                                     text=True, errors='replace')
        self.syms = {}
        self.fsize = {}
        allsyms = []
        for line in nm.splitlines():
            p = line.split(None, 3)
            if len(p) != 4 or not int(p[0], 16):
                continue
            a, sz, n = int(p[0], 16), int(p[1], 16), p[3]
            allsyms.append((a, sz, n))
            if p[2] in 'TtiWw':
                self.syms[a + self.base] = n
                self.fsize[a + self.base] = sz
        allsyms.sort()
        self.plt = {}
        od = subprocess.check_output(
            ['objdump', '-d', '--no-show-raw-insn', '-j', '.plt', '-j', '.plt.sec', path],
            text=True, errors='replace')
        for line in od.splitlines():
            m = re.match(r'^([0-9a-f]+) <(.+)>:$', line)
            if m:
                self.plt[int(m.group(1), 16) + self.base] = m.group(2).replace('@plt', '')
        # relocate vtables and GOT slots for the emulated load base
        raw = bytearray(open(path, 'rb').read())
        lowv2 = lowv
        highv = max(v + m for v, m, _, _ in self.segs)
        self.vt = {}

        def filepos(va):
            seg = next((s for s in self.segs if s[0] <= va < s[0] + s[3]), None)
            return seg[2] + (va - seg[0]) if seg else None

        for i, (a, sz, n) in enumerate(allsyms):
            if not n.startswith('_ZTV'):
                continue
            end = a + sz if sz else (allsyms[i + 1][0] if i + 1 < len(allsyms) else a)
            self.vt[n[4:]] = a
            for va in range(a + 16, end - 7, 8):
                pos = filepos(va)
                if pos is None:
                    continue
                val = struct.unpack_from('<Q', raw, pos)[0]
                if lowv2 <= val < highv:
                    struct.pack_into('<Q', raw, pos, val + self.base)
        byname = {}
        for a, n in self.syms.items():
            byname.setdefault(n, a)
        nrel = 0
        for sec in elf.iter_sections():
            if not isinstance(sec, RelocationSection):
                continue
            symtab = elf.get_section(sec['sh_link'])
            if symtab is None or not hasattr(symtab, 'get_symbol'):
                continue
            for rel in sec.iter_relocations():
                idx = rel['r_info_sym']
                if not idx or rel['r_info_type'] not in (6, 7):
                    continue
                n = symtab.get_symbol(idx).name
                if n in byname:
                    pos = filepos(rel['r_offset'])
                    if pos is not None:
                        struct.pack_into('<Q', raw, pos, byname[n])
                        nrel += 1
        self.nrel = nrel
        self.raw = bytes(raw)
        self.path = path
        self.cg = None
        self.subw = None
        self.cf = subprocess.Popen(['c++filt'], stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, text=True, bufsize=1)
        self.dem = {}
        self.names = None

    def demangle(self, mn):
        if mn not in self.dem:
            self.cf.stdin.write(mn + '\n')
            self.cf.stdin.flush()
            self.dem[mn] = self.cf.stdout.readline().strip()
        return self.dem[mn]

    def all_names(self):
        if self.names is None:
            self.names = {a: self.demangle(n).split('(')[0]
                          for a, n in list(self.syms.items()) + list(self.plt.items())}
        return self.names

    def vtable(self, cls):
        for k, a in self.vt.items():
            if k.endswith(cls) and k[:-len(cls)].isdigit():
                return a
        return None

    def callgraph(self):
        """Direct calls and out-of-function jumps of every function."""
        if self.cg is None:
            od = subprocess.check_output(
                ['objdump', '-d', '--no-show-raw-insn', self.path], text=True, errors='replace')
            starts = sorted(self.syms)
            byname = {}
            for a, n in self.syms.items():
                byname.setdefault(n, a)
            for p, n in self.plt.items():
                if n in byname:
                    byname['@plt%#x' % p] = byname[n]
            cg = {}
            cur = None
            head = re.compile(r'^([0-9a-f]+) <.*>:$')
            edge = re.compile(r'\b(call|jmp)\s+([0-9a-f]+) <')
            for line in od.splitlines():
                m = head.match(line)
                if m:
                    cur = int(m.group(1), 16) + self.base
                    continue
                m = edge.search(line)
                if not m or cur is None:
                    continue
                t = int(m.group(2), 16) + self.base
                t = byname.get('@plt%#x' % t, t)
                i = bisect.bisect_right(starts, t) - 1
                if i < 0:
                    continue
                if m.group(1) == 'jmp' and starts[i] == cur:
                    continue
                if i + 1 < len(starts) and t >= starts[i + 1]:
                    continue
                cg.setdefault(cur, set()).add(starts[i])
            self.cg = cg
        return self.cg

    def subwriters(self):
        """Functions that write into a caller-supplied message: they reach a
        CNWMessage::Write* primitive through direct calls and do not create
        a message of their own.  Names are not enough: ObjectVisualTransformData
        ::Write and friends live outside CNWSMessage.
        Excluded on purpose: functions with an inlined primitive (they write
        bytes with no logged call, e.g. WriteOBJECTIDServer) stay stubbed and
        logged by name."""
        if self.subw is None:
            cg = self.callgraph()
            rev = {}
            for a, ts in cg.items():
                for t in ts:
                    rev.setdefault(t, set()).add(a)
            prim = {a for a, n in self.syms.items() if re.match(r'_ZN10CNWMessage\d+Write', n)}
            ext = {a for a, n in self.syms.items() if 'ExtendWrite' in n and
                   n.startswith('_ZN10CNWMessage')}
            helper = {a for a, n in self.syms.items() if re.match(r'_ZN11CNWSMessage\d+(Write|Add)', n)}
            work = list(prim | helper)
            reach = set(work)
            while work:
                for p in rev.get(work.pop(), ()):
                    if p not in reach:
                        reach.add(p)
                        work.append(p)
            owners = {a for a, ts in cg.items()
                      if any('CreateWriteMessage' in self.syms.get(t, '') for t in ts)}
            inlined = {a for a, ts in cg.items() if ts & ext} - prim
            self.subw = reach - owners - prim - inlined
        return self.subw

    def find(self, sub, many=False):
        hits = [(a, n) for a, n in self.syms.items() if sub in n]
        if many:
            return hits[0] if hits else None
        if len(hits) != 1:
            raise SystemExit('find %r: %d hits: %s' % (sub, len(hits), [h[1] for h in hits][:5]))
        return hits[0]


def split_args(s):
    out, depth, cur = [], 0, ''
    for ch in s:
        if ch in '<([':
            depth += 1
        elif ch in '>)]':
            depth -= 1
        if ch == ',' and depth == 0:
            out.append(cur.strip())
            cur = ''
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def sig_of(img, mn):
    d = img.demangle(mn)
    m = re.match(r'^(.*?)::(~?\w+)\((.*)\)$', d)
    if not m:
        return d.split('(')[0], None, '::' in d
    return m.group(2), split_args(m.group(3)), True


def read_args(uc, args, has_this):
    vals = []
    ni = 1 if has_this else 0
    nx = 0
    for a in args:
        if re.search(r'\b(float|double|__m128d?|__m256)\b', a) and '&' not in a:
            v = uc.reg_read(XMM[nx])
            nx += 1
            if 'double' in a:
                vals.append(struct.unpack('<d', struct.pack('<Q', v & 0xffffffffffffffff))[0])
            else:
                vals.append(struct.unpack('<f', struct.pack('<I', v & 0xffffffff))[0])
            continue
        v = uc.reg_read(INT_LIST[ni])
        ni += 1
        if re.search(r'\b(signed |unsigned )?char\b|\bbool\b', a):
            v &= 0xff
        elif 'short' in a:
            v &= 0xffff
        elif re.search(r'\b(int|unsigned)\b', a) and not re.search(r'long|64', a):
            v &= 0xffffffff
        vals.append(v)
    return vals


def run(img, sub, regs=None, typ=None, objreg='rdx', ret='ptr', logall=False,
        allow=(), maxins=200000, extra=None, poke=(), fill=0, ctx=False, vtab=True,
        real=False, header=None, dumpobj=0, rand_seed=None, tr=False, subw=True):
    addr, mn = img.find(sub, many=True)
    entry = addr
    names = img.all_names()
    writers = img.subwriters() if subw and not real else ()
    M = NAMES['msg']
    rawsyms = dict(img.plt)
    rawsyms.update(img.syms)
    names = dict(names)
    names[STUB] = '<indirect>'
    stubset = set(img.syms)
    stubset.update(img.plt)
    stubset.add(STUB)
    stubset.discard(addr)
    for a in allow:
        stubset = {s for s in stubset if a not in rawsyms.get(s, '')}
    if real:
        stubset = {s for s in stubset if not names[s].startswith('CNWMessage::')}

    uc = Uc(UC_ARCH_X86, UC_MODE_64)
    try:
        uc.ctl_set_cpu_model(0x306c1)
    except Exception:
        pass
    pat = struct.pack('<Q', STUB) * 512
    for v, msz, off, fsz in img.segs:
        start = (img.base + v) & ~0xfff
        end = (img.base + v + msz + 0xfff) & ~0xfff
        try:
            uc.mem_map(start, end - start)
        except UcError:
            pass
        uc.mem_write(img.base + v, img.raw[off:off + fsz])
    for a, n in ((0, 0x1000), (STUB, 0x1000), (SENT, 0x1000), (STACK, 0x200000),
                 (TLS, 0x4000), (OBJ, 0x200000), (HEAP, 0x8000000)):
        uc.mem_map(a, n)
    uc.mem_write(0, pat)
    uc.mem_write(0, b'\xc3')
    if fill == 'self':
        uc.mem_write(OBJ, b''.join(struct.pack('<Q', a - 16) for a in range(OBJ, OBJ + 0x200000, 8)))
    elif fill:
        uc.mem_write(OBJ, bytes([fill]) * 0x200000)
    rng = random.Random(rand_seed) if rand_seed is not None else None
    retmap = {}
    if rng:
        for nm, n in (('obj', 0x1000), ('player', 0x400), ('lu', 0x400)):
            if rng.random() < 0.5:
                data = bytes(rng.getrandbits(8) for _ in range(n))
            else:
                data = bytes(rng.choice([0, 0, 0, 1, 2, 0xff, 0x7f, 0x80]) for _ in range(n))
            uc.mem_write(NAMES[nm], data)
    uc.reg_write(R('FS_BASE'), TLS + 0x1000)
    NEVER = 0xfffffff0

    objs = {v: k for k, v in NAMES.items()}
    base = {'rdi': NAMES['msg'], 'rsi': NAMES['player'], 'rdx': NAMES['obj'],
            'rcx': NAMES['lu'], 'r8': 0, 'r9': 0}
    for k, v in (regs or {}).items():
        base[k] = NAMES.get(v, v) if isinstance(v, str) else v
    for k, v in base.items():
        uc.reg_write(INT_REGS[k], v)
    if typ is not None:
        uc.mem_write(base[objreg] + 0xc, bytes([typ]))
    if vtab:
        cls = VT_CLS.get(typ)
        va = img.vtable(cls) if cls else None
        if va is not None:
            uc.mem_write(base[objreg], struct.pack('<Q', img.base + va + 16))
        va = img.vtable('CNWSPlayer')
        if va is not None:
            uc.mem_write(NAMES['player'], struct.pack('<Q', img.base + va + 16))
    for a, data in poke:
        uc.mem_write(a, data)

    st = {'n': 0, 'log': [], 'calls': [], 'done': False, 'err': None, 'seen': {},
          'ctx': [] if ctx else None, 'ring': [], 'uc': uc, 'lazy': set(),
          'tr': [] if tr else None, 'nested': [], 'sites': [],
          'heap': HEAP, 'alloc': {}, 'real': real}

    def map_lazy(address, size):
        first = address & ~0xfff
        last = (address + max(size, 1) - 1) & ~0xfff
        for p in range(first, last + 0x1000, 0x1000):
            if p in st['lazy'] or p == 0 or p == STUB:
                continue
            try:
                uc.mem_map(p, 0x1000)
                uc.mem_write(p, pat)
                st['lazy'].add(p)
            except UcError:
                try:
                    uc.mem_protect(p, 0x1000, UC_PROT_ALL)
                    st['lazy'].add(p)
                except UcError:
                    return False
        return True

    def on_invalid(uc, access, address, size, value, ud):
        if address >= 0x800000000000:
            return False
        return map_lazy(address, size)

    def rd(a, n):
        if n > 0x2000000:
            raise UcError(-1, 'oversized read %#x' % n)
        try:
            return bytes(uc.mem_read(a, n))
        except UcError:
            if map_lazy(a, n):
                return bytes(uc.mem_read(a, n))
            raise

    def wr(a, data):
        try:
            uc.mem_write(a, data)
        except UcError:
            if not map_lazy(a, len(data)):
                raise

    def alloc(n):
        n = max(int(n), 1)
        p = st['heap']
        st['heap'] += (n + 31) & ~15
        st['alloc'][p] = n
        return p

    def cstr(p):
        out = bytearray()
        while len(out) < 0x10000:
            c = rd(p + len(out), 1)[0]
            if not c:
                break
            out.append(c)
        return bytes(out)

    def fmtv(v):
        if isinstance(v, float):
            return '%.6g' % v
        if v in objs:
            return '<%s>' % objs[v]
        if OBJ <= v < OBJ + 0x200000:
            return '<obj+%#x>' % (v - OBJ)
        return '%d' % v if v < 100000 else '%#x' % v

    def ret_for(uc, short, retaddr):
        if extra:
            r = extra(uc, short, st)
            if r is not None:
                return r
        if 'SatisfiesBuild' in short or 'SatisfiesRev' in short:
            want = tuple(uc.reg_read(INT_LIST[i]) & 0xffffffff for i in (1, 2, 3))
            return (1 if want <= (8193, 37, 17) else 0, 0)
        if rng is not None:
            if short not in retmap:
                retmap[short] = rng.choice([
                    (0, 0), (1, 0x3f800000), (RETP, 0x3f800000),
                    (0xffffffffffffffff, 0xbf800000), (rng.randrange(1, 6), 0),
                    (0, struct.unpack('<I', struct.pack('<f', rng.choice([0.5, 1.0, 100.0, -1.0])))[0]),
                    (RETP, 0), (rng.randrange(0, 300), 0x40000000)])
            return retmap[short]
        if ret == 'zero':
            return (0, 0)
        if ret == 'nptr':
            return (0x201000000000, 0)
        if ret == 'm1':
            return (0xffffffffffffffff, struct.unpack('<I', struct.pack('<f', -1.0))[0])
        if ret == 'once':
            k = (short, retaddr)
            st['seen'][k] = st['seen'].get(k, 0) + 1
            return (RETP, 0x3f800000) if st['seen'][k] == 1 else (0, 0)
        return (RETP, 0x3f800000)

    def sys_stub(uc, raw, full, short):
        name = raw or ''
        a = [uc.reg_read(INT_LIST[i]) for i in range(4)]
        if name in ('_Znwm', '_Znam', 'malloc', '_ZnwmRKSt9nothrow_t',
                    '_ZnamRKSt9nothrow_t', 'calloc'):
            return {'rax': alloc(a[0] * max(a[1], 1) if name == 'calloc' else a[0])}
        if name in ('_ZdlPv', '_ZdaPv', 'free', '_ZdlPvm', '_ZdlPvRKSt9nothrow_t'):
            return {'rax': 0}
        if name in ('realloc', '_ZnamRKSt9nothrow_tPv', '_ZnwmRKSt9nothrow_t'):
            p = alloc(a[1])
            if a[0] in st['alloc']:
                c = min(st['alloc'][a[0]], max(a[1], 1))
                if c:
                    wr(p, rd(a[0], c))
            return {'rax': p}
        if name in ('memcpy', '__memcpy_chk', 'memmove', '__memmove_chk', 'mempcpy',
                    '__mempcpy_chk'):
            if a[2]:
                wr(a[0], rd(a[1], a[2]))
            return {'rax': a[0]}
        if name in ('memset', '__memset_chk'):
            if a[2]:
                wr(a[0], bytes([a[1] & 0xff]) * a[2])
            return {'rax': a[0]}
        if name == 'strlen':
            return {'rax': len(cstr(a[0]))}
        if name in ('memcmp', 'strcmp', 'strncmp'):
            x, y = cstr(a[0]), cstr(a[1])
            if name == 'memcmp':
                n = a[2]
                x, y = x[:n], y[:n]
            return {'rax': (0 if x == y else (1 if x > y else 0xffffffffffffffff)) & 0xffffffffffffffff}
        if full.startswith('CExoString::GetLength'):
            return {'rax': 0}
        if full.startswith('CExoString::CStr'):
            return {'rax': TLS + 0x2000}
        return None

    starts = sorted(img.syms)
    frames = [[addr, None]]   # [function, entry-level call site] of the running nested writers

    def level(retaddr):
        """The call site, inside the entry function, that a call returning to
        `retaddr` belongs to: frames found returned are dropped first."""
        o = owner(retaddr)
        if o is not None:
            for i in range(len(frames) - 1, -1, -1):
                if frames[i][0] == o:
                    del frames[i + 1:]
                    break
        return retaddr if len(frames) == 1 else frames[-1][1]

    def hook(uc, address, size, ud):
        if address == SENT:
            st['done'] = True
            uc.emu_stop()
            return
        if address not in stubset:
            st['n'] += 1
            if st['ctx'] is not None:
                st['ring'].append((address, size))
                if len(st['ring']) > 40:
                    del st['ring'][0]
            if st['tr'] is not None:
                st['tr'].append((address, size, None))
            if st['n'] > maxins:
                st['err'] = 'insn limit'
                uc.emu_stop()
            return
        rsp = uc.reg_read(R('RSP'))
        retaddr = struct.unpack('<Q', uc.mem_read(rsp, 8))[0]
        outer = level(retaddr)
        site = outer - img.base
        if address in writers and any(M <= uc.reg_read(r) < M + 0x10000 for r in INT_LIST):
            # nested writer on the same message: let it run, its own
            # CNWMessage::Write* calls are logged below
            frames.append([address, outer])
            st['n'] += 1
            if st['n'] > maxins:
                st['err'] = 'insn limit'
                uc.emu_stop()
            st['nested'].append((names[address].split('(')[0], len(st['calls']), site))
            st['log'].append('  > %s' % names[address].rsplit('CNWS', 1)[-1])
            if st['tr'] is not None:
                st['tr'].append((address, size, '> ' + names[address].rsplit('CNWS', 1)[-1]))
            return
        full = names[address]
        short = full.rsplit('::', 1)[-1]
        if 'Message::Write' in full or 'WriteOBJECTID' in full:
            fname, args, has_this = sig_of(img, rawsyms.get(address, ''))
            try:
                vals = read_args(uc, args, has_this) if args is not None else []
            except Exception as e:  # noqa
                vals = ['?%s' % e]
            st['calls'].append((full, vals))
            st['sites'].append(site)
            st['log'].append('%s(%s)' % (fname, ', '.join(fmtv(v) for v in vals)))
            if st['tr'] is not None:
                st['tr'].append((address, size, 'W ' + fname))
            if st['ctx'] is not None:
                st['ctx'].append(list(st['ring']))
            if real:
                return
        elif logall or re.search(r'Write|Pack|Message', short):
            st['log'].append('  call ' + short)
        if st['tr'] is not None and not (real and 'Message::Write' in full):
            st['tr'].append((0, 0, '> ' + full.rsplit('CNWS', 1)[-1]))
        r = sys_stub(uc, rawsyms.get(address, ''), full, short)
        if r is None:
            rax, x0 = ret_for(uc, short, retaddr)
            r = {'rax': rax, 'xmm0': x0}
        uc.reg_write(R('RSP'), rsp + 8)
        for k, v in r.items():
            uc.reg_write(XMM[0] if k == 'xmm0' else R(k.upper()), v)
        uc.reg_write(R('RIP'), retaddr)

    def call(sub, ints=(), reset=True):
        a = img.find(sub, many=True)
        if a is None:
            raise SystemExit('missing %r' % sub)
        rsp = STACK + 0x180000
        if reset:
            st.update({'n': 0, 'done': False, 'err': None, 'heap': HEAP, 'alloc': {}})
        rsp -= 8
        uc.mem_write(rsp, struct.pack('<Q', SENT))
        uc.reg_write(R('RSP'), rsp)
        for i in range(6):
            uc.reg_write(INT_LIST[i], 0)
        for i, v in enumerate(ints):
            uc.reg_write(INT_LIST[i], v)
        uc.hook_add(UC_HOOK_CODE, hook) if not st.get('hooked') else None
        st['hooked'] = True
        uc.emu_start(a[0], NEVER, count=maxins)
        return st['done'], uc.reg_read(R('RAX'))

    PP, PN = OBJ + 0x70000, OBJ + 0x70008
    if real:
        M = NAMES['msg']
        wr(PP, struct.pack('<Q', 0))
        wr(PN, struct.pack('<I', 0))
        try:
            call('_ZN10CNWMessageC2Ev', (M,))
            if img.find('_ZN10CNWMessageC2Ev', many=True) is None:
                call('_ZN10CNWMessageC1Ev', (M,))
            call('CNWMessage18CreateWriteMessageE', (M, 0x400, 0, 1))
            for val, big in (header or []):
                call('CNWMessage8WriteDWORDE' if big else 'CNWMessage9WriteCHARE',
                     (M, val, 32 if big else 8))
        except (UcError, SystemExit) as e:
            st['err'] = 'init: %s' % e
            st['name'] = img.demangle(mn)
            return st
        if dumpobj:
            st['objdump'] = rd(M, dumpobj)

    uc.hook_add(UC_HOOK_MEM_INVALID, on_invalid)

    def owner(a):
        i = bisect.bisect_right(starts, a) - 1
        if i < 0:
            return None
        s = starts[i]
        return s if a <= s + max(img.fsize.get(s, 0), 1) else None

    rsp = STACK + 0x180000
    rsp -= 8
    uc.mem_write(rsp, struct.pack('<Q', SENT))
    uc.reg_write(R('RSP'), rsp)
    for k, v in base.items():
        uc.reg_write(INT_REGS[k], v)
    st.update({'n': 0, 'done': False, 'err': None})
    if not st.get('hooked'):
        uc.hook_add(UC_HOOK_CODE, hook)
        st['hooked'] = True
    try:
        uc.emu_start(entry, NEVER, count=maxins)
    except UcError as e:
        st['err'] = '%s @ %#x' % (e, uc.reg_read(R('RIP')))
    if real and st['done']:
        try:
            ok, _ = call('CNWMessage15GetWriteMessageE', (M, PP, PN))
            n = struct.unpack('<I', rd(PN, 4))[0]
            p = struct.unpack('<Q', rd(PP, 8))[0]
            st['msg'] = rd(p, n) if n else b''
            if dumpobj:
                st['objdump'] = (st.get('objdump', b'') + b'\n--\n' + rd(M, dumpobj))
        except (UcError, SystemExit) as e:
            st['err'] = 'finalize: %s' % e
    st['name'] = img.demangle(mn)
    st['insns'] = st['n']
    return st


def _cli():
    img = Image(sys.argv[1])
    sub = sys.argv[2]
    kv = dict(a.split('=', 1) for a in sys.argv[3:])
    regs = {k: (int(v, 0) if v[:2] == '0x' or v.isdigit() else v)
            for k, v in kv.items() if k in INT_REGS}
    header = [(0x50, 0), (0x05, 0), (0x01, 0), (0, 1)] if kv.get('real') == '1' else []
    st = run(img, sub, regs=regs,
             typ=int(kv['type'], 0) if 'type' in kv else None,
             objreg=kv.get('objreg', 'rdx'), ret=kv.get('ret', 'ptr'),
             fill=kv.get('fill', '0') if kv.get('fill') == 'self' else int(str(kv.get('fill', '0')), 0),
             logall=kv.get('logall') == '1', real=kv.get('real') == '1', header=header,
             dumpobj=int(kv.get('dumpobj', '0'), 0), subw=kv.get('subw', '1') == '1',
             allow=[a for a in kv.get('allow', '').split(',') if a],
             maxins=int(kv.get('maxins', '200000')))
    print('# %s' % st['name'])
    print('# done=%s err=%s insns=%s calls=%d' % (st['done'], st['err'], st.get('insns'), len(st['log'])))
    for ln in st['log']:
        print(ln)
    if 'msg' in st:
        m = st['msg']
        print('# msg len=%d: %s' % (len(m), m[:96].hex(' ')))
    if 'objdump' in st:
        for part in bytes(st['objdump']).split(b'\n--\n'):
            print('# obj: ' + part.hex(' '))
    if not st['done'] and st['err'] is None:
        print('# not done')


if __name__ == '__main__':
    _cli()
