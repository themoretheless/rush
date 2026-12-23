"""Development aid: writes RIR from Python with variables, loops and branches; the phis come by themselves.

    p = Program('sum of the numbers below n')
    f = p.fun('sum', ['i64'], ['i64'])
    total = f.var(0)
    for i in f.count(0, f.p[0]): total.v += i
    f.ret(total.v)
    print(p.text())

Values know their operators: + - * / // % & | ^ << >> - ~ < <= > >=, .eq .ne .ult .ule, where >> is `sar`, // is `sdiv`
and % is `srem`. Everything else is op('smulh', a, b), vec('vadd', '4s', a, b), or ins('i64', 'text with {}', a).
Python numbers stand for constants. The bodies of for loops over branch, when, loop and count are run once for each part:

    for yes in f.branch(a < b):         both sides, then a join
        if yes: x.v = a
        else: x.v = b
    for _ in f.when(a < b): x.v = a     no other side: the edge around it goes straight to the join
    for k in f.cases(x, [[1, 2], [5]]): the number of the group that x belongs to, then -1 for all other numbers
    for l in f.loop():                  l.stop(c) leaves the loop, l.again(c) starts the next round, with c or always;
        l.stop(x.v > 10)                l.last(c) at the end of the body does one or the other
    for first, turn in f.tangle(c):     two pieces that jump to each other and can both be entered first; each one ends
        turn(n.v > 9)                   with turn(c), which leaves the pair when c is true
"""
import struct


def bits32(x): return struct.unpack('<I', struct.pack('<f', x))[0]
def bits64(x): return struct.unpack('<Q', struct.pack('<d', x))[0]


class Value:
    def __init__(s, f, ty): s.f, s.ty, s.num, s.same = f, ty, None, None

    def real(s):
        """Useless phis stand for another value"""
        while isinstance(s, Value) and s.same is not None: s = s.same
        return s

    def two(s, op, o, swap=False):
        a, b = (o, s) if swap else (s, o)
        return s.f.op(('f' if s.ty[0] == 'f' else '') + op, a, b)

    def cmp(s, cond, o): return s.f.ins('i32', f'{"fcmp" if s.ty[0] == "f" else "icmp"}.{cond}.{s.ty} {{}}, {{}}', s, s.f.of(o, s.ty))
    def __add__(s, o): return s.two('add', o)
    def __radd__(s, o): return s.two('add', o, True)
    def __sub__(s, o): return s.two('sub', o)
    def __rsub__(s, o): return s.two('sub', o, True)
    def __mul__(s, o): return s.two('mul', o)
    def __rmul__(s, o): return s.two('mul', o, True)
    def __truediv__(s, o): return s.two('div', o)
    def __rtruediv__(s, o): return s.two('div', o, True)
    def __floordiv__(s, o): return s.f.op('sdiv', s, o)
    def __mod__(s, o): return s.f.op('srem', s, o)
    def __and__(s, o): return s.f.op('and', s, o)
    def __or__(s, o): return s.f.op('or', s, o)
    def __xor__(s, o): return s.f.op('xor', s, o)
    def __lshift__(s, o): return s.f.op('shl', s, o)
    def __rshift__(s, o): return s.f.op('sar', s, o)
    def __neg__(s): return s.f.op('fneg' if s.ty[0] == 'f' else 'neg', s)
    def __invert__(s): return s.f.op('not', s)
    def __lt__(s, o): return s.cmp('lt', o)
    def __le__(s, o): return s.cmp('le', o)
    def __gt__(s, o): return s.cmp('gt', o)
    def __ge__(s, o): return s.cmp('ge', o)
    def eq(s, o): return s.cmp('eq', o)
    def ne(s, o): return s.cmp('ne', o)
    def ult(s, o): return s.cmp('ult', o)
    def ule(s, o): return s.cmp('ule', o)


class Block:
    """phis = [value, variable, {block: value}], lines = (value or None, template, operands), end = (template, blocks, operands)"""
    def __init__(s): s.phis, s.lines, s.end, s.num, s.fact = [], [], None, None, ''


class Var:
    """A variable of a function: read and write .v"""
    def __init__(s, f, x): s.f = f; x = f.of(x, 'i64'); s.ty = f.type_of(x); s.v = x
    @property
    def v(s): return s.f.env[s]
    @v.setter
    def v(s, x): s.f.env[s] = s.f.of(x, s.ty)


class Loop:
    def __init__(s, f): s.f, s.head, s.exit, s.rounds, s.exits = f, f.block(), f.block(), [], []

    def leave(s, c, to, edges):
        f = s.f
        if not f.cur: return
        edges.append((f.cur, dict(f.env)))
        if c is None: f.finish('jmp {}', [to]); return
        on = f.block(); f.finish('br {}, {}, {}', [to, on], c); f.start(on)

    def stop(s, c=None): s.leave(c, s.exit, s.exits)
    def again(s, c=None): s.leave(c, s.head, s.rounds)

    def last(s, c):
        if not s.f.cur: return
        for edges in (s.exits, s.rounds): edges.append((s.f.cur, dict(s.f.env)))
        s.f.finish('br {}, {}, {}', [s.exit, s.head], c)


class Fun:
    def __init__(s, program, name, params, rets, attrs):
        s.program, s.name, s.params, s.rets, s.attrs = program, name, params, rets, attrs
        s.blocks, s.env, s.cur = [], {}, None
        s.start(s.block())
        s.p = [s.ins(t, f'param.{t} {i}') for i, t in enumerate(params)]

    # ---- blocks
    def block(s): return Block()

    def start(s, b):
        s.blocks.append(b); s.cur = b

    def finish(s, template, to, *args):
        """Ends the current block"""
        if s.cur: s.cur.end = (template, to, args)
        s.cur = None

    def jmp(s, b): s.finish('jmp {}', [b])
    def br(s, c, yes, no): s.finish('br {}, {}, {}', [yes, no], c)
    def ret(s, *v): s.finish('ret ' + ', '.join('{}' for _ in v), [], *[s.of(x, t) for x, t in zip(v, s.rets)])
    def trap(s): s.finish(f'trap site {s.program.new_site()}', [])
    def unreachable(s): s.finish('unreachable', [])
    def switch(s, x, default, cases): s.finish('switch {}, {}' + ''.join(f' [{n} {{}}]' for n in cases), [default] + list(cases.values()), x)

    def phi(s, b, ty): v = Value(s, ty); b.phis.append((v, {})); return v

    # ---- instructions
    def ins(s, ty, template, *args):
        """One instruction in the current block; behind a jump there is none, so code that cannot run is dropped"""
        v = Value(s, ty) if ty else None
        if s.cur: s.cur.lines.append((v, template, args))
        return v

    def of(s, x, ty):
        """A Python number as an operand"""
        if isinstance(x, (Value, Block)): return x
        if ty in ('f32', 'f64'): return s.ins(ty, f'const.{ty} {(bits32 if ty == "f32" else bits64)(x):#x}')
        return s.const('i32', x) if ty == 'i32' else int(x)

    def type_of(s, x): return x.ty if isinstance(x, Value) else 'i64'
    def const(s, ty, x): return s.ins(ty, f'const.{ty} {x:#x}' if ty[0] == 'f' else f'const.{ty} {x}')

    def op(s, name, *args):
        """An operation whose operands and result have the same type"""
        ty = next(a.ty for a in args if isinstance(a, Value))
        return s.ins(ty, f'{name}.{ty} ' + ', '.join('{}' for _ in args), *[s.of(a, ty) for a in args])

    def checked(s, name, a, b):
        ty = a.ty if isinstance(a, Value) else b.ty
        return s.ins(ty, f'{name}.{ty} {{}}, {{}}, site {s.program.new_site()}', a, b)

    def conv(s, name, to, a): return s.ins(to, f'{name}.{to}' + (f'.{a.ty}' if name in ('sitof', 'uitof', 'ftosi', 'ftoui', 'bits') else '') + ' {}', a)
    def sext(s, a): return s.conv('sext', 'i64', a)
    def zext(s, a): return s.conv('zext', 'i64', a)
    def trunc(s, a): return s.conv('trunc', 'i32', a)
    def select(s, c, a, b): ty = next((x.ty for x in (a, b) if isinstance(x, Value)), 'i64'); return s.ins(ty, f'select.{ty} {{}}, {{}}, {{}}', c, s.of(a, ty), s.of(b, ty))
    def vec(s, name, shape, *args, ty='v'): return s.ins(ty, f'{name}.{ty}.{shape} ' + ', '.join('{}' for _ in args), *args)
    def chk(s, c): s.ins(None, f'chk {{}}, site {s.program.new_site()}', c)
    def chkidx(s, i, n): s.ins(None, f'chkidx {{}}, {{}}, site {s.program.new_site()}', i, n)

    def place(s, a, i, scale, at):
        if isinstance(i, int): i, at = None, at + i * scale
        return ('{}[{}' + f'*{scale}{at:+}]', [a, i]) if i is not None else (f'{{}}[{at}]', [a])

    def load(s, fmt, a, i=None, scale=1, at=0, ty=None, flags=''):
        """fmt is a memory format; narrow integers become i64 unless ty='i32'"""
        text, args = s.place(a, i, scale, at)
        to = ty or {'f16': 'f32', 'bf16': 'f32'}.get(fmt, fmt if fmt in ('f32', 'f64', 'v') else 'i64')
        return s.ins(to, f'load.{fmt}{".i32" if to == "i32" else ""} {text} {flags}'.rstrip(), *args)

    def store(s, fmt, x, a, i=None, scale=1, at=0, flags=''):
        text, args = s.place(a, i, scale, at)
        s.ins(None, f'store.{fmt} {{}}, {text} {flags}'.rstrip(), s.of(x, fmt), *args)

    def slot(s, size, align=8): return s.ins('i64', f'slot.i64 {size} align {align}')
    def addr(s, name): return s.ins('i64', f'addr.i64 @{name}')

    def call(s, f, *args, attrs='', through=None):
        """The results, one value or a list; `through` = address for callp"""
        args = [s.of(a, t) for a, t in zip(args, f.params)]
        r = f.rets[0] if f.rets else None
        inner = ', '.join('{}' for _ in args)
        text = f'callp{"." + r if r else ""}({{}}{", " if args else ""}{inner})' if through is not None else f'call{"." + r if r else ""} @{f.name}({inner})'
        v = s.ins(r, f'{text} {attrs}'.rstrip(), *([through] if through is not None else []), *args)
        if len(f.rets) < 2: return v
        return [v] + [s.ins(t, f'proj.{t} {{}}, {i + 1}', v) for i, t in enumerate(f.rets[1:])]

    def callx(s, ret, name, *args, attrs=''): return s.ins(ret, f'callx{"." + ret if ret else ""} @{name}({", ".join("{}" for _ in args)}) {attrs}'.rstrip(), *args)

    def show(s, x, nan=False):
        """Prints a value of any type; nan: it may be NaN, whose bits are not defined"""
        ty = s.type_of(x)
        if ty == 'v':
            for lane in (0, 1): s.show(s.ins('i64', f'vext.i64.2d {{}}, {lane}', x))
            return
        if ty == 'i32': x = s.sext(x)
        if ty in ('i32', 'i64'): s.callx(None, 'rt_test_print', x); return
        if ty == 'f32': x = s.conv('fext', 'f64', x)
        if nan: x = s.select(x.eq(x), x, s.const('f64', 0x7ff8000000000000))
        s.callx(None, 'rt_test_print_f64', x)

    # ---- variables and structure
    def var(s, x): return Var(s, x)

    def join(s, b, edges):
        """Goes on in block b, which is reached over `edges` = (block, variables there)"""
        edges = [(e, env) for e, env in edges if e]
        if not edges: s.cur = None; return
        s.start(b)
        env = {}
        for x in edges[0][1]:
            if not all(x in e for _, e in edges): continue
            values = [e[x] for _, e in edges]
            if all(v is values[0] or not isinstance(v, Value) and not isinstance(values[0], Value) and v == values[0] for v in values): env[x] = values[0]; continue
            env[x] = s.phi(b, x.ty)
            b.phis[-1][1].update({e: v for (e, _), v in zip(edges, values)})
        s.env = env

    def branch(s, c):
        yes, no, after = s.block(), s.block(), s.block()
        env, ends = dict(s.env), []
        s.br(c, yes, no)
        for b, side in ((yes, True), (no, False)):
            s.env = dict(env); s.start(b)
            yield side
            ends.append((s.cur, s.env)); s.jmp(after)
        s.join(after, ends)

    def when(s, c):
        yes, after = s.block(), s.block()
        ends = [(s.cur, dict(s.env))]
        s.br(c, yes, after); s.start(yes)
        yield True
        ends.append((s.cur, s.env)); s.jmp(after)
        s.join(after, ends)

    def cases(s, x, groups, skip=False):
        """skip: other numbers go straight to the join and there is no round for them"""
        after = s.block(); blocks = [s.block() for _ in groups]; other = after if skip else s.block()
        env, ends = dict(s.env), [(s.cur, dict(s.env))] if skip else []
        s.switch(x, other, {n: b for g, b in zip(groups, blocks) for n in g})
        for k, b in list(enumerate(blocks)) + ([] if skip else [(-1, other)]):
            s.env = dict(env); s.start(b)
            yield k
            ends.append((s.cur, s.env)); s.jmp(after)
        s.join(after, ends)

    def tangle(s, c):
        a, b, out = s.block(), s.block(), s.block()
        env, exits, phis = dict(s.env), [], {}
        edges = {a: [(s.cur, env)], b: [(s.cur, env)]}
        s.br(c, a, b)
        for here, other in ((a, b), (b, a)):
            s.start(here); s.env = {x: s.phi(here, x.ty) for x in env}; phis[here] = list(s.env.items())
            def turn(c):
                for e in (exits, edges[other]): e.append((s.cur, dict(s.env)))
                s.finish('br {}, {}, {}', [out, other], c)
            yield here is a, turn
        for here in (a, b):
            for (x, v), (_, args) in zip(phis[here], here.phis): args.update({e: env[x] for e, env in edges[here]})
        s.join(out, exits)

    def loop(s, fact=''):
        l = Loop(s)
        entry = (s.cur, s.env)
        s.jmp(l.head); s.start(l.head); l.head.fact = fact
        s.env = {x: s.phi(l.head, x.ty) for x in entry[1]}
        phis = list(s.env.items())
        yield l
        if s.cur: l.again()
        for (x, v), (_, args) in zip(phis, l.head.phis): args.update({b: env[x] for b, env in [entry] + l.rounds})
        s.join(l.exit, l.exits)

    def count(s, first, end, step=1, bottom=False, fact=''):
        """for i in first..end; bottom: the test stands at the end, so there is at least one round"""
        i = s.var(first)
        for l in s.loop(fact):
            if not bottom: l.stop((i.v >= end) if step > 0 else (i.v <= end))
            yield i.v
            if s.cur is None: continue
            i.v += step
            if bottom: l.last((i.v >= end) if step > 0 else (i.v <= end))

    # ---- text
    def clean(s):
        """Phis that see one value besides themselves stand for this value"""
        change = True
        real = lambda v: v.real() if isinstance(v, Value) else v
        while change:
            change = False
            for b in s.blocks:
                for v, args in list(b.phis):
                    seen = {real(a) for a in args.values()} - {v}
                    if len(seen) == 1: v.same = seen.pop(); b.phis = [p for p in b.phis if p[0] is not v]; change = True

    def text(s, order=None):
        s.clean()
        blocks = order(s.blocks) if order else s.blocks
        for i, b in enumerate(s.blocks): b.num = i
        n = 0
        for b in blocks:
            for v in [v for v, _ in b.phis] + [l[0] for l in b.lines]:
                if v: v.num = n; n += 1
        name = lambda x: f'%{x.real().num}' if isinstance(x, Value) and isinstance(x.real(), Value) else f'b{x.num}' if isinstance(x, Block) else str(x.real() if isinstance(x, Value) else x)
        out = [f'func @{s.name}({", ".join(s.params)}) -> ({", ".join(s.rets)}){" " if s.attrs else ""}{s.attrs} {{']
        for b in blocks:
            out.append(f'b{b.num}:{" " if b.fact else ""}{b.fact}')
            for v, args in b.phis: out.append(f'  {name(v)} = phi.{v.ty} ' + ' '.join(f'[{name(e)} {name(x)}]' for e, x in args.items()))
            for v, template, args in b.lines: out.append('  ' + (f'{name(v)} = ' if v else '') + template.format(*map(name, args)))
            template, to, args = b.end or ('unreachable', [], [])
            out.append('  ' + template.format(*map(name, args), *map(name, to)).rstrip())
        return '\n'.join(out + ['}'])


class Program:
    def __init__(s, about=''): s.about, s.data, s.funs, s.sites = about, [], [], 0
    def new_site(s): s.sites += 1; return s.sites
    def fun(s, name, params, rets, attrs=''): f = Fun(s, name, params, rets, attrs); s.funs.append(f); return f

    def bytes(s, name, raw, align=8, mode=''):
        """Data with the given bytes, or zeros when `raw` is a number"""
        s.data.append(f'data @{name} align {align}{" " if mode else ""}{mode} ' + (f'zero {raw}' if isinstance(raw, int) else f'x"{bytes(raw).hex()}"'))

    def numbers(s, name, fmt, values, mode=''):
        code = {'u8': 'B', 'i8': 'b', 'u16': 'H', 'i16': 'h', 'u32': 'I', 'i32': 'i', 'i64': 'q', 'f32': 'f', 'f64': 'd'}[fmt]
        s.bytes(name, struct.pack(f'<{len(values)}{code}', *values), 16, mode)

    def text(s, order=None): return '\n'.join([f'; {s.about}'] * bool(s.about) + s.data + [f.text(order) for f in s.funs]) + '\n'
