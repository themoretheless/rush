"""Development aid: builds test cases for GPU kernels (compiler/gpu_case.r) as RIR text.

A Kernel has buffers, numbers in the environment, variables and structured control flow; values know their type and have
the usual operators. Variables become phis at every join, needed or not: the tidying of the compiler has to remove them."""
import struct


def f32bits(x): return struct.unpack('<i', struct.pack('<f', x))[0] & 0xffffffff


class V:
    """A value: its number in the text and its type"""
    def __init__(s, k, n, ty): s.k, s.n, s.ty = k, n, ty
    def __repr__(s): return f'%{s.n}'

    def bin(s, i, f, o, swap=False):
        o = s.k.val(o, s.ty)
        a, b = (o, s) if swap else (s, o)
        return s.k.op(f if s.ty == 'f32' else i, s.ty, a, b)
    def __add__(s, o): return s.bin('add', 'fadd', o)
    def __radd__(s, o): return s.bin('add', 'fadd', o, True)
    def __sub__(s, o): return s.bin('sub', 'fsub', o)
    def __rsub__(s, o): return s.bin('sub', 'fsub', o, True)
    def __mul__(s, o): return s.bin('mul', 'fmul', o)
    def __rmul__(s, o): return s.bin('mul', 'fmul', o, True)
    def __truediv__(s, o): return s.bin('sdiv', 'fdiv', o)
    def __rtruediv__(s, o): return s.bin('sdiv', 'fdiv', o, True)
    def __floordiv__(s, o): return s.bin('sdiv', None, o)
    def __mod__(s, o): return s.bin('srem', None, o)
    def __and__(s, o): return s.bin('and', None, o)
    def __or__(s, o): return s.bin('or', None, o)
    def __xor__(s, o): return s.bin('xor', None, o)
    def __lshift__(s, o): return s.bin('shl', None, o)
    def __rshift__(s, o): return s.bin('sar', None, o)
    def __neg__(s): return s.k.op('fneg' if s.ty == 'f32' else 'neg', s.ty, s)

    def cmp(s, cc, o):
        o = s.k.val(o, s.ty)
        return s.k.ins(f'{"fcmp" if s.ty == "f32" else "icmp"}.{cc}.{s.ty}', 'i32', s, o)
    def __lt__(s, o): return s.cmp('lt', o)
    def __le__(s, o): return s.cmp('le', o)
    def __gt__(s, o): return s.cmp('gt', o)
    def __ge__(s, o): return s.cmp('ge', o)
    def eq(s, o): return s.cmp('eq', o)
    def ne(s, o): return s.cmp('ne', o)

    def f32(s): return s.k.ins(f'sitof.f32.{s.ty}', 'f32', s)
    def i64(s): return s if s.ty == 'i64' else s.k.ins('sext.i64' if s.ty == 'i32' else f'ftosi.i64.{s.ty}', 'i64', s)
    def i32(s): return s if s.ty == 'i32' else s.k.ins('trunc.i32' if s.ty == 'i64' else f'ftosi.i32.{s.ty}', 'i32', s)


class Var:
    """A name whose value changes"""
    def __init__(s, k, v): s.k = k; k.now[s] = v; s.ty = v.ty; k.vars.append(s)
    def get(s): return s.k.now[s]
    def set(s, v): s.k.now[s] = s.k.val(v, s.ty)


SIZE = {'u8': 1, 'i8': 1, 'u16': 2, 'i16': 2, 'u32': 4, 'i32': 4, 'i64': 8, 'f16': 2, 'bf16': 2, 'f32': 4}


class Buf:
    def __init__(s, k, name, fmt, count, fill):
        s.k, s.name, s.fmt, s.count = k, name, fmt, count
        s.size = SIZE[fmt]
        k.head.append(f'; buf {name} {fmt} {count} {fill}')
        s.off = k.envtop; k.envtop += 16
        k.head.append(f'; env {s.off} ptr {name} 0')
        k.head.append(f'; env {s.off + 8} i64 {count}')
        s.ptr = s.len = None
    def address(s):
        if s.ptr is None or not s.k.sees(s.ptr): s.ptr = s.k.ins('load.i64', 'i64', None, text=f'{s.k.env}[{s.off}]')
        return s.ptr
    def length(s):
        if s.len is None or not s.k.sees(s.len): s.len = s.k.ins('load.i64', 'i64', None, text=f'{s.k.env}[{s.off + 8}]')
        return s.len
    def place(s, i): return f'{s.address()}[{i}*{s.size}]' if isinstance(i, V) else f'{s.address()}[{i * s.size}]'
    def load(s, i, ty=None, flags=''):
        if s.fmt in ('f16', 'bf16', 'f32'): return s.k.ins(f'load.{s.fmt}', 'f32', None, text=s.place(i) + flags)
        if ty == 'i32': return s.k.ins(f'load.{s.fmt}.i32', 'i32', None, text=s.place(i) + flags)
        return s.k.ins(f'load.{s.fmt}', 'i64', None, text=s.place(i) + flags)
    def store(s, i, v):
        v = s.k.val(v, 'f32' if s.fmt in ('f16', 'bf16', 'f32') else 'i64' if s.fmt == 'i64' else 'i32')
        s.k.emit(f'store.{s.fmt} {v}, {s.place(i)}')
    def __getitem__(s, i):
        s.k.check(s.k.val(i, 'i64'), s.length()); return s.load(s.k.val(i, 'i64'))
    def __setitem__(s, i, v):
        i = s.k.val(i, 'i64'); s.k.check(i, s.length()); s.store(i, v)


class Kernel:
    def __init__(s, name, nx, ny=1, nz=1, about=''):
        s.name = name
        s.head = ([f'; {about}'] if about else []) + [f'; kernel @{name}$gpu {nx} {ny} {nz}']
        s.envtop, s.n, s.site = 0, 0, 0
        s.blocks, s.cur = [], None
        s.now, s.vars, s.other = {}, [], []
        s.loops = []
        s.start = s.block(); s.at(s.start)
        s.x, s.y, s.z = (s.ins('param.i64', 'i64', None, text=str(i)) for i in range(3))
        s.env = s.ins('param.i64', 'i64', None, text='3')

    # ---- blocks and instructions
    def block(s): s.blocks.append([]); return len(s.blocks) - 1
    def at(s, b): s.cur = b
    def emit(s, line): s.blocks[s.cur].append(line)
    def ins(s, op, ty, *a, text=None):
        v = V(s, s.n, ty); s.n += 1
        s.emit([f'%{v.n} = {op} ', text if text is not None else ', '.join(map(str, a))])
        v.home = s.cur
        return v
    def op(s, op, ty, *a): return s.ins(f'{op}.{ty}', ty, *a)
    def sees(s, v): return v.home in (s.cur, 0)
    def const(s, x, ty): return s.ins(f'const.{ty}', ty, None, text=str(f32bits(x) if ty == 'f32' else x))
    def val(s, x, ty):
        if isinstance(x, V):
            if x.ty == ty: return x
            if ty == 'i32': return x.i32()
            if ty == 'i64': return x.i64()
            return x.f32()
        return s.const(x, ty)

    # ---- the case
    def buf(s, name, fmt, count, fill='zero', ulp=0):
        b = Buf(s, name, fmt, count, fill)
        if ulp: s.head.append(f'; ulp {name} {ulp}')
        return b
    def num(s, x, ty='i64'):
        off = s.envtop; s.envtop += 8
        s.head.append(f'; env {off} {ty} {x}')
        return s.ins(f'load.{ty}' + ('.i32' if ty == 'i32' else ''), ty, None, text=f'{s.env}[{off}]')
    def expect(s, line): s.head.append(f'; trap {line}')

    # ---- checks
    def newsite(s): s.site += 1; return s.site
    def check(s, i, n): s.emit(f'chkidx {s.val(i, "i64")}, {s.val(n, "i64")}, site {s.newsite()}')
    def chk(s, c): s.emit(f'chk {c}, site {s.newsite()}')
    def sure(s, op, a, b):
        ty = a.ty if isinstance(a, V) else b.ty
        return s.ins(f'{op}.{ty}', ty, s.val(a, ty), s.val(b, ty), text=f'{s.val(a, ty)}, {s.val(b, ty)}, site {s.newsite()}')
    def trap(s): s.emit(f'trap site {s.newsite()}'); s.at(s.block()); s.dead()

    # ---- values
    def var(s, x, ty='i64'): return Var(s, s.val(x, x.ty if isinstance(x, V) else ty))
    def select(s, c, a, b):
        ty = a.ty if isinstance(a, V) else b.ty
        return s.ins(f'select.{ty}', ty, c, s.val(a, ty), s.val(b, ty))
    def fma(s, a, b, c): return s.op('fma', 'f32', s.val(a, 'f32'), s.val(b, 'f32'), s.val(c, 'f32'))
    def un(s, op, a): return s.op(op, a.ty, a)
    def bi(s, op, a, b):
        ty = a.ty if isinstance(a, V) else b.ty
        return s.op(op, ty, s.val(a, ty), s.val(b, ty))
    def callx(s, name, *a): return s.ins(f'callx.f32 @{name}', 'f32', None, text='(' + ', '.join(map(str, a)) + ') pure')
    def slot(s, size, align=8): return s.ins('slot.i64', 'i64', None, text=f'{size} align {align}')
    def load(s, fmt, base, i=None, scale=1, off=0, ty=None):
        t = 'f32' if fmt[0] in 'fb' else ty or 'i64'
        place = f'{base}[{i}*{scale}{off:+}]' if i is not None else f'{base}[{off}]'
        return s.ins(f'load.{fmt}' + ('.i32' if ty == 'i32' else ''), t, None, text=place)
    def save(s, fmt, v, base, i=None, scale=1, off=0):
        place = f'{base}[{i}*{scale}{off:+}]' if i is not None else f'{base}[{off}]'
        s.emit(f'store.{fmt} {v}, {place}')

    # ---- control flow. An edge is (block, values of the variables there)
    def edge(s): return (s.cur, dict(s.now))
    def dead(s): s.now = {v: s.now[v] for v in s.vars if v in s.now}
    def join(s, edges, vars):
        """The current block begins here with the values of all edges"""
        new = {}
        for v in vars:
            if all(v in e for _, e in edges):
                got = [(b, e[v]) for b, e in edges]
                if not got: continue
                p = V(s, s.n, v.ty); s.n += 1; p.home = s.cur
                s.blocks[s.cur].append([f'%{p.n} = phi.{v.ty} ', got])
                new[v] = p
        s.now = new
    def jump(s, to): s.emit(f'jmp b{to}')

    def when(s, c): return When(s, c)
    def otherwise(s): return s.other[-1]
    def loop(s, lo, hi, step=1, end=False): return Loop(s, lo, hi, step, end)
    def forever(s): return Loop(s, None, None, 0, False)
    def brk(s, level=1):
        s.loops[-level].outs.append(s.edge()); s.jump(s.loops[-level].out); s.at(s.block())
    def cont(s, level=1):
        s.loops[-level].conts.append(s.edge()); s.jump(s.loops[-level].next); s.at(s.block())
    def ret(s): s.emit('ret'); s.at(s.block())
    def pick(s, v, cases, default):
        """switch: cases = {number: function}, default = function; each builds its part"""
        out, edges, blocks, now = s.block(), [], [], s.edge()
        rows = [(n, s.block()) for n in cases]; last = s.block()
        s.emit(f'switch {v}, b{last} ' + ' '.join(f'[{n} b{b}]' for n, b in rows))
        for (n, b), f in zip(rows + [(None, last)], list(cases.values()) + [default]):
            s.at(b); s.now = dict(now[1]); f(); edges.append(s.edge()); s.jump(out)
        s.at(out); s.join(edges, s.vars)

    def text(s):
        """The whole file; blocks nobody reaches and jumps behind jumps leave"""
        body, live, todo = {}, set(), [0]
        for i, b in enumerate(s.blocks):
            lines = []
            for l in b:
                lines.append(l)
                if isinstance(l, str) and l.split(' ')[0] in ('jmp', 'br', 'ret', 'trap', 'switch', 'unreachable'): break
            else: lines.append('ret')
            body[i] = lines
        import re
        succ = {i: [int(x) for x in re.findall(r'\bb(\d+)', body[i][-1])] for i in body}
        while todo:
            b = todo.pop()
            if b not in live: live.add(b); todo += succ[b]
        o = list(s.head) + [f'func @{s.name}$gpu(i64, i64, i64, i64) -> () {{']
        for i in sorted(live):
            o.append(f'b{i}:')
            for l in body[i]:
                if isinstance(l, str): o.append('  ' + l)
                elif isinstance(l[1], str): o.append('  ' + l[0] + l[1])
                else: o.append('  ' + l[0] + ' '.join(f'[b{b} {v}]' for b, v in l[1] if b in live and i in succ[b]))
        return '\n'.join(o + ["}"] + list(s.extra)) + '\n'
    extra = []


class When:
    def __init__(s, k, c): s.k, s.c = k, c
    def __enter__(s):
        k = s.k
        s.yes, s.no, s.out = k.block(), k.block(), k.block()
        k.emit(f'br {s.c}, b{s.yes}, b{s.no}')
        s.start = dict(k.now); s.vars = list(k.vars); s.edges = []
        k.at(s.yes)
    def __exit__(s, *e):
        if e[0]: return
        k = s.k
        s.edges.append(k.edge()); k.jump(s.out)
        k.at(s.no); k.now = dict(s.start)
        k.other.append(Else(s))
        s.edges.append(k.edge()); k.jump(s.out)
        k.at(s.out); k.join(s.live(), s.vars)
    def live(s):
        """Edges from blocks that end before they get there do not count"""
        return [e for e in s.edges if s.k.falls(e[0], s.out)]


class Else:
    """The other half: takes back the empty one that __exit__ has made"""
    def __init__(s, w): s.w = w
    def __enter__(s):
        k, w = s.w.k, s.w
        k.blocks[w.out] = []; k.blocks[w.no] = []
        w.edges.pop(); k.at(w.no); k.now = dict(w.start)
    def __exit__(s, *e):
        if e[0]: return
        k, w = s.w.k, s.w
        w.edges.append(k.edge()); k.jump(w.out)
        k.at(w.out); k.join(w.live(), w.vars)


def falls(s, b, to):
    """Does block b really end with the jump to `to`?"""
    for l in s.blocks[b]:
        if isinstance(l, str) and l.split(' ')[0] in ('jmp', 'br', 'ret', 'trap', 'switch', 'unreachable'): return l == f'jmp b{to}'
    return False
Kernel.falls = falls


class Loop:
    def __init__(s, k, lo, hi, step, end): s.k, s.lo, s.hi, s.step, s.end = k, lo, hi, step, end
    def __enter__(s):
        k = s.k
        s.head, s.body, s.next, s.out = k.block(), k.block(), k.block(), k.block()
        s.outs, s.conts = [], []
        if s.lo is not None:
            ty = s.hi.ty if isinstance(s.hi, V) else s.lo.ty if isinstance(s.lo, V) else 'i64'
            s.lo, s.hi = k.val(s.lo, ty), k.val(s.hi, ty)
            s.i = Var(k, s.lo)
        s.vars = list(k.vars)
        if s.end and s.lo is not None:      # tested at its end, entered only if there is a round
            s.outs.append(k.edge())
            k.emit(f'br {s.i.get() < s.hi if s.step > 0 else s.i.get() > s.hi}, b{s.head}, b{s.out}')
        else: k.jump(s.head)
        first = k.edge()
        k.at(s.head); k.join([first], s.vars)
        s.phis = [l for l in k.blocks[s.head] if not isinstance(l, str)]
        s.order = [v for v in s.vars if v in k.now]
        if s.lo is not None and not s.end:
            s.outs.append(k.edge())
            k.emit(f'br {s.i.get() < s.hi if s.step > 0 else s.i.get() > s.hi}, b{s.body}, b{s.out}')
        else: k.jump(s.body)
        k.at(s.body); k.loops.append(s)
        return s.i.get() if s.lo is not None else None
    def __exit__(s, *e):
        if e[0]: return
        k = s.k
        s.conts.append(k.edge()); k.jump(s.next)
        k.loops.pop()
        k.at(s.next); k.join([c for c in s.conts if k.falls(c[0], s.next)], s.vars)
        if not k.now: k.now = {v: s.phiv(v) for v in s.order}
        if s.lo is not None: s.i.set(s.i.get() + s.step)
        if s.end and s.lo is not None:
            s.outs.append(k.edge())
            k.emit(f'br {s.i.get() < s.hi if s.step > 0 else s.i.get() > s.hi}, b{s.head}, b{s.out}')
        else: k.jump(s.head)
        back = k.edge()
        for l, v in zip(s.phis, s.order): l[1].append((back[0], back[1][v]))
        k.at(s.out); k.join(s.outs, s.vars)
        if s.lo is not None: k.vars.remove(s.i); k.now.pop(s.i, None)
        k.vars = [v for v in k.vars if v in s.vars]
    def phiv(s, v):
        for l, w in zip(s.phis, s.order):
            if w is v: return V(s.k, int(l[0].split(' ')[0][1:]), v.ty)
