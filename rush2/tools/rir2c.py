#!/usr/bin/env python3
"""Development aid: translates RIR (docs/ir.md) to C, to check the interpreter against clang.

usage: rir2c.py FILE.rir... > OUT.c     clang -O0 -ffp-contract=off -mcpu=apple-m4 OUT.c -o OUT     ./OUT [NUMBER]
Several files make one program; NUMBER (0 when missing) selects the one that runs. It prints what
"tool_interp run FILE" prints. Vector operations become NEON intrinsics and scalar ones the plainest C there is,
so nothing here shares an idea with compiler/interp.r."""
import re, sys

TOKEN = re.compile(r'''\s+|;[^\n]*|(?P<val>%\d+)|(?P<sym>@[\w.$]+)|(?P<str>x?"[^"]*")|(?P<word>[A-Za-z_$][\w$]*|(?:16b|8h|4s|2d)\b)
    |(?P<num>[-+]?(?:0x[0-9A-Fa-f]+|\d+)\b)|(?P<op>->|[][(){}:,.=*+-])''', re.X)
CTYPE = {'i32': 'int32_t', 'i64': 'int64_t', 'f32': 'float', 'f64': 'double', 'v': 'uint8x16_t'}
LANE = {'16b': 8, '8h': 16, '4s': 32, '2d': 64}
ATTRS = {'pure', 'reads', 'noret', 'cold', 'inline', 'noinline', 'export', 'total', 'keeps'}
SHAPED = set('''vsplat vext vins vadd vsub vmul vmla vand vor vxor vnot vbsl vshl vshr vsar vcmeq vcmgt vcmge vcmhi vcmhs vsmin
    vsmax vumin vumax vneg vabs vaddv vsminv vsmaxv vuminv vumaxv vtbl vzip1 vzip2 vuzp1 vuzp2 vrev vcnt vextq vsxtl vuxtl vxtn
    vshrn vaddp vsdot vudot vfadd vfsub vfmul vfdiv vfma vfnma vfneg vfabs vfsqrt vfmin vfmax vfcmeq vfcmgt vfcmge vfaddv
    vfminv vfmaxv vffloor vfceil vftrunc vfround vsitof vuitof vftosi vftoui vfext vfcut vsqadd vsqsub vuqadd vuqsub vsqxtn
    vuqxtn vsqxtun vsmull vumull vsadalp vuadalp loadn storen'''.split())


class Ins:
    """num = number of the result or None, op, ty = type of the result, suf = other suffixes, args = values, literals, names"""
    def __init__(s, num, op):
        s.num, s.op, s.ty, s.suf, s.args, s.attrs, s.vararg = num, op, None, [], [], [], None


class Fun:
    def __init__(s, name): s.name, s.params, s.rets, s.attrs, s.blocks = name, [], [], [], []


class Reader:
    def __init__(s, text):
        s.t, p = [], 0
        while p < len(text):
            m = TOKEN.match(text, p)
            if not m: raise SystemExit(f'unexpected text {text[p:p + 30]!r}')
            if m.lastgroup: s.t.append((m.lastgroup, m.group()))
            p = m.end()
        s.t.append(('end', '')); s.i = 0
        s.funs, s.data = [], []

    def at(s, v): return s.t[s.i][1] == v and s.t[s.i][0] != 'str'
    def kind(s): return s.t[s.i][0]
    def next(s): s.i += 1; return s.t[s.i - 1][1]
    def opt(s, v):
        if s.at(v): s.i += 1; return True
        return False
    def eat(s, v):
        if not s.opt(v): raise SystemExit(f'expected {v!r}, found {s.t[s.i - 2:s.i + 3]}')
    def int(s): return int(s.next(), 0)
    def block(s): return int(s.next()[1:])

    def module(s):
        while s.kind() != 'end':
            if s.opt('data'): s.datum()
            else: s.eat('func'); s.function()
        return s

    def datum(s):
        name = s.next()[1:]; s.eat('align'); align = s.int()
        s.opt('rw')
        if s.opt('zero'): s.data.append((name, align, bytes(s.int()), [])); return
        t = s.next(); hexa = t[0] == 'x'; body = t[t.index('"') + 1:-1]
        raw = bytes.fromhex(body) if hexa else re.sub(rb'\\([0-9a-fA-F]{2})', lambda m: bytes([int(m[1], 16)]), body.encode())
        ptrs = []
        while s.opt('ptr'): at = s.int(); ptrs.append((at, s.next()[1:]))
        s.data.append((name, align, raw, ptrs))

    def types(s):
        s.eat('('); r = []
        while not s.opt(')'): r.append(s.next()); s.opt(',')
        return r

    def function(s):
        f = Fun(s.next()[1:]); f.params = s.types(); s.eat('->'); f.rets = s.types()
        while not s.opt('{'): f.attrs.append(s.next())
        while not s.opt('}'):
            w = s.t[s.i][1]
            if s.kind() == 'word' and re.fullmatch(r'b\d+', w) and s.t[s.i + 1][1] == ':':
                s.i += 2; s.opt('independent'); f.blocks.append((int(w[1:]), []))
            else: f.blocks[-1][1].append(s.ins())
        s.funs.append(f)

    def value(s):
        k, v = s.kind(), s.next()
        if k == 'val': return ('v', int(v[1:]))
        if k == 'num': return ('n', int(v, 0))
        if v == 'none': return None
        raise SystemExit(f'expected a value, found {v!r}')

    def ins(s):
        num = None
        if s.kind() == 'val': num = int(s.next()[1:]); s.eat('=')
        i = Ins(num, s.next()); parts = []
        while s.opt('.'): parts.append(s.next())
        op = i.op
        if op in ('icmp', 'fcmp'): i.ty = 'i32'; i.suf = parts
        elif op == 'load':
            f = parts[0]; i.suf = [f]
            i.ty = parts[1] if len(parts) > 1 else {'f16': 'f32', 'bf16': 'f32', 'f32': 'f32', 'f64': 'f64', 'v': 'v'}.get(f, 'i64')
        elif op == 'store': i.suf = parts
        elif num is not None: i.ty = parts[0]; i.suf = parts[1:]
        else: i.suf = parts
        if op in ('call', 'callp', 'callx'):
            if op != 'callp': i.args.append(s.next()[1:])
            s.eat('('); a = []
            while not s.opt(')'): a.append(s.value()); s.opt(',')
            i.args.append(a)
            while s.kind() == 'word' and (s.t[s.i][1] in ATTRS or s.t[s.i][1] == 'vararg'):
                w = s.next()
                if w == 'vararg': i.vararg = s.int()
                else: i.attrs.append(w)
        elif op == 'phi':
            while s.opt('['): b = s.block(); i.args.append((b, s.value())); s.eat(']')
        elif op == 'slot': i.args = [s.int()]; s.eat('align'); i.args.append(s.int())
        elif op == 'addr': i.args = [s.next()[1:]]
        elif op in ('load', 'store'):
            if op == 'store': i.args.append(s.value()); s.eat(',')
            s.place(i)
        elif op == 'br': i.args.append(s.value()); s.eat(','); i.args.append(s.block()); s.eat(','); i.args.append(s.block())
        elif op == 'jmp': i.args = [s.block()]
        elif op == 'switch':
            i.args.append(s.value()); s.eat(','); i.args.append(s.block()); cases = []
            while s.opt('['): n = s.int(); cases.append((n, s.block())); s.eat(']')
            i.args.append(cases)
        elif op in ('trap', 'chkqc'): s.eat('site'); i.args = [s.int()]
        elif op in ('unreachable', 'undef', 'qcclr', 'qcget', 'fence') or op == 'ret' and s.kind() not in ('val', 'num'): pass
        else:
            while True:
                if s.opt('site'): i.args.append(s.int()); break
                i.args.append(s.value())
                if not s.opt(','): break
        return i

    def place(s, i):
        i.args.append(s.value()); s.eat('['); index, scale, off = None, 1, 0
        if s.kind() == 'val':
            index = s.value()
            if s.opt('*'): scale = s.int()
        if not s.at(']'): off = s.int()
        s.eat(']'); i.args += [index, scale, off]
        while s.kind() == 'word' and s.t[s.i][1] in ('ro', 'nt', 'any', 'tag'):
            if s.next() == 'tag': s.int()


class Writer:
    def __init__(s, module, prefix):
        s.m, s.p, s.o = module, prefix, []
        s.fun = {f.name: f for f in module.funs}
        s.dat = {d[0] for d in module.data}

    def struct(s, types): return 'R_' + '_'.join(types or ['none'])
    def fname(s, n): return f'{s.p}f_{n}'.replace('.', '_').replace('$', '_')
    def dname(s, n): return f'{s.p}d_{n}'.replace('.', '_').replace('$', '_')

    def address(s, n):
        if n in s.dat: return f'(int64_t)(uintptr_t){s.dname(n)}'
        if n in s.fun: return f'(int64_t)(uintptr_t){s.fname(n)}'
        return f'(int64_t)(uintptr_t)&{n}'

    def signature(s, f):
        return f'static {s.struct(f.rets)} {s.fname(f.name)}({", ".join(f"{CTYPE[t]} p{i}" for i, t in enumerate(f.params)) or "void"})'

    def module(s):
        for name, align, raw, ptrs in s.m.data:
            s.o.append(f'static _Alignas({align}) unsigned char {s.dname(name)}[{max(len(raw), 1)}] = {{{",".join(map(str, raw.rstrip(b"\0"))) or "0"}}};')
        for f in s.m.funs: s.o.append(s.signature(f) + ';')
        for f in s.m.funs: s.function(f)
        s.o.append(f'static void {s.p}run(void) {{')
        for name, align, raw, ptrs in s.m.data:
            for at, to in ptrs: s.o.append(f'  {{ int64_t a = {s.address(to)}; memcpy({s.dname(name)} + {at}, &a, 8); }}')
        f = s.fun['main']
        s.o.append(f'  {s.struct(f.rets)} r = {s.fname("main")}();')
        for i, t in enumerate(f.rets): s.o.append(f'  show_{t}(r.r{i});')
        s.o.append('}')
        return '\n'.join(s.o)

    def function(s, f):
        s.f = f; s.types = {}; s.calls = {}
        phis = {}
        for b, ins in f.blocks:
            phis[b] = [i for i in ins if i.op == 'phi']
            for i in ins:
                if i.num is not None: s.types[i.num] = i.ty
        s.phis = phis
        for b, ins in f.blocks:
            for i in ins:
                if i.op in ('call', 'callp') and i.num is not None:
                    more = {j.args[1][1]: j.ty for _, l in f.blocks for j in l if j.op == 'proj' and j.args[0] == ('v', i.num)}
                    rets = s.fun[i.args[0]].rets if i.op == 'call' else [i.ty] + [more[k] for k in sorted(more)]
                    if i.op == 'callp' and sorted(more) != list(range(1, len(more) + 1)): raise SystemExit('callp: the type of a result is not known')
                    s.calls[i.num] = s.struct(rets)
        s.o.append(s.signature(f) + ' {')
        for n, t in s.types.items(): s.o.append(f'  {CTYPE[t]} v{n};')
        for n, t in s.calls.items(): s.o.append(f'  {t} r{n};')
        s.records = {}
        for b, ins in f.blocks:
            for i in ins:
                if i.op == 'loadn': w = LANE[i.suf[0]]; s.o.append(f'  uint{w}x{128 // w}x{i.args[1][1]}_t n{i.num};')
        for b, ins in f.blocks:
            for i in ins:
                if i.op == 'slot': s.o.append(f'  _Alignas({i.args[1]}) unsigned char s{i.num}[{max(i.args[0], 1)}];')
        s.reach = {f.blocks[0][0]}
        work = [f.blocks[0][0]]; body = dict(f.blocks)
        while work:
            for t in s.targets(body[work.pop()][-1]):
                if t not in s.reach: s.reach.add(t); work.append(t)
        for b, ins in f.blocks:
            if b not in s.reach: continue
            s.b = b
            s.o.append(f'b{b}: ;')
            for i in ins:
                if i.op != 'phi': s.o.append('  ' + s.ins(i))
        s.o.append('}')

    def targets(s, i):
        if i.op == 'br': return [i.args[1], i.args[2]]
        if i.op == 'jmp': return [i.args[0]]
        if i.op == 'switch': return [i.args[1]] + [b for _, b in i.args[2]]
        return []

    def goto(s, to):
        read, write = [], []
        for n, p in enumerate(s.phis[to]):
            v = [x for b, x in p.args if b == s.b][0]
            read.append(f'{CTYPE[p.ty]} t{n} = {s.val(v, p.ty)};'); write.append(f'v{p.num} = t{n};')
        return '{ ' + ' '.join(read + write) + f' goto b{to}; }}'

    def val(s, a, ty):
        if a[0] == 'v': return f'v{a[1]}'
        return s.const(a[1], ty)

    def const(s, n, ty):
        if ty == 'i32': return f'(int32_t)0x{n & 0xffffffff:x}u'
        if ty == 'i64': return f'(int64_t)0x{n & (1 << 64) - 1:x}ull'
        if ty == 'f32': return f'f32_of(0x{n & 0xffffffff:x}u)'
        return f'f64_of(0x{n & (1 << 64) - 1:x}ull)'

    def type_of(s, a, default='i64'): return s.types[a[1]] if a and a[0] == 'v' else default

    def ins(s, i):
        op, a = i.op, i.args
        r = f'v{i.num} = '
        if op == 'const': return f'{r}{s.const(a[0][1], i.ty)};'
        if op == 'param': return f'{r}p{a[0][1]};'
        if op == 'undef': return f'memset(&v{i.num}, 0x5b, sizeof v{i.num});'
        if op == 'proj':
            if a[0][1] in s.records: n, w = s.records[a[0][1]]; return f'{r}(uint8x16_t)n{a[0][1]}.val[{a[1][1]}];'
            return f'{r}r{a[0][1]}.r{a[1][1]};'
        if op == 'loadn':
            w = LANE[i.suf[0]]; n = a[1][1]; s.records[i.num] = (n, w)
            return f'n{i.num} = vld{n}q_u{w}((const uint{w}_t *){s.val(a[0], "i64")}); {r}(uint8x16_t)n{i.num}.val[0];'
        if op == 'storen':
            w = LANE[i.suf[0]]; n = len(a) - 1
            return f'{{ uint{w}x{128 // w}x{n}_t t; ' + ' '.join(f't.val[{k}] = (uint{w}x{128 // w}_t){s.val(x, "v")};' for k, x in enumerate(a[1:])) + f' vst{n}q_u{w}((uint{w}_t *){s.val(a[0], "i64")}, t); }}'
        if op == 'slot': return f'{r}(int64_t)(uintptr_t)s{i.num};'
        if op == 'addr': return f'{r}{s.address(a[0])};'
        if op in ('icmp', 'fcmp'):
            c, t = i.suf
            x, y = s.val(a[0], t), s.val(a[1], t)
            if c[0] == 'u': u = 'uint32_t' if t == 'i32' else 'uint64_t'; x, y, c = f'({u})({x})', f'({u})({y})', c[1:]
            return f'{r}{x} {dict(eq="==", ne="!=", lt="<", le="<=", gt=">", ge=">=")[c]} {y};'
        if op == 'select': return f'{r}{s.val(a[0], "i32")} != 0 ? {s.val(a[1], i.ty)} : {s.val(a[2], i.ty)};'
        if op in ('load', 'store'): return s.access(i)
        if op in ('mcopy', 'mfill'):
            x, y, n = (s.val(v, 'i64') for v in a)
            return f'memmove((void*)({x}), (void*)({y}), (size_t)({n}));' if op == 'mcopy' else f'memset((void*)({x}), (int)(({y}) & 255), (size_t)({n}));'
        if op in ('aload', 'astore', 'aadd', 'aand', 'aor', 'axor', 'aswap', 'acas'): return s.atomic(i)
        if op in ('fence', 'prefetch', 'extent'): return ';'
        if op == 'chkidx':
            x, n = s.val(a[0], 'i64'), s.val(a[1], 'i64')
            return f'if ({x} < 0 || {x} >= {n}) trap({a[2]});'
        if op == 'chk': return f'if ({s.val(a[0], "i32")} == 0) trap({a[1]});'
        if op in ('call', 'callp', 'callx'): return s.call(i)
        if op == 'br': return f'if ({s.val(a[0], "i32")} != 0) {s.goto(a[1])} else {s.goto(a[2])}'
        if op == 'jmp': return s.goto(a[0])
        if op == 'ret': return f'return ({s.struct(s.f.rets)}){{{", ".join(s.val(v, t) for v, t in zip(a, s.f.rets)) or "0"}}};'
        if op == 'switch':
            return f'switch ({s.val(a[0], "i64")}) {{ ' + ' '.join(f'case {s.const(n, "i64")}: {s.goto(b)}' for n, b in a[2]) + f' default: {s.goto(a[1])} }}'
        if op == 'trap': return f'trap({a[0]});'
        if op == 'unreachable': return 'abort();'
        if op == 'qcclr': return 'qc_clear();'
        if op == 'qcget': return r + 'qc_read();'
        if op == 'chkqc': return f'if (qc_read()) trap({a[0]});'
        if op in SHAPED: return r + s.vector(i) + ';'
        if op in ('saddt', 'ssubt', 'smult', 'uaddt', 'usubt', 'umult'):
            u = 'u' if op[0] == 'u' else ''
            bits = i.ty[1:]
            return (f'{{ {u}int{bits}_t t; if (__builtin_{op[1:4]}_overflow(({u}int{bits}_t)({s.val(a[0], i.ty)}), ({u}int{bits}_t)({s.val(a[1], i.ty)}), &t)) trap({a[2]}); '
                    f'v{i.num} = ({CTYPE[i.ty]})t; }}')
        source = i.suf[0] if i.suf else {'sext': 'i32', 'zext': 'i32', 'trunc': 'i64', 'fext': 'f32', 'fcut': 'f64'}.get(op, i.ty)
        name = f'{op}_{i.ty}' + (f'_{i.suf[0]}' if i.suf else '')
        return f'{r}{name}({", ".join(s.val(v, source) for v in a)});'

    def access(s, i):
        f, a = i.suf[0], i.args
        if i.op == 'store': value, a = a[0], a[1:]
        base, index, scale, off = a
        p = f'((uint64_t)({s.val(base, "i64")})' + (f' + (uint64_t)({s.val(index, "i64")}) * {scale}u' if index else '') + f' + {s.const(off, "i64")})'
        if i.op == 'load': return f'v{i.num} = ({CTYPE[i.ty]})load_{f}({p});'
        ty = {'f16': 'f32', 'bf16': 'f32', 'f32': 'f32', 'f64': 'f64', 'v': 'v'}.get(f, 'i64')
        return f'store_{f}({p}, {s.val(value, ty)});'

    def atomic(s, i):
        op, a = i.op, i.args
        t = i.ty or s.type_of(a[1])
        p = f'({CTYPE[t]}*)({s.val(a[0], "i64")})'
        x = [s.val(v, t) for v in a[1:]]
        if op == 'aload': return f'v{i.num} = __atomic_load_n({p}, __ATOMIC_SEQ_CST);'
        if op == 'astore': return f'__atomic_store_n({p}, {x[0]}, __ATOMIC_SEQ_CST);'
        if op == 'aswap': return f'v{i.num} = __atomic_exchange_n({p}, {x[0]}, __ATOMIC_SEQ_CST);'
        if op == 'acas': return f'v{i.num} = {x[0]}; __atomic_compare_exchange_n({p}, &v{i.num}, {x[1]}, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);'
        return f'v{i.num} = __atomic_fetch_{op[1:]}({p}, {x[0]}, __ATOMIC_SEQ_CST);'

    def call(s, i):
        a = i.args[-1]
        if i.op == 'callx':
            name = i.args[0]
            args = ', '.join(s.val(v, s.type_of(v)) for v in a)
            call = f'{"x_" if name.startswith("rt_") else ""}{name}({args})'
            return f'v{i.num} = {call};' if i.num is not None else f'{call};'
        if i.op == 'call':
            args = ', '.join(s.val(v, t) for v, t in zip(a, s.fun[i.args[0]].params))
            call = f'{s.fname(i.args[0])}({args})'
        else:
            types = ', '.join(CTYPE[s.type_of(v)] for v in a[1:]) or 'void'
            result = s.calls[i.num] if i.num is not None else 'void'
            call = f'(({result} (*)({types}))({s.val(a[0], "i64")}))({", ".join(s.val(v, s.type_of(v)) for v in a[1:])})'
        return f'r{i.num} = {call}; v{i.num} = r{i.num}.r0;' if i.num is not None else f'{call};'

    def vector(s, i):
        op, w, a = i.op, LANE[i.suf[0]], i.args
        def v(n): return s.val(a[n], 'v')
        def cast(t, x): return x if t == 'u8' else f'vreinterpretq_{t}_u8({x})'
        def back(t, x): return x if t == 'u8' else f'vreinterpretq_u8_{t}({x})'
        S, U, F = f's{w}', f'u{w}', f'f{w}'
        def lanes(name, t, n, result=None): return back(result or t, f'{name}q_{t}({", ".join(cast(t, v(k)) for k in range(n))})')
        num = a[-1][1] if a[-1] and a[-1][0] == 'n' else None
        same = {'vadd': 'vadd', 'vsub': 'vsub', 'vmul': 'vmul', 'vsmin': 'vmin', 'vsmax': 'vmax', 'vsqadd': 'vqadd', 'vsqsub': 'vqsub'}
        unsigned = {'vumin': 'vmin', 'vumax': 'vmax', 'vuqadd': 'vqadd', 'vuqsub': 'vqsub', 'vzip1': 'vzip1', 'vzip2': 'vzip2', 'vuzp1': 'vuzp1', 'vuzp2': 'vuzp2', 'vaddp': 'vpadd'}
        if op in same: return lanes(same[op], S, 2)
        if op in unsigned: return lanes(unsigned[op], U, 2)
        if op == 'vmla': return back(S, f'vmlaq_{S}({cast(S, v(2))}, {cast(S, v(0))}, {cast(S, v(1))})')
        if op in ('vand', 'vor', 'vxor'): return f'{dict(vand="vandq", vor="vorrq", vxor="veorq")[op]}_u8({v(0)}, {v(1)})'
        if op == 'vnot': return f'vmvnq_u8({v(0)})'
        if op == 'vbsl': return f'vbslq_u8({v(0)}, {v(1)}, {v(2)})'
        if op == 'vshl': return back(U, f'vshlq_n_{U}({cast(U, v(0))}, {num})')
        if op in ('vshr', 'vsar'):
            t = U if op == 'vshr' else S
            return back(t, f'vshrq_n_{t}({cast(t, v(0))}, {num})') if num else v(0)
        if op in ('vcmeq', 'vcmgt', 'vcmge'): return lanes({'vcmeq': 'vceq', 'vcmgt': 'vcgt', 'vcmge': 'vcge'}[op], S, 2, U)
        if op in ('vcmhi', 'vcmhs'): return lanes({'vcmhi': 'vcgt', 'vcmhs': 'vcge'}[op], U, 2, U)
        if op in ('vneg', 'vabs'): return lanes(op, S, 1)
        if op in ('vaddv', 'vuminv', 'vumaxv', 'vsminv', 'vsmaxv'):
            t = S if op in ('vsminv', 'vsmaxv') else U
            return f'({CTYPE[i.ty]}){dict(vaddv="vaddv", vuminv="vminv", vumaxv="vmaxv", vsminv="vminv", vsmaxv="vmaxv")[op]}q_{t}({cast(t, v(0))})'
        if op == 'vtbl': return f'vqtbl1q_u8({v(0)}, {v(1)})'
        if op == 'vrev': return back(U, f'vrev{num}q_{U}({cast(U, v(0))})')
        if op == 'vcnt': return f'vcntq_u8({v(0)})'
        if op == 'vextq': return f'vextq_u8({v(0)}, {v(1)}, {num})'
        if op in ('vsxtl', 'vuxtl'):
            t, wide = (S, f's{2 * w}') if op == 'vsxtl' else (U, f'u{2 * w}')
            return back(wide, f'vmovl_high_{t}({cast(t, v(0))})' if num else f'vmovl_{t}(vget_low_{t}({cast(t, v(0))}))')
        if op in ('vxtn', 'vsqxtn', 'vuqxtn', 'vsqxtun', 'vshrn'):
            source = f's{2 * w}' if op in ('vsqxtn', 'vsqxtun') else f'u{2 * w}'
            result = S if op == 'vsqxtn' else U
            name = {'vxtn': 'vmovn', 'vsqxtn': 'vqmovn', 'vuqxtn': 'vqmovn', 'vsqxtun': 'vqmovun', 'vshrn': 'vshrn_n'}[op]
            def half(x): return f'{name}_{source}({cast(source, x)}{f", {num}" if op == "vshrn" else ""})'
            upper = half(v(1)) if op != 'vshrn' and a[1] else f'vdup_n_{result}(0)'
            return back(result, f'vcombine_{result}({half(v(0))}, {upper})')
        if op in ('vsmull', 'vumull'):
            t, wide = (S, f's{2 * w}') if op == 'vsmull' else (U, f'u{2 * w}')
            return back(wide, f'vmull_high_{t}({cast(t, v(0))}, {cast(t, v(1))})' if num else f'vmull_{t}(vget_low_{t}({cast(t, v(0))}), vget_low_{t}({cast(t, v(1))}))')
        if op in ('vsadalp', 'vuadalp'):
            t, wide = (S, f's{2 * w}') if op == 'vsadalp' else (U, f'u{2 * w}')
            return back(wide, f'vpadalq_{t}({cast(wide, v(0))}, {cast(t, v(1))})')
        if op in ('vsdot', 'vudot'):
            t = 's' if op == 'vsdot' else 'u'
            return back(f'{t}32', f'vdotq_{t}32({cast(t + "32", v(2))}, {cast(t + "8", v(0))}, {cast(t + "8", v(1))})')
        if op == 'vsplat':
            t = s.type_of(a[0])
            return back(F, f'vdupq_n_{F}({s.val(a[0], t)})') if t[0] == 'f' else back(U, f'vdupq_n_{U}((uint{w}_t)({s.val(a[0], t)}))')
        if op == 'vext':
            if i.ty[0] == 'f': return f'vgetq_lane_{F}({cast(F, v(0))}, {num})'
            return f'({CTYPE[i.ty]})(uint{w}_t)vgetq_lane_{U}({cast(U, v(0))}, {num})'
        if op == 'vins':
            t = s.type_of(a[1])
            if t[0] == 'f': return back(F, f'vsetq_lane_{F}({s.val(a[1], t)}, {cast(F, v(0))}, {num})')
            return back(U, f'vsetq_lane_{U}((uint{w}_t)({s.val(a[1], t)}), {cast(U, v(0))}, {num})')
        two = {'vfadd': 'vadd', 'vfsub': 'vsub', 'vfmul': 'vmul', 'vfdiv': 'vdiv', 'vfmin': 'vminnm', 'vfmax': 'vmaxnm'}
        one = {'vfneg': 'vneg', 'vfabs': 'vabs', 'vfsqrt': 'vsqrt', 'vffloor': 'vrndm', 'vfceil': 'vrndp', 'vftrunc': 'vrnd', 'vfround': 'vrndn'}
        if op in two: return lanes(two[op], F, 2)
        if op in one: return lanes(one[op], F, 1)
        if op in ('vfma', 'vfnma'): return back(F, f'{"vfmaq" if op == "vfma" else "vfmsq"}_{F}({cast(F, v(2))}, {cast(F, v(0))}, {cast(F, v(1))})')
        if op in ('vfcmeq', 'vfcmgt', 'vfcmge'): return lanes({'vfcmeq': 'vceq', 'vfcmgt': 'vcgt', 'vfcmge': 'vcge'}[op], F, 2, U)
        if op == 'vfaddv': return f'pairs_{F}({cast(F, v(0))})'
        if op in ('vfminv', 'vfmaxv'): return f'{"vminnmvq" if op == "vfminv" else "vmaxnmvq"}_{F}({cast(F, v(0))})'
        if op in ('vsitof', 'vuitof'): t = S if op == 'vsitof' else U; return back(F, f'vcvtq_{F}_{t}({cast(t, v(0))})')
        if op in ('vftosi', 'vftoui'): t = S if op == 'vftosi' else U; return back(t, f'vcvtq_{t}_{F}({cast(F, v(0))})')
        if op == 'vfext': return back('f64', f'vcvt_high_f64_f32({cast("f32", v(0))})' if num else f'vcvt_f64_f32(vget_low_f32({cast("f32", v(0))}))')
        if op == 'vfcut': return back('f32', f'vcombine_f32(vcvt_f32_f64({cast("f64", v(0))}), ' + (f'vcvt_f32_f64({cast("f64", v(1))}))' if a[1] else 'vdup_n_f32(0))'))
        raise SystemExit(f'unknown vector operation {op}')


PRELUDE = r'''// made by tools/rir2c.py
#include <arm_neon.h>
#include <arm_bf16.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define F static inline __attribute__((unused))
_Noreturn static void trap(int site) { printf("trap site %d\n", site); fflush(stdout); exit(0); }
F float f32_of(uint32_t x) { float r; memcpy(&r, &x, 4); return r; }
F double f64_of(uint64_t x) { double r; memcpy(&r, &x, 8); return r; }
F uint32_t f32_bits(float x) { uint32_t r; memcpy(&r, &x, 4); return r; }
F uint64_t f64_bits(double x) { uint64_t r; memcpy(&r, &x, 8); return r; }
F void show_i32(int32_t x) { printf("= %d\n", x); }
F void show_i64(int64_t x) { printf("= %lld\n", (long long)x); }
F void show_f32(float x) { printf("= %08x\n", f32_bits(x)); }
F void show_f64(double x) { printf("= %016llx\n", (unsigned long long)f64_bits(x)); }
F void show_v(uint8x16_t x) { uint64x2_t u = vreinterpretq_u64_u8(x); printf("= %016llx%016llx\n", (unsigned long long)u[1], (unsigned long long)u[0]); }
F void qc_clear(void) { __asm__ volatile("msr fpsr, xzr"); }
F int qc_read(void) { uint64_t x; __asm__ volatile("mrs %0, fpsr" : "=r"(x)); return (x >> 27) & 1; }

#define INTEGERS(T, S, U, BITS, W, BI) \
F S add_##T(S a, S b) { return (S)((U)a + (U)b); } \
F S sub_##T(S a, S b) { return (S)((U)a - (U)b); } \
F S mul_##T(S a, S b) { return (S)((U)a * (U)b); } \
F S and_##T(S a, S b) { return a & b; } \
F S or_##T(S a, S b) { return a | b; } \
F S xor_##T(S a, S b) { return a ^ b; } \
F S shl_##T(S a, S b) { return (S)((U)a << ((U)b % BITS)); } \
F S shr_##T(S a, S b) { return (S)((U)a >> ((U)b % BITS)); } \
F S sar_##T(S a, S b) { return a >> ((U)b % BITS); } \
F S ror_##T(S a, S b) { unsigned n = (U)b % BITS; return n ? (S)((U)a >> n | (U)a << (BITS - n)) : a; } \
F S sdiv_##T(S a, S b) { return b == 0 ? 0 : b == -1 ? (S)(0 - (U)a) : a / b; } \
F S srem_##T(S a, S b) { return b == 0 ? a : b == -1 ? 0 : a % b; } \
F S udiv_##T(S a, S b) { return b == 0 ? 0 : (S)((U)a / (U)b); } \
F S urem_##T(S a, S b) { return b == 0 ? a : (S)((U)a % (U)b); } \
F S smulh_##T(S a, S b) { return (S)(((W)a * (W)b) >> BITS); } \
F S umulh_##T(S a, S b) { return (S)(((unsigned W)(U)a * (unsigned W)(U)b) >> BITS); } \
F S smin_##T(S a, S b) { return a < b ? a : b; } \
F S smax_##T(S a, S b) { return a > b ? a : b; } \
F S umin_##T(S a, S b) { return (U)a < (U)b ? a : b; } \
F S umax_##T(S a, S b) { return (U)a > (U)b ? a : b; } \
F S neg_##T(S a) { return (S)(0 - (U)a); } \
F S not_##T(S a) { return ~a; } \
F S abs_##T(S a) { return a < 0 ? (S)(0 - (U)a) : a; } \
F S clz_##T(S a) { return a ? __builtin_clz##BI((U)a) : BITS; } \
F S ctz_##T(S a) { return a ? __builtin_ctz##BI((U)a) : BITS; } \
F S popcnt_##T(S a) { return __builtin_popcount##BI((U)a); } \
F S bswap_##T(S a) { return (S)__builtin_bswap##BITS((U)a); } \
F S rbit_##T(S a) { return (S)__builtin_bitreverse##BITS((U)a); } \
F S sext8_##T(S a) { return (int8_t)a; } \
F S sext16_##T(S a) { return (int16_t)a; } \
F S zext8_##T(S a) { return (uint8_t)a; } \
F S zext16_##T(S a) { return (uint16_t)a; }
INTEGERS(i32, int32_t, uint32_t, 32, long long, )
INTEGERS(i64, int64_t, uint64_t, 64, __int128, ll)
F int64_t sext_i64(int32_t a) { return a; }
F int64_t zext_i64(int32_t a) { return (uint32_t)a; }
F int32_t trunc_i32(int64_t a) { return (int32_t)a; }

#define FLOATS(T, S, X) \
F S fadd_##T(S a, S b) { return a + b; } \
F S fsub_##T(S a, S b) { return a - b; } \
F S fmul_##T(S a, S b) { return a * b; } \
F S fdiv_##T(S a, S b) { return a / b; } \
F S fmin_##T(S a, S b) { if (a != a) return b; if (b != b) return a; if (a == b) return signbit(a) ? a : b; return a < b ? a : b; } \
F S fmax_##T(S a, S b) { if (a != a) return b; if (b != b) return a; if (a == b) return signbit(a) ? b : a; return a > b ? a : b; } \
F S fneg_##T(S a) { return -a; } \
F S fabs_##T(S a) { return __builtin_fabs##X(a); } \
F S fsqrt_##T(S a) { return __builtin_sqrt##X(a); } \
F S ffloor_##T(S a) { return __builtin_floor##X(a); } \
F S fceil_##T(S a) { return __builtin_ceil##X(a); } \
F S ftrunc_##T(S a) { return __builtin_trunc##X(a); } \
F S fround_##T(S a) { return __builtin_rint##X(a); } \
F S fma_##T(S a, S b, S c) { return __builtin_fma##X(a, b, c); } \
F S fms_##T(S a, S b, S c) { return __builtin_fma##X(a, b, -c); } \
F S fnma_##T(S a, S b, S c) { return __builtin_fma##X(-a, b, c); } \
F S sitof_##T##_i32(int32_t a) { return (S)a; } \
F S sitof_##T##_i64(int64_t a) { return (S)a; } \
F S uitof_##T##_i32(int32_t a) { return (S)(uint32_t)a; } \
F S uitof_##T##_i64(int64_t a) { return (S)(uint64_t)a; } \
F int32_t ftosi_i32_##T(S a) { return a != a ? 0 : a >= 2147483648.0 ? INT32_MAX : a <= -2147483648.0 ? INT32_MIN : (int32_t)a; } \
F int64_t ftosi_i64_##T(S a) { return a != a ? 0 : a >= 9223372036854775808.0 ? INT64_MAX : a <= -9223372036854775808.0 ? INT64_MIN : (int64_t)a; } \
F int32_t ftoui_i32_##T(S a) { return !(a > 0) ? 0 : a >= 4294967296.0 ? -1 : (int32_t)(uint32_t)a; } \
F int64_t ftoui_i64_##T(S a) { return !(a > 0) ? 0 : a >= 18446744073709551616.0 ? -1 : (int64_t)(uint64_t)a; }
FLOATS(f32, float, f)
FLOATS(f64, double, )
F double fext_f64(float a) { return a; }
F float fcut_f32(double a) { return (float)a; }
F int32_t bits_i32_f32(float a) { return (int32_t)f32_bits(a); }
F int64_t bits_i64_f64(double a) { return (int64_t)f64_bits(a); }
F float bits_f32_i32(int32_t a) { return f32_of((uint32_t)a); }
F double bits_f64_i64(int64_t a) { return f64_of((uint64_t)a); }
F float pairs_f32(float32x4_t a) { return (a[0] + a[1]) + (a[2] + a[3]); }
F double pairs_f64(float64x2_t a) { return a[0] + a[1]; }

#define MEMORY(M, C, T) \
F T load_##M(uint64_t p) { C x; memcpy(&x, (void*)p, sizeof x); return (T)x; } \
F void store_##M(uint64_t p, T v) { C x = (C)v; memcpy((void*)p, &x, sizeof x); }
MEMORY(u8, uint8_t, int64_t)
MEMORY(i8, int8_t, int64_t)
MEMORY(u16, uint16_t, int64_t)
MEMORY(i16, int16_t, int64_t)
MEMORY(u32, uint32_t, int64_t)
MEMORY(i32, int32_t, int64_t)
MEMORY(i64, int64_t, int64_t)
MEMORY(f16, __fp16, float)
MEMORY(f32, float, float)
MEMORY(f64, double, double)
MEMORY(v, uint8x16_t, uint8x16_t)
F float load_bf16(uint64_t p) { uint16_t x; memcpy(&x, (void*)p, 2); return f32_of((uint32_t)x << 16); }
F void store_bf16(uint64_t p, float v) { bfloat16_t x = vcvth_bf16_f32(v); memcpy((void*)p, &x, 2); }

F void x_rt_test_print(int64_t x) { printf("%lld\n", (long long)x); }
F void x_rt_test_print_f64(double x) { printf("%016llx\n", (unsigned long long)f64_bits(x)); }
F int64_t x_rt_test_alloc(int64_t n) { return (int64_t)(uintptr_t)malloc((size_t)n + 1); }
F void x_rt_out(int64_t p, int64_t n) { fwrite((void*)p, 1, (size_t)n, stdout); }
F void x_rt_flush(void) { fflush(stdout); }
typedef struct Link { struct Link* older; int64_t a, b, c; } Link;
typedef struct Entry { int64_t value; struct Entry* older; int64_t fn; struct Region* region; } Entry;
typedef struct Region { int64_t cur, end; Link* chunk; Entry* fins; int64_t total, first; } Region;
static int64_t region_bytes, region_limit = INT64_MAX;
F void x_rt_memory_limit(int64_t n) { region_limit = n; }
F void chunk_free(Link* l) { region_bytes -= l->a; free(l); }
F int64_t x_rt_region_more(int64_t region, int64_t size, int64_t align) {
    Region* r = (Region*)region;
    int64_t n = r->chunk ? r->chunk->a * 2 : 4096;
    if (n > 1 << 20) n = 1 << 20;
    if (size <= 1LL << 47 && n < size + align + 32) n = size + align + 32;
    if (size > 1LL << 47 || region_bytes + n > region_limit) { printf("trap kind 13\n"); fflush(stdout); exit(0); }
    region_bytes += n;
    Link* l = malloc((size_t)n);
    l->older = r->chunk; l->a = n; r->chunk = l; r->total += n;
    int64_t p = ((int64_t)(l + 1) + align - 1) & -align;
    r->cur = p + ((size + 15) & -16); r->end = (int64_t)l + n;
    return p;
}
F void entry_link(Entry* e, Region* r) { e->region = r; e->older = r->fins; r->fins = e; }
F void entry_unlink(Entry* e) { Entry** at = &e->region->fins; while (*at != e) at = &(*at)->older; *at = e->older; }
F int64_t x_rt_region_close(int64_t region, int64_t fn, int64_t value) {
    Entry* e = malloc(sizeof *e);
    e->value = value; e->fn = fn;
    entry_link(e, (Region*)region);
    return (int64_t)e;
}
F int64_t x_rt_entry_close(int64_t entry) {
    Entry* e = (Entry*)entry;
    int64_t fn = e->fn, value = e->value;
    if (!fn) return 0;
    e->fn = 0; e->value = -1;
    return ((int64_t (*)(int64_t))fn)(value);
}
F void x_rt_entry_end(int64_t entry) { x_rt_entry_close(entry); entry_unlink((Entry*)entry); free((void*)entry); }
F void x_rt_entry_move(int64_t entry, int64_t region) { entry_unlink((Entry*)entry); entry_link((Entry*)entry, (Region*)region); }
F void close_resources(Region* r) { while (r->fins) x_rt_entry_end((int64_t)r->fins); }
F void x_rt_region_free(int64_t region) {
    Region* r = (Region*)region;
    close_resources(r);
    while (r->chunk) { Link* l = r->chunk; r->chunk = l->older; chunk_free(l); }
    memset(r, 0, sizeof *r);
}
F void x_rt_region_reset(int64_t region) {
    Region* r = (Region*)region;
    close_resources(r);
    if (!r->chunk) { r->cur = r->first; return; }
    while (r->chunk->older) { Link* l = r->chunk->older; r->chunk->older = l->older; chunk_free(l); }
    r->cur = (int64_t)(r->chunk + 1); r->total = r->chunk->a + (r->total & 1);
}
F void append(Link** to, Link* more) { while (*to) to = &(*to)->older; *to = more; }
F void x_rt_region_join(int64_t parent, int64_t child) {
    Region *p = (Region*)parent, *c = (Region*)child;
    Entry** last = &c->fins;
    for (; *last; last = &(*last)->older) (*last)->region = p;
    *last = p->fins; p->fins = c->fins;
    if (p->chunk) append(&p->chunk, c->chunk); else { p->chunk = c->chunk; p->cur = c->cur; p->end = c->end; }
    int64_t mark = c->total & 1;
    p->total += c->total - mark;
    memset(c, 0, sizeof *c);
    c->total = mark;
}
F void x_rt_region_hand(int64_t to, int64_t from) { x_rt_region_join(to, from); }
F void x_rt_region_give(int64_t region, int64_t p, int64_t size) {
    Region* r = (Region*)region;
    size = (size + 15) & -16;
    if (p + size == r->cur) r->cur = p; else memset((void*)p, 0xDD, (size_t)size);
}
F int64_t x_rt_region_grow(int64_t region, int64_t p, int64_t old, int64_t size) {
    Region* r = (Region*)region;
    old = (old + 15) & -16;
    if (size > 1LL << 47) return x_rt_region_more(region, size, 16);
    size = (size + 15) & -16;
    if (old && size <= old) { x_rt_region_give(region, p + size, old - size); return p; }
    if (old && p + old == r->cur && size <= r->end - p) { r->cur = p + size; return p; }
    int64_t to = r->cur;
    if (to && size <= r->end - to) r->cur = to + size; else to = x_rt_region_more(region, size, 16);
    if (old) { memcpy((void*)to, (void*)p, (size_t)old); x_rt_region_give(region, p, old); }
    return to;
}
'''


def translate(texts):
    """C of one or several modules"""
    bodies, structs = [], {}
    for n, text in enumerate(texts):
        m = Reader(text).module()
        w = Writer(m, f'm{n}_')
        body = w.module()
        for name in re.findall(r'\bR_(\w+)', body): structs[name] = [] if name == 'none' else name.split('_')
        bodies.append(body)
    out = [PRELUDE]
    for name, types in sorted(structs.items()):
        out.append(f'typedef struct {{ {" ".join(f"{CTYPE[t]} r{i};" for i, t in enumerate(types)) or "char none;"} }} R_{name};')
    out += bodies
    out.append('int main(int argc, char** argv) {\n  static void (*const run[])(void) = {' + ', '.join(f'm{n}_run' for n in range(len(texts))) + '};\n'
               '  int n = argc > 1 ? atoi(argv[1]) : 0;\n  if (n < 0 || n >= (int)(sizeof run / sizeof *run)) return 2;\n  run[n]();\n  return 0;\n}')
    return '\n'.join(out) + '\n'


if __name__ == '__main__':
    if len(sys.argv) < 2: sys.exit(__doc__)
    sys.stdout.write(translate([open(f).read() for f in sys.argv[1:]]))
