"""Reads what the image writer wrote and checks that every part of it is consistent."""
import struct

def need(ok, what):
    if not ok:
        raise AssertionError(what)


class File:
    def __init__(self, path):
        b = self.b = open(path, 'rb').read()
        magic, cpu, _, self.type, ncmds, size, self.flags, _ = struct.unpack_from('<8I', b)
        need(magic == 0xfeedfacf and cpu == 0x0100000c, 'header')
        self.segs, self.secs, self.cmd, self.libs, at = [], [], {}, [], 32
        for _ in range(ncmds):
            cmd, n = struct.unpack_from('<2I', b, at)
            need(n % 8 == 0 and at + n <= 32 + size, 'load command')
            if cmd == 0x19:
                name, vm, vmsize, off, fsize, _, prot, nsects, flags = struct.unpack_from('<16s4Q4I', b, at + 8)
                self.segs.append((self.text(name), vm, vmsize, off, fsize, prot, flags))
                for i in range(nsects):
                    s = struct.unpack_from('<16s16s2Q8I', b, at + 72 + 80 * i)
                    self.secs.append(dict(name=self.text(s[0]), seg=self.text(s[1]), addr=s[2], size=s[3], off=s[4], align=s[5], kind=s[8] & 255, code=s[8] & 0x80000400 != 0, r1=s[9], r2=s[10]))
            elif cmd == 0xc:
                self.libs.append(self.string(at + struct.unpack_from('<I', b, at + 8)[0]))
            else:
                self.cmd[cmd & 0x7fffffff] = at
            at += n
        need(at == 32 + size, 'size of the load commands')
        self.base = [s[1] for s in self.segs if s[0] == '__TEXT'][0]
        self.first = min(s['off'] for s in self.secs if s['off'])
        need(self.first >= at, 'the first section lies in the header')
        self.symbols()

    def text(self, raw):
        return raw.rstrip(b'\0').decode()

    def string(self, at):
        return self.b[at:self.b.index(b'\0', at)].decode()

    def u32(self, at, n=1):
        v = struct.unpack_from('<%dI' % n, self.b, at)
        return v[0] if n == 1 else v

    def symbols(self):
        at = self.cmd[2]
        so, ns, st, _ = self.u32(at + 8, 4)
        self.syms = []
        for i in range(ns):
            x, t, sect, desc, value = struct.unpack_from('<IBBHQ', self.b, so + 16 * i)
            self.syms.append((self.string(st + x), t, sect, desc, value))
        self.dysym = self.u32(self.cmd[11] + 8, 18)

    def section(self, name):
        found = [s for s in self.secs if s['name'] == name]
        return found[0] if found else None

    def check(self):
        """Segments, sections, tables of __LINKEDIT, order of symbols, starts of functions."""
        page, vm, off = 16384, self.segs[0][1], 0
        for name, a, size, o, fsize, _, _ in self.segs:
            need(a == vm and a % page == 0 and size % page == 0, name + ': place')
            vm = a + size
            if name == '__PAGEZERO':
                continue
            need(o == off and (fsize <= size), name + ': file')
            off = o + fsize
        need(off == len(self.b), 'length of the file')
        last = {}
        for s in self.secs:
            seg = [g for g in self.segs if g[0] == s['seg']][0]
            need(s['addr'] >= max(last.get(s['seg'], 0), seg[1]) and s['addr'] + s['size'] <= seg[1] + seg[2], s['name'] + ': outside')
            need(s['addr'] % (1 << s['align']) == 0, s['name'] + ': alignment')
            if s['kind'] in (1, 18):
                need(s['off'] == 0, s['name'] + ': has contents')
            else:
                need(s['off'] - seg[3] == s['addr'] - seg[1] and s['off'] + s['size'] <= seg[3] + seg[4], s['name'] + ': offset')
            last[s['seg']] = s['addr'] + s['size']
        so, ns, st, sts = self.u32(self.cmd[2] + 8, 4)
        ind = self.dysym[12:14]
        parts = [self.u32(self.cmd[c] + 8, 2) for c in (0x34, 0x33, 0x26, 0x1d)] + [(so, 16 * ns), (st, sts)] + ([(ind[0], 4 * ind[1])] if ind[1] else [])
        at = self.segs[-1][3]
        for a, n in sorted(parts):
            need(a >= at and a + n <= len(self.b), 'tables of __LINKEDIT overlap')
            at = a + n
        need(at == len(self.b), 'the signature is not the end')
        il, nl, ie, ne, iu, nu = self.dysym[:6]
        need((il, ie, iu, iu + nu) == (0, nl, nl + ne, ns), 'order of symbols')
        for i, (name, t, sect, desc, value) in enumerate(self.syms):
            want = 0x0e if i < nl else 0x0f if i < nl + ne else 1
            need(t == want, name + ': type of symbol')
            if t != 1:
                s = self.secs[sect - 1]
                need(s['addr'] <= value <= s['addr'] + s['size'], name + ': not in its section')
            else:
                need(1 <= desc >> 8 <= len(self.libs), name + ': library')
        self.functions()
        return self

    def functions(self):
        at, n = self.u32(self.cmd[0x26] + 8, 2)
        v, shift, place, self.starts = 0, 0, self.base, []
        for c in self.b[at:at + n]:
            v |= (c & 127) << shift
            shift += 7
            if c < 128:
                if not v:
                    break
                place += v
                self.starts.append(place)
                v = shift = 0
        code = [s for s in self.secs if s['code']]
        need(all(any(s['addr'] <= p < s['addr'] + s['size'] for s in code) for p in self.starts), 'starts of functions')

    def unwind(self):
        """How to leave functions: rows (address, code, tables for exceptions?) in order."""
        s = self.section('__unwind_info')
        if not s:
            return []
        at, rows = s['off'], []
        version, common, ncommon, who, nwho, index, nindex = self.u32(at, 7)
        need(version == 1, 'version of __unwind_info')
        for i in range(nindex - 1):
            first, page, table = self.u32(at + index + 12 * i, 3)
            after, _, table_end = self.u32(at + index + 12 * i + 12, 3)
            tables = {self.u32(at + t) for t in range(table, table_end, 8)}
            kind, places = self.u32(at + page, 2)
            entries, n = places & 65535, places >> 16
            got = []
            if kind == 2:
                got = [self.u32(at + page + entries + 8 * k, 2) for k in range(n)]
            else:
                codes = self.u32(at + page + 8) & 65535
                for k in range(n):
                    e = self.u32(at + page + entries + 4 * k)
                    c = e >> 24
                    got.append((first + (e & 0xffffff), self.u32(at + (common + 4 * c if c < ncommon else page + codes + 4 * (c - ncommon)))))
            need(got and got[0][0] == first and got[-1][0] <= after, 'a page of __unwind_info')
            for a, code in got:
                need(((code & 0x40000000) != 0) == (a in tables), 'tables for exceptions of %x' % a)
                need(code >> 28 & 3 <= nwho, 'a routine for exceptions')
            rows += got
        need([a for a, _ in rows] == sorted({a for a, _ in rows}), 'order of __unwind_info')
        return rows

    def unwind_of(self, address, rows):
        """The code that holds at an address without the number of the routine, None = no row."""
        place, found = address - self.base, None
        for a, code in rows:
            if a <= place:
                found = code & 0x4fffffff
        return found

    def info(self):
        """The information block of docs/runtime.md, section 3, as tables."""
        s = self.section('__rush_info')
        return Info(self.b[s['off']:s['off'] + s['size']], s['addr']) if s else None


class Info:
    def __init__(self, b, addr):
        magic, dist, size, ntrap, trap, nline, line, nfun, fun, nsite, site, nfile, files, text, bytes_ = struct.unpack_from('<8sqQ12I', b)
        need(magic == b'RUSHINF1', 'magic')
        self.code, self.size = addr + dist, size
        need(text + bytes_ <= len(b), 'strings')

        def string(at):
            n = struct.unpack_from('<I', b, text + at)[0]
            need(at + 4 + n <= bytes_, 'string')
            return b[text + at + 4:text + at + 4 + n].decode()
        self.files = [string(struct.unpack_from('<I', b, files + 4 * i)[0]) for i in range(nfile)]
        need(self.files[0] == '', 'the unknown file')
        self.sites = []
        for i in range(nsite):
            k, f, ln, col, t, l, r, z = struct.unpack_from('<8I', b, site + 32 * i)
            need(z == 0, 'site')
            self.sites.append((k, self.files[f], ln, col, string(t), string(l), string(r)))
        self.traps = [struct.unpack_from('<4I', b, trap + 16 * i) for i in range(ntrap)]
        self.lines = []
        for i in range(nline):
            at, ln, cf, _ = struct.unpack_from('<4I', b, line + 16 * i)
            self.lines.append((at, self.files[cf >> 16], ln, cf & 65535))
        self.funs = []
        for i in range(nfun):
            at, n, name = struct.unpack_from('<3I', b, fun + 12 * i)
            self.funs.append((string(name), at, n))
        for t, what in ((self.traps, 'traps'), (self.lines, 'lines')):
            need([x[0] for x in t] == sorted(x[0] for x in t), what + ' are not sorted')
        need([x[1] for x in self.funs] == sorted(x[1] for x in self.funs), 'functions are not sorted')

    def same_as(self, path):
        """Compares with the text form the program was made from."""
        funs, sites, traps, lines = [], [], [], []
        for x in open(path):
            w = ['' if y == '_' else y for y in x.split()]
            if w[0] == 'fun':
                funs.append((w[1], int(w[2]), int(w[3])))
            elif w[0] == 'site':
                sites.append((int(w[1]), w[2], int(w[3]), int(w[4]), w[5], w[6], w[7]))
            elif w[0] == 'trap':
                traps.append([int(y) for y in w[1:]])
            elif w[0] == 'line':
                lines.append((int(w[1]), w[2], int(w[3]), int(w[4])))
        need(sorted(self.funs) == sorted(funs), 'functions differ')
        need(sorted(self.lines) == sorted(lines), 'lines differ')
        mine = [(a, self.sites[s & 0x7fffffff], l, r, s >> 31) for a, s, l, r in self.traps]
        need(sorted(mine) == sorted((a, sites[s], l, r, leaf) for a, s, l, r, leaf in traps), 'traps differ')
