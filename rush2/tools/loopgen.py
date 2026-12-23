#!/usr/bin/env python3
"""Development aid: random RIR programs full of loops, in the state the scalar passes leave them in.

usage: loopgen.py DIR FIRST COUNT      writes DIR/N.rir for N in FIRST..FIRST+COUNT

Of three programs that follow each other the first has loops of all kinds, the second is made for the vectoriser and the
third for loops that stay scalar. Every program has one function @k with loops over arrays and several functions @main_N that
call it with different numbers of rounds, lengths and data and print the results. Memory is exactly as large as the
program needs, so an access of a wrong place is seen by the evaluator."""
import random, sys

SIZE = {'u8': 1, 'i8': 1, 'u16': 2, 'i16': 2, 'u32': 4, 'i32': 4, 'i64': 8, 'f32': 4, 'f64': 8}
INTS = ['u8', 'i8', 'u16', 'i16', 'u32', 'i32', 'i64']
PURE = {'add', 'sub', 'mul', 'and', 'or', 'xor', 'shl', 'shr', 'sar', 'smin', 'smax', 'umin', 'umax', 'neg', 'not', 'abs', 'sext', 'zext', 'trunc', 'sext8', 'zext8', 'zext16', 'sext16',
        'icmp', 'fcmp', 'select', 'fadd', 'fsub', 'fmul', 'fdiv', 'fmin', 'fmax', 'fneg', 'fabs', 'fsqrt', 'fma', 'fext', 'fcut', 'sitof', 'ftosi', 'const', 'sdiv', 'srem', 'ffloor', 'fround'}


class Func:
    """Text of one function while it is built; equal pure operations are found in dominating blocks."""
    def __init__(s, name, params, rets, attrs=''):
        s.head = f'func @{name}({", ".join(params)}) -> ({", ".join(rets)}){attrs} {{'
        s.lines, s.n, s.b, s.types, s.scopes, s.cur, s.site = [], 0, 0, {}, [{}], None, 0
        s.start(s.block())
        s.params = [s.op('param', t, str(i)) for i, t in enumerate(params)]
    def block(s): s.b += 1; return f'b{s.b - 1}'
    def start(s, b, facts=''): s.lines.append(f'{b}:{facts}'); s.cur = b
    def raw(s, text): s.lines.append('  ' + text)
    def value(s, ty): s.n += 1; v = f'%{s.n}'; s.types[v] = ty; return v
    def op(s, name, ty, args, suffix='', tail=''):
        key = (name, ty, args, suffix)
        if name in PURE:
            for sc in reversed(s.scopes):
                if key in sc: return sc[key]
        v = s.value(ty)
        s.raw(f'{v} = {name}{"." + suffix if name in ("icmp", "fcmp", "load") else "." + ty + ("." + suffix if suffix else "")} {args}{tail}')
        if name in PURE: s.scopes[-1][key] = v
        return v
    def const(s, ty, x): return s.op('const', ty, str(x))
    def new_site(s): s.site += 1; return s.site
    def phi(s, ty): v = s.value(ty); s.lines.append([v, ty, []]); return v, s.lines[-1][2]
    def front(s, lines):
        """Puts lines behind the parameters"""
        s.lines[1 + len(s.params):1 + len(s.params)] = ['  ' + l for l in lines]
    def text(s):
        out = [s.head]
        for l in s.lines:
            if isinstance(l, list): out.append(f'  {l[0]} = phi.{l[1]} ' + ' '.join(f'[{b} {v}]' for b, v in l[2]))
            else: out.append(l)
        return '\n'.join(out + ['}', ''])


class Gen:
    def __init__(s, seed):
        s.r = random.Random(seed)
        s.arrays = []           # (name, format, tag, read only)
        s.f = None
        s.uses = {}             # array -> largest index as (factor of n, constant)
        s.depth = 0
        s.budget = 26

    def p(s, x): return s.r.random() < x
    def pick(s, *a): return s.r.choice(a)

    # ---- expressions: every function returns an SSA name -------------------------------------------
    def conv(s, v, ty):
        f, t = s.f, s.f.types[v]
        if t == ty: return v
        if t == 'i32' and ty == 'i64': return f.op('sext', 'i64', v)
        if t == 'i64' and ty == 'i32': return f.op('trunc', 'i32', v)
        if t in ('i32', 'i64'): return f.op('sitof', ty, v, t)
        if ty in ('i32', 'i64'): return f.op('ftosi', ty, v, t)
        return f.op('fext' if ty == 'f64' else 'fcut', ty, v)

    def load(s, env, k, idx, checked, extra=''):
        f, (name, fmt, tag, ro) = s.f, s.arrays[k]
        if checked: f.raw(f'chkidx {idx}, {env["len" + str(k)]}, site {f.new_site()}')
        ty = 'f32' if fmt == 'f32' else 'f64' if fmt == 'f64' else 'i64'
        short = ty == 'i64' and fmt != 'i64' and s.short
        tail = (' ro' if ro else '') + (f' tag {tag}' if tag else '') + extra
        return f.op('load', 'i32' if short else ty, f'{env["p" + str(k)]}[{idx}*{SIZE[fmt]}]', fmt + ('.i32' if short else ''), tail)

    def store(s, env, k, idx, v, checked):
        f, (name, fmt, tag, ro) = s.f, s.arrays[k]
        want = 'f32' if fmt == 'f32' else 'f64' if fmt == 'f64' else 'i64' if fmt == 'i64' else s.f.types[v] if s.f.types[v] in ('i32', 'i64') else 'i64'
        v = s.conv(v, want)
        if checked: f.raw(f'chkidx {idx}, {env["len" + str(k)]}, site {f.new_site()}')
        f.raw(f'store.{fmt} {v}, {env["p" + str(k)]}[{idx}*{SIZE[fmt]}]' + (f' tag {tag}' if tag else ''))

    def index(s, env, k, var):
        """An index around the loop variable; memory is made large enough for the unchecked ones."""
        f, i = s.f, env[var]
        kind = s.r.random()
        lo, hi = s.ranges[var]                      # as (factor, constant): value < factor * n + constant
        checked = s.p(s.check_rate)
        if kind < 0.6 or s.stride_ok is False and kind < 0.8: a, c, e = 1, 0, i
        elif kind < 0.8:
            c = s.r.randint(1, 3); a = 1; e = f.op(s.adder(), 'i64', f'{i}, {s.f.const("i64", c)}', '', f', site {f.new_site()}' if s.last == 'saddt' else '')
        elif kind < 0.9:
            a, c = 2, s.r.randint(0, 1); e = f.op('mul', 'i64', f'{i}, {f.const("i64", 2)}')
            if c: e = f.op('add', 'i64', f'{e}, {f.const("i64", 1)}')
            s.need(k, 2 * hi[0], 2 * hi[1] + c - 1)
            return e, checked
        elif var in s.simple:
            a, c = 1, 0; e = f.op('sub', 'i64', f'{f.op("add", "i64", f"{env[chr(110)]}, {f.const(chr(105) + str(64), -1)}")}, {i}')
        else: a, c, e = 1, 0, i
        s.need(k, a * hi[0], a * hi[1] + c)
        return e, checked

    def adder(s): s.last = s.pick('add', 'add', 'saddt') if s.checks else 'add'; return s.last
    def need(s, k, a, c): x = s.uses.get(k, (0, 1)); s.uses[k] = (max(x[0], a), max(x[1], c))

    def leaf(s, env, var, fl):
        f = s.f
        x = s.r.random()
        if var and x < 0.65 and s.arrays:
            ks = [k for k, a in enumerate(s.arrays) if (a[1] in ('f32', 'f64')) == fl] or list(range(len(s.arrays)))
            k = s.r.choice(ks); idx, ch = s.index(env, k, var)
            v = s.load(env, k, idx, ch)
            if s.p(0.1) and s.arrays[k][1] in ('i32', 'u8', 'u16', 'i64') and not fl:
                j = s.r.randrange(len(s.arrays)); s.need(j, 1, 0)
                if (s.arrays[j][1] in ('f32', 'f64')) == fl: v = s.load(env, j, s.conv(v, 'i64'), True)
            return v
        if x < 0.75 and var and not fl: return env[var]
        if x < 0.9: return env['c'] if not fl else env['x']
        if fl: return f.const('f64', self_bits(s.r.choice([0.5, 1.0, 2.0, -1.5, 3.25])))
        return f.const('i64', s.r.choice([1, 2, 3, 7, 15, 100, 128, 255, 256, 1000, -1, -7, 65535]))

    def expr(s, env, var, deep, fl):
        f = s.f
        if deep <= 0 or s.p(0.2): return s.conv(s.leaf(env, var, fl), s.fty if fl else s.ity)
        s.budget -= 1
        if fl:
            a = s.expr(env, var, deep - 1, True); ty = s.fty
            x = s.r.random()
            if x < 0.12: return f.op(s.pick('fneg', 'fabs', 'fsqrt', 'ffloor'), ty, a)
            b = s.expr(env, var, deep - 1, True)
            if x < 0.2: return f.op('fma', ty, f'{a}, {b}, {s.expr(env, var, deep - 2, True)}')
            if x < 0.3: return f.op('select', ty, f'{s.cond(env, var, deep - 2)}, {a}, {b}')
            return f.op(s.pick('fadd', 'fsub', 'fmul', 'fmul', 'fadd', 'fmin', 'fmax', 'fdiv'), ty, f'{a}, {b}')
        ty = s.ity
        a = s.expr(env, var, deep - 1, False)
        x = s.r.random()
        if x < 0.08: return f.op(s.pick('neg', 'not', 'abs', 'zext8', 'sext8', 'zext16', 'sext16'), ty, a)
        if x < 0.24:
            c = f.const(ty, s.r.randint(0, 9)); return f.op(s.pick('shl', 'shr', 'sar', 'sar'), ty, f'{a}, {c}')
        if x < 0.34: return f.op('and', ty, f'{a}, {f.const(ty, s.pick(1, 15, 255, 4095, 65535, 65280, -256))}')
        b = s.expr(env, var, deep - 1, False)
        if x < 0.44: return f.op('select', ty, f'{s.cond(env, var, deep - 2)}, {a}, {b}')
        if x < 0.50 and s.checks and ty == 'i64': return f.op(s.pick('saddt', 'ssubt', 'smult'), ty, f'{a}, {b}', '', f', site {f.new_site()}')
        if x < 0.53: return f.op(s.pick('sdiv', 'srem'), ty, f'{a}, {f.const(ty, s.pick(3, 10, 255, 7))}')
        return f.op(s.pick('add', 'add', 'sub', 'mul', 'and', 'or', 'xor', 'smin', 'smax', 'umin', 'umax'), ty, f'{a}, {b}')

    def cond(s, env, var, deep):
        f = s.f
        if s.p(0.12) and var: return f.op('icmp', 'i32', f'{env[var]}, {s.pick(env["c"], f.const("i64", s.r.randint(0, 3)), env["n"])}', s.pick('eq', 'ne', 'lt', 'gt', 'ge') + '.i64')
        if s.p(0.10): return f.op('icmp', 'i32', f'{env["c"]}, {f.const("i64", 2)}', s.pick('eq', 'lt', 'gt') + '.i64')
        if s.p(0.3) and s.floats:
            a, b = s.expr(env, var, deep, True), s.expr(env, var, deep - 1, True)
            return f.op('fcmp', 'i32', f'{a}, {b}', s.pick('eq', 'ne', 'lt', 'le', 'gt', 'ge') + '.' + s.fty)
        a, b = s.expr(env, var, deep, False), s.expr(env, var, deep - 1, False)
        c = f.op('icmp', 'i32', f'{a}, {b}', s.pick('eq', 'ne', 'lt', 'le', 'gt', 'ge', 'ult', 'uge') + '.' + s.ity)
        if s.p(0.15): c = f.op(s.pick('and', 'or'), 'i32', f'{c}, {s.cond(env, var, deep - 1)}')
        return c

    # ---- statements: they change env and return False when control does not go on -------------------------
    def assign(s, env, name, v): env[name] = s.conv(v, s.f.types[env[name]])

    def update(s, env, var):
        """Accumulators: the shapes a vectoriser looks for and some it must not touch."""
        f = s.f
        name = s.r.choice(s.accs)
        ty = f.types[env[name]]
        fl = ty in ('f32', 'f64')
        v = s.conv(s.expr(env, var, s.r.randint(0, 2), fl), ty)
        a = env[name]
        if fl:
            op = s.pick('fadd', 'fmin', 'fmax', 'fadd', 'fma')
            env[name] = v if s.p(0.2) else f.op(op, ty, f'{v}, {s.conv(s.expr(env, var, 0, True), ty)}, {a}' if op == 'fma' else f'{a}, {v}')
            return
        op = s.kinds.setdefault(name, s.pick('add', 'add', 'saddt', 'smin', 'smax', 'and', 'or', 'xor', 'mix', 'umin', 'umax'))
        if op == 'mix': op = s.pick('add', 'xor', 'sub', 'mul')
        if ty == 'i32' and op == 'saddt': op = 'add'
        env[name] = f.op(op, ty, f'{v}, {a}' if s.p(0.15) else f'{a}, {v}', '', f', site {f.new_site()}' if op == 'saddt' else '')

    def body(s, env, var, n, loop):
        for _ in range(n):
            if s.budget <= 0: break
            if not s.stmt(env, var, loop): return False
        return True

    def stmt(s, env, var, loop):
        f, x = s.f, s.r.random()
        s.budget -= 1
        if x < 0.32 and s.outs:
            k = s.r.choice(s.outs); fl = s.arrays[k][1] in ('f32', 'f64')
            v = s.expr(env, var, s.r.randint(0, 3), fl)
            idx, ch = s.index(env, k, var)
            s.store(env, k, idx, v, ch)
        elif x < 0.62: s.update(env, var)
        elif x < 0.76: s.branch(env, var, loop)
        elif x < 0.82 and s.depth < 2: s.loop(env, var)
        elif x < 0.86 and s.exits and loop: s.leave(env, var, loop)
        elif x < 0.89 and s.checks:
            a = s.expr(env, var, 1, False)
            f.raw(f'chk {f.op("icmp", "i32", f"{a}, {f.const(s.ity, s.pick(1 << 20, 300, 1 << 30))}", "lt." + s.ity)}, site {f.new_site()}')
        elif x < 0.93 and s.cell:
            c = s.r.randrange(4) * 8; v = f.op('load', 'i64', f'{env["cell"]}[{c}]', 'i64')
            f.raw(f'store.i64 {f.op("add", "i64", f"{v}, {s.conv(s.expr(env, var, 1, False), chr(105) + str(64))}")}, {env["cell"]}[{c}]')
        elif x < 0.945 and s.prints: f.raw(f'callx @rt_test_print({s.conv(s.expr(env, var, 0, False), "i64")})')
        else: s.update(env, var)
        return True

    def branch(s, env, var, loop):
        f = s.f
        c = s.cond(env, var, 1)
        yes, no, end = f.block(), f.block(), f.block()
        f.raw(f'br {c}, {yes}, {no}')
        ways = []
        for b, n in ((yes, s.r.randint(1, 2)), (no, s.r.randint(0, 2))):
            f.start(b); f.scopes.append({}); e = dict(env)
            live = s.body(e, var, n, loop)
            f.scopes.pop()
            if live: f.raw(f'jmp {end}'); ways.append((f.cur, e))
        f.start(end)
        s.merge(env, ways)

    def merge(s, env, ways):
        for k in env:
            vals = [e[k] for _, e in ways]
            if all(v == vals[0] for v in vals): env[k] = vals[0]
            else:
                v, pairs = s.f.phi(s.f.types[vals[0]])
                pairs += [(b, e[k]) for b, e in ways]
                env[k] = v

    def leave(s, env, var, loop):
        f = s.f
        c = s.cond(env, var, 1)
        out, on = f.block(), f.block()
        f.raw(f'br {c}, {out}, {on}')
        f.start(out); f.scopes.append({})
        if s.p(0.6) and loop is not None: f.raw(f'jmp {loop[0]}'); loop[1].append((f.cur, dict(env)))
        else:
            v = s.conv(env[s.r.choice(s.accs)], 'i64'); f.raw(f'ret {v}')
        f.scopes.pop(); f.start(on)

    def loop(s, env, outer):
        f = s.f
        s.depth += 1
        var = f'i{s.depth}'
        head, body, end = f.block(), f.block(), f.block()
        step = s.pick(1, 1, 1, 1, 1, 1, 1, 2, 3) if not s.plain else 1
        down = s.p(0.08) and not s.plain
        zero = f.const('i64', 0)
        lo, hi, bound = zero, env['n'], (1, 0)
        if outer and s.p(0.3): lo = env[outer]
        elif s.p(0.15): lo = f.const('i64', s.r.randint(1, 3))
        if s.p(0.12): k = s.pick(1, 2, 3, 4, 7, 8, 9, 16, 17); hi, bound = f.const('i64', k), (0, k)
        elif outer and s.depth == 2 and s.p(0.4): hi, bound = env['m'], (0, 12)
        saved = s.ranges.get(var)
        s.ranges[var] = ((0, 0), bound)
        if hi == env['n'] and lo == zero and step == 1 and not down: s.simple.add(var)
        else: s.simple.discard(var)
        bottom = s.p(0.06) and not down and (lo == zero or outer and lo == env[outer] and hi == env['n'])
        pre = f.cur
        if down: lo, hi = f.op('add', 'i64', f'{hi}, {f.const("i64", -1)}'), zero
        f.raw(f'jmp {head}')
        f.scopes.append({})
        f.start(head, ' independent' if s.independent else '')
        i, ipairs = f.phi('i64'); ipairs.append((pre, lo))
        names = [k for k in env if k not in ('n', 'c', 'x', 'm', 'cell') and not k.startswith(('p', 'len', 'i'))]
        phis = {k: f.phi(f.types[env[k]]) for k in names}
        for k in names: phis[k][1].append((pre, env[k]))
        inner = dict(env); inner.update({k: phis[k][0] for k in names}); inner[var] = i
        breaks = []
        cc = 'ge' if down else 'lt'
        if step == 1 and not down and lo == zero and hi == env['n'] and s.p(0.1): cc = 'ne'
        # A loop that is entered without a test still has to stay inside its arrays: the call gives n >= 1 then
        if not bottom:
            c = f.op('icmp', 'i32', f'{i}, {hi}', cc + '.i64')
            f.raw(f'br {c}, {body}, {end}')
            breaks.append((f.cur, dict(inner)))
        else: s.nonzero = True; f.raw(f'jmp {body}')
        f.start(body)
        live = s.body(inner, var, s.r.randint(1, 3 if s.depth == 1 else 2), (end, breaks))
        assert live
        op = 'saddt' if s.checks and s.p(0.4) else 'add'
        nxt = f.op(op, 'i64', f'{i}, {f.const("i64", -1 if down else step)}', '', f', site {f.new_site()}' if op == 'saddt' else '')
        if bottom:
            c = f.op('icmp', 'i32', f'{nxt}, {hi}', 'lt.i64'); back = f.cur
            f.raw(f'br {c}, {head}, {end}'); breaks.append((back, dict(inner)))
        else: back = f.cur; f.raw(f'jmp {head}')
        ipairs.append((back, nxt))
        for k in names: phis[k][1].append((back, inner[k]))
        f.scopes.pop()
        f.start(end)
        keep = {k: env[k] for k in env}
        ways = [(b, {k: e[k] for k in keep}) for b, e in breaks]
        s.merge(env, ways)
        if saved: s.ranges[var] = saved
        s.depth -= 1

    # ---- shapes the front end writes for library reductions: separate accumulators ----------------------------
    def lanes(s, env):
        f = s.f; w = s.pick(4, 8); ty = s.pick('f32', 'f64'); k = len(s.arrays)
        ks = [j for j, a in enumerate(s.arrays) if a[1] == ty]
        if not ks: return
        k = s.r.choice(ks); j = s.r.choice(ks); dot = s.p(0.5)
        head, body, end = f.block(), f.block(), f.block()
        pre = f.cur; whole = f.op('and', 'i64', f'{env["n"]}, {f.const("i64", -w)}'); zero = f.const('i64', 0); z = f.const(ty, 0)
        f.raw(f'jmp {head}'); f.scopes.append({}); f.start(head)
        i, ip = f.phi('i64'); ip.append((pre, zero)); accs = [f.phi(ty) for _ in range(w)]
        for _, a in accs: a.append((pre, z))
        c = f.op('icmp', 'i32', f'{i}, {whole}', 'lt.i64'); f.raw(f'br {c}, {body}, {end}'); f.start(body)
        s.need(k, 1, 0); s.need(j, 1, 0)
        nxts = []
        for q in range(w):
            at = f'{SIZE[ty] * q}'
            t = f' tag {s.arrays[k][2]}' if s.arrays[k][2] else ''
            t2 = f' tag {s.arrays[j][2]}' if s.arrays[j][2] else ''
            v = f.op('load', ty, f'{env["p" + str(k)]}[{i}*{SIZE[ty]}+{at}]', ty, t)
            if dot: nxts.append(f.op('fma', ty, f'{v}, {f.op("load", ty, f"{env[chr(112) + str(j)]}[{i}*{SIZE[ty]}+{at}]", ty, t2)}, {accs[q][0]}'))
            else: nxts.append(f.op('fadd', ty, f'{accs[q][0]}, {v}'))
        n2 = f.op('add', 'i64', f'{i}, {f.const("i64", w)}'); ip.append((f.cur, n2))
        for (_, a), v in zip(accs, nxts): a.append((f.cur, v))
        f.raw(f'jmp {head}'); f.scopes.pop(); f.start(end)
        t = accs[0][0]
        for a, _ in accs[1:]: t = f.op('fadd', ty, f'{t}, {a}')
        for name in s.accs:
            if f.types[env[name]] == ty: env[name] = f.op('fadd', ty, f'{env[name]}, {t}'); return
        env['h'] = f.op('xor', 'i64', f'{env["h"]}, {f.op("ftosi", "i64", t, ty)}')

    # ---- the whole program ----------------------------------------------------------------------------------------
    def settings(s):
        r = s.r
        s.plain = s.p(0.55)                         # simple loops, the ones worth vectorising
        s.checks, s.exits, s.prints, s.cell = s.p(0.6), s.p(0.25) and not s.plain, s.p(0.08), s.p(0.15)
        s.check_rate = r.choice([0, 0.5, 1.0]); s.floats = s.p(0.4); s.fty = s.pick('f32', 'f64'); s.ity = 'i32' if s.p(0.15) else 'i64'
        s.short = s.p(0.15); s.stride_ok = s.p(0.3); s.independent = False; s.nonzero = False; s.last = ''
        s.ranges, s.simple, s.kinds = {}, set(), {}
        s.simple_start = 0.8
        s.extent_rate = 0.3
        s.near = False                              # single numbers near the ends of their type inside the data
        s.masks = [(15, 0), (255, 0), (-1, 0), (-1, 0), (1, 0), (7, -3), (0, 1), (1023, -500), (0xffffffff, 0)]     # numbers: random & a + b

    def program(s):
        r = s.r
        s.settings()
        tagged = s.p(0.6)
        na = r.randint(1, 4)
        one = s.pick(*INTS)
        for k in range(na):
            fmt = one if s.p(0.5) else s.pick(*INTS)
            if s.floats and s.p(0.6): fmt = s.fty
            s.arrays.append((f'a{k}', fmt, k + 1 if tagged else 0, False))
        s.outs = [k for k in range(na) if s.p(0.5)]
        s.arrays = [(a, b, c, k not in s.outs and s.p(0.5)) for k, (a, b, c, _) in enumerate(s.arrays)]
        params = ['i64'] * (2 * na + 4) + ['f64']
        if len([p for p in params if p == 'i64']) > 20: params = params[:20]
        f = s.f = Func('k', params, ['i64'])
        env = {}
        for k in range(na): env['p' + str(k)] = f.params[2 * k]; env['len' + str(k)] = f.params[2 * k + 1]
        env['n'], env['c'], env['m'], env['cell'] = f.params[2 * na:2 * na + 4]
        env['x'] = f.params[-1]
        env['h'] = f.const('i64', 0)
        s.accs = ['s0', 's1'][:r.randint(1, 2)] + (['g0'] if s.floats else [])
        for a in s.accs:
            if a == 'g0': env[a] = f.const(s.fty, 0)
            else: env[a] = f.const(s.ity, s.pick(0, 0, 0, 5, -3)) if s.p(s.simple_start) else s.conv(env['c'], s.ity)
        for _ in range(r.randint(1, 2)):
            s.budget = 26
            if s.floats and s.p(0.15): s.lanes(env)
            else: s.loop(env, None)
        f.front(s.extents(env))
        for a in s.accs: env['h'] = f.op('xor', 'i64', f'{f.op("mul", "i64", env["h"] + ", " + f.const("i64", 1000003))}, {s.hashed(env[a])}')
        f.raw(f'ret {env["h"]}')
        out = [f.text()] + [helper() for helper in HELPERS] + [s.main(j, params, na, tagged) for j in range(9)]
        return '\n'.join(out)

    def extents(s, env):
        """True statements about the arrays, with the length that the checks look at or with the number that the loops need"""
        out = []
        for k, (_, fmt, _, _) in enumerate(s.arrays):
            a, c = s.uses.get(k, (0, 1))
            if s.p(0.5): out.append(f'extent {env["p" + str(k)]}, {env["len" + str(k)]}, {SIZE[fmt]}')
            if a >= 0 and c >= 0 and s.p(s.extent_rate):
                n = env['n']
                if a != 1: v = s.f.value('i64'); out.append(f'{v} = mul.i64 {n}, {a}'); n = v
                if c: v = s.f.value('i64'); out.append(f'{v} = add.i64 {n}, {c}'); n = v
                out.append(f'extent {env["p" + str(k)]}, {n}, {SIZE[fmt]}')
        return out

    def hashed(s, v):
        f, t = s.f, s.f.types[v]
        if t == 'i64': return v
        if t == 'i32': return f.op('sext', 'i64', v)
        if t == 'f32': v = f.op('fext', 'f64', v)
        return f.op('bits', 'i64', f.op('select', 'f64', f'{f.op("fcmp", "i32", f"{v}, {v}", "eq.f64")}, {v}, {f.const("f64", 0)}'), 'f64')

    def main(s, j, params, na, tagged):
        r = s.r
        f = Func(f'main_{j}', [], ['i64'])
        n = r.choice([0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 23, 31, 32, 33, 40, 47, 63, 64, 65, 100, 130, 200]) if j else r.choice([16, 32, 64, 100])
        if s.nonzero: n = max(n, 1)
        if s.depth_of_nest(): n = min(n, 24)
        m = r.randint(0, 11)
        args, slots = [], []
        share = not tagged and s.p(0.5) and na > 1 and not s.arrays[0][3] and not s.arrays[1][3] and not s.independent
        for k in range(na):
            fmt = s.arrays[k][1]; a, c = s.uses.get(k, (0, 1)); count = max(a * n + c, 1)
            length = count if r.random() < 0.8 else min(count, r.choice([0, 1, max(count - 1, 0), n // 2, n]))
            if share and k == 1 and s.arrays[0][1] == fmt:
                off = r.choice([0, 1, 2, 3, 4, 8, 16, 17]); base, room = slots[0][0], slots[0][1]
                if off + count <= room: ptr = f.op('add', 'i64', f'{base}, {f.const("i64", off * SIZE[fmt])}'); args += [ptr, f.const('i64', length)]; continue
            room = count + (r.choice([1, 2, 3, 4, 8, 16, 17]) + count if share and k == 0 else 0)
            ptr = f.value('i64'); f.raw(f'{ptr} = slot.i64 {room * SIZE[fmt]} align {r.choice([SIZE[fmt], 16])}')
            slots.append((ptr, room, fmt))
            seed = f.const('i64', r.randrange(1 << 40))
            if fmt in ('f32', 'f64'): f.raw(f'call @fill_{fmt}({ptr}, {f.const("i64", room)}, {seed})')
            else:
                mask, base = r.choice(s.masks)
                f.raw(f'call @fill_int({ptr}, {f.const("i64", room)}, {seed}, {f.const("i64", mask)}, {f.const("i64", base)}, {f.const("i64", SIZE[fmt])})')
                if s.near and s.p(0.5):
                    at = f.const('i64', r.choice([0, room - 1, room // 2, r.randrange(room)]) * SIZE[fmt])
                    x = f.const('i64', r.choice([-1, 0, 1, 127, 128, 255, 256, 32767, 32768, 65535, (1 << 31) - 1, 1 << 31, -(1 << 31), -(1 << 63), (1 << 63) - 1, 1 << 40]))
                    f.raw(f'store.{fmt} {x}, {ptr}[{at}]')
            args += [ptr, f.const('i64', length)]
        cell = f.value('i64'); f.raw(f'{cell} = slot.i64 32 align 16'); f.raw(f'call @fill_int({cell}, {f.const("i64", 4)}, {f.const("i64", 5)}, {f.const("i64", 15)}, {f.const("i64", 0)}, {f.const("i64", 8)})')
        args += [f.const('i64', n), f.const('i64', r.choice([0, 1, 2, 3, 5, 100, -4, 1 << 40, (1 << 63) - 1])), f.const('i64', m), cell]
        args.append(f.const('f64', self_bits(r.choice([0.0, 1.0, 2.5, -3.0]))))
        v = f.op('call', 'i64', f'@k({", ".join(args)})')
        for ptr, room, fmt in slots + [(cell, 4, 'i64')]:
            h = f.op('call', 'i64', f'@hash_{fmt if fmt in ("f32", "f64") else "bytes"}({ptr}, {f.const("i64", room if fmt in ("f32", "f64") else room * SIZE[fmt])})')
            f.raw(f'callx @rt_test_print({h})')
        f.raw(f'ret {v}')
        return f.text()

    def depth_of_nest(s): return 'i2' in s.ranges


class VecGen(Gen):
    """Loops that the vectoriser should take, with everything it has to get right: lanes of all widths, masks,
    pairs, turned order, checks, exits, sums near the ends of their type."""

    def index(s, env, k, var):
        if s.independent or s.p(0.5):
            _, hi = s.ranges[var]
            s.need(k, *hi)
            return env[var], s.p(s.check_rate)
        return super().index(env, k, var)

    def turned(s, env, k, var):
        """n - 1 - i"""
        f, (_, hi) = s.f, s.ranges[var]
        s.need(k, *hi)
        last = f.op('add', 'i64', f'{env["n"]}, {f.const("i64", -1)}')
        return f.op('sub', 'i64', f'{last}, {env[var]}'), s.p(s.check_rate)

    def two(s, env, var, fl):
        """Something made from a[2 * i] and a[2 * i + 1]"""
        f = s.f
        ks = [k for k, a in enumerate(s.arrays) if (a[1] in ('f32', 'f64')) == fl]
        if not ks or s.independent: return s.read(env, var, fl)
        k, (_, hi) = s.r.choice(ks), s.ranges[var]
        low = f.op('mul', 'i64', f'{env[var]}, {f.const("i64", 2)}')
        high = f.op('add', 'i64', f'{low}, {f.const("i64", 1)}')
        s.need(k, 2 * hi[0], 2 * hi[1])
        a, b = s.load(env, k, low, False), s.load(env, k, high, False)
        return f.op(s.pick('fsub', 'fmul', 'fadd') if fl else s.pick('sub', 'add', 'xor', 'smax'), s.f.types[a], f'{a}, {b}')

    def either(s, env, var, fl):
        """if c { a } else { b } as blocks with a phi"""
        f, ty = s.f, s.fty if fl else s.ity
        c = s.cond(env, var, 1)
        yes, no, end = f.block(), f.block(), f.block()
        f.raw(f'br {c}, {yes}, {no}')
        ways = []
        for b in (yes, no):
            f.start(b); f.scopes.append({})
            x = s.expr(env, var, s.r.randint(0, 1), fl)
            if s.checks and not fl and ty == 'i64' and s.p(0.5):
                y = env['c'] if s.p(0.5) else s.expr(env, var, 0, fl)
                x = f.op(s.pick('saddt', 'ssubt'), ty, f'{x}, {y}', '', f', site {f.new_site()}')
            f.scopes.pop()
            f.raw(f'jmp {end}'); ways.append((f.cur, x))
        f.start(end)
        v, pairs = f.phi(ty)
        pairs += ways
        return v

    def leaf(s, env, var, fl):
        x = s.r.random()
        if x < 0.55: return s.read(env, var, fl)
        if x < 0.59: return s.two(env, var, fl)
        if x < 0.64 and not fl: return s.f.op('zext', 'i64', s.cond(env, var, 0))
        if x < 0.70 and not fl: return env[var]
        if x < 0.80: return env['x'] if fl else env['c']
        if fl: return s.f.const('f64', self_bits(s.r.choice([0.5, 1.0, 2.0, -1.5, 3.25, 255.0])))
        return s.f.const('i64', s.r.choice([1, 2, 3, 5, 7, 15, 16, 100, 127, 128, 255, 256, -1, -2, -7, -128, 1000, 32767, 65535, 65536]))

    def read(s, env, var, fl):
        ks = [k for k, a in enumerate(s.arrays) if (a[1] in ('f32', 'f64')) == fl]
        if not ks or s.p(0.05): ks = list(range(len(s.arrays)))
        k = s.r.choice(ks)
        idx, ch = s.index(env, k, var)
        return s.load(env, k, idx, ch)

    def expr(s, env, var, deep, fl):
        f, x = s.f, s.r.random()
        ty = s.fty if fl else s.ity
        if deep <= 0 or x < 0.15: return s.conv(s.leaf(env, var, fl), ty)
        s.budget -= 1
        if x < 0.20 and s.budget > 4: return s.either(env, var, fl)
        a = s.expr(env, var, deep - 1, fl)
        if x < 0.27: return f.op('select', ty, f'{s.cond(env, var, 1)}, {a}, {s.expr(env, var, deep - 1, fl)}')
        if fl:
            if x < 0.33: return f.op(s.pick('fneg', 'fabs', 'ffloor', 'fsqrt', 'fround'), ty, a)
            b = s.expr(env, var, deep - 1, True)
            if x < 0.42: return f.op('fma', ty, f'{a}, {b}, {s.expr(env, var, 0, True)}')
            return f.op(s.pick('fadd', 'fsub', 'fmul', 'fmin', 'fmax'), ty, f'{a}, {b}')
        if x < 0.35: return f.op(s.pick('neg', 'not', 'abs', 'zext8', 'sext8', 'zext16', 'sext16'), ty, a)
        if x < 0.50: return f.op(s.pick('shl', 'shr', 'sar', 'shr'), ty, f'{a}, {f.const(ty, s.pick(0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 31))}')
        if x < 0.58: return f.op('and', ty, f'{a}, {f.const(ty, s.pick(1, 15, 127, 255, 4095, 65535, 65280, -256))}')
        b = s.expr(env, var, deep - 1, False)
        if x < 0.62 and s.checks: return f.op(s.pick('saddt', 'ssubt'), ty, f'{a}, {b}', '', f', site {f.new_site()}')
        ops = ['add', 'add', 'sub', 'and', 'or', 'xor', 'smin', 'smax', 'umin', 'umax']
        if s.products: ops += ['mul', 'mul', 'mul']
        return f.op(s.r.choice(ops), ty, f'{a}, {b}')

    def cond(s, env, var, deep):
        f, x = s.f, s.r.random()
        if x < 0.2 and deep > 0: return f.op(s.pick('and', 'or', 'xor'), 'i32', f'{s.cond(env, var, 0)}, {s.cond(env, var, 0)}')
        if s.floats and s.p(0.4):
            a, b = s.expr(env, var, 1, True), s.expr(env, var, 0, True)
            return f.op('fcmp', 'i32', f'{a}, {b}', s.pick('eq', 'ne', 'lt', 'le', 'gt', 'ge') + '.' + s.fty)
        a, b = s.expr(env, var, 1, False), s.expr(env, var, 0, False)
        return f.op('icmp', 'i32', f'{a}, {b}', s.pick('eq', 'ne', 'lt', 'le', 'gt', 'ge', 'ult', 'ule', 'ugt', 'uge') + '.' + s.ity)

    def stmt(s, env, var, loop):
        x = s.r.random()
        s.budget -= 1
        if s.leaves and loop and s.p(0.4): s.leave(env, var, loop)
        elif x < 0.4 and s.outs: s.write(env, var)
        elif x < 0.75: s.update(env, var)
        elif x < 0.88: s.under(env, var, loop)
        elif x < 0.94 and s.checks: s.check(env, var)
        else: s.update(env, var)
        return True

    def count(s, env, var):
        """An accumulator grows by one"""
        f, name = s.f, s.r.choice(s.accs)
        if s.kinds.setdefault(name, 'add') not in ('add', 'saddt') or f.types[env[name]] != 'i64': return s.update(env, var)
        checked = s.kinds[name] == 'saddt'
        env[name] = f.op(s.kinds[name], 'i64', f'{env[name]}, {f.const("i64", 1)}', '', f', site {f.new_site()}' if checked else '')

    def value(s, env, var, k): return s.expr(env, var, s.r.randint(0, 3), s.arrays[k][1] in ('f32', 'f64'))

    def write(s, env, var):
        """A store, or two next to each other"""
        f, k = s.f, s.r.choice(s.outs)
        if s.p(0.2) and not s.independent:
            _, hi = s.ranges[var]
            low = f.op('mul', 'i64', f'{env[var]}, {f.const("i64", 2)}')
            high = f.op('add', 'i64', f'{low}, {f.const("i64", 1)}')
            s.need(k, 2 * hi[0], 2 * hi[1] + 1)
            v, u = s.value(env, var, k), s.value(env, var, k)
            for at, x in s.r.sample([(low, v), (high, u)], 2): s.store(env, k, at, x, False)
            return
        v = s.value(env, var, k)
        idx, ch = s.index(env, k, var)
        s.store(env, k, idx, v, ch)

    def check(s, env, var):
        """Checks of data that hold nearly always: conversions, indices for another array"""
        f = s.f
        if s.p(0.4):
            v = s.conv(s.read(env, var, False), 'i64')
            f.raw(f'chkidx {v}, {f.const("i64", s.pick(256, 65536, 1 << 31, 1 << 62))}, site {f.new_site()}')
            return
        a = s.expr(env, var, 1, False)
        c = f.op('icmp', 'i32', f'{a}, {f.const(s.ity, s.pick(255, 65535, 32767, (1 << 31) - 1))}', s.pick('le', 'ule', 'ne', 'lt') + '.' + s.ity)
        f.raw(f'chk {c}, site {f.new_site()}')

    def under(s, env, var, loop):
        """if c { } else { }: a store there needs something that opens its place"""
        f = s.f
        opened = None
        if s.outs and s.p(0.6):
            k = s.r.choice(s.outs)
            idx, _ = s.turned(env, k, var) if s.p(0.35) and var in s.simple and not s.independent else s.index(env, k, var)
            opened = (k, idx, s.p(0.5))
            if not opened[2]: s.load(env, k, idx, False)
        c = s.cond(env, var, 1)
        yes, no, end = f.block(), f.block(), f.block()
        f.raw(f'br {c}, {yes}, {no}')
        ways = []
        for b in (yes, no):
            f.start(b); f.scopes.append({}); e = dict(env)
            for _ in range(s.r.randint(0, 2)):
                x = s.r.random()
                if opened and x < 0.5: s.store(e, opened[0], opened[1], s.value(e, var, opened[0]), opened[2])
                elif x < 0.6 and s.checks: s.check(e, var)
                elif x < 0.64: s.count(e, var)
                elif x < 0.7 and s.budget > 6: s.budget -= 3; s.under(e, var, None)
                else: s.update(e, var)
            f.scopes.pop()
            f.raw(f'jmp {end}'); ways.append((f.cur, e))
        f.start(end)
        s.merge(env, ways)

    def settings(s):
        super().settings()
        s.plain, s.exits, s.prints, s.cell, s.stride_ok = True, False, False, False, False
        s.checks, s.leaves, s.products = s.p(0.5), s.p(0.15), s.p(0.6)
        s.extent_rate = 0.9 if s.leaves else 0.4
        s.independent = s.p(0.1)
        s.near, s.simple_start = True, 0.6


class ScalarGen(Gen):
    """Loops without a vector form: indices from tables, fields of structures, checked sums with large numbers in them, a
    second counter, chains from round to round."""
    ROOM = 64                                       # elements of an array that is used as a table

    def settings(s):
        super().settings()
        s.plain, s.exits, s.cell, s.prints = s.p(0.6), s.p(0.25), s.p(0.1), s.p(0.04)
        s.checks, s.stride_ok, s.near, s.extent_rate = s.p(0.8), True, True, 0.8
        s.check_rate = s.pick(0, 0, 0.3, 1.0)
        s.masks = [(15, 0), (31, 0), (63, 0), (63, 0), (7, 1), (1, 0), (255, 0), (-1, 0), (1023, -500)]
        s.second = None                             # (start, step) of the second counter of the loop in work
        s.first = False                             # the next body is the one of an outer loop

    def of_kind(s, fl): return [k for k, a in enumerate(s.arrays) if (a[1] in ('f32', 'f64')) == fl]

    def looked_up(s, env, var, k):
        """An index for table k out of another array, and whether it has to be checked"""
        f = s.f
        ints = s.of_kind(False)
        if not ints: return None
        x = s.conv(s.plain_read(env, var, s.r.choice(ints)), 'i64')
        mask = 0
        if s.p(0.5): mask = s.pick(7, 15, 31, 63); x = f.op('and', 'i64', f'{x}, {f.const("i64", mask)}')
        if s.p(0.25): c = s.pick(1, 2, -1, 3); mask = 0; x = f.op('add', 'i64', f'{x}, {f.const("i64", c)}')
        elif s.p(0.1): mask = 0; x = f.op('xor', 'i64', f'{x}, {f.op("and", "i64", env[var] + ", " + f.const("i64", 3))}')
        s.need(k, 0, s.ROOM)
        return x, not mask or s.p(0.6)

    def plain_read(s, env, var, k):
        _, hi = s.ranges[var]
        if s.second and s.depth == 1 and s.p(0.3):
            start, step = s.second
            s.need(k, step * hi[0], step * hi[1] + start)
            return s.load(env, k, env['k0'], s.p(s.check_rate))
        s.need(k, *hi)
        return s.load(env, k, env[var], s.p(s.check_rate))

    def field(s, env, var, k):
        """Address of a field of an array of structures"""
        f, (_, hi), size = s.f, s.ranges[var], SIZE[s.arrays[k][1]]
        w = s.wide.setdefault(k, s.pick(2, 3, 3, 4, 5, 7))
        s.need(k, w * hi[0], w * hi[1])
        at = f.op('mul', 'i64', f'{env[var]}, {f.const("i64", w * size)}')
        return f.op('add', 'i64', f'{env["p" + str(k)]}, {at}'), s.r.randrange(w) * size

    def leaf(s, env, var, fl):
        f, x = s.f, s.r.random()
        ks = s.of_kind(fl)
        if var and ks and x < 0.35:
            k = s.r.choice(ks); at = s.looked_up(env, var, k)
            if at: return s.load(env, k, at[0], at[1])
        if var and ks and x < 0.6:
            k = s.r.choice(ks); name, fmt, tag, ro = s.arrays[k]
            p, off = s.field(env, var, k)
            return f.op('load', fmt if fl else 'i64', f'{p}[{off}]', fmt, (' ro' if ro else '') + (f' tag {tag}' if tag else ''))
        if var and ks and x < 0.75: return s.plain_read(env, var, s.r.choice(ks))
        if x < 0.8 and s.depth == 1 and not fl and s.second: return env['k0']
        return super().leaf(env, var, fl)

    def update(s, env, var):
        f, name = s.f, s.r.choice(s.accs)
        if f.types[env[name]] != 'i64' or s.p(0.5): return super().update(env, var)
        # A checked sum, or a chain in which every round needs the one before
        v = s.conv(s.expr(env, var, s.r.randint(0, 1), False), 'i64')
        kind = s.kinds.setdefault(name, s.pick('saddt', 'saddt', 'add', 'mix'))
        if kind == 'saddt' and s.checks: env[name] = f.op('saddt', 'i64', f'{env[name]}, {v}', '', f', site {f.new_site()}')
        elif kind == 'mix': env[name] = f.op('xor', 'i64', f'{f.op("mul", "i64", env[name] + ", " + f.const("i64", 31))}, {v}')
        else: super().update(env, var)

    def stmt(s, env, var, loop):
        f, x = s.f, s.r.random()
        if x > 0.3 or not s.outs or var is None: return super().stmt(env, var, loop)
        s.budget -= 1
        k = s.r.choice(s.outs); name, fmt, tag, ro = s.arrays[k]; fl = fmt in ('f32', 'f64')
        if s.p(0.5):
            # What stands at an index from a table changes
            at = s.looked_up(env, var, k)
            if not at: return super().stmt(env, var, loop)
            old = s.load(env, k, at[0], at[1])
            new = f.op('fadd' if fl else s.pick('add', 'xor', 'smax'), f.types[old], f'{old}, {s.conv(s.expr(env, var, 0, fl), f.types[old])}')
            s.store(env, k, at[0], new, False)
        else:
            p, off = s.field(env, var, k)
            v = s.conv(s.expr(env, var, 1, fl), fmt if fl else 'i64')
            f.raw(f'store.{fmt} {v}, {p}[{off}]' + (f' tag {tag}' if tag else ''))
        return True

    def loop(s, env, outer):
        if s.depth == 0:
            s.first, s.second = True, (s.r.randint(0, 3), s.pick(1, 1, 2, 3)) if s.p(0.4) else None
            env['k0'] = s.f.const('i64', s.second[0] if s.second else 0)
        super().loop(env, outer)

    def body(s, env, var, n, loop):
        mine, s.first = s.first, False
        live = super().body(env, var, n, loop)
        if mine and live and s.second: env['k0'] = s.f.op('add', 'i64', f'{env["k0"]}, {s.f.const("i64", s.second[1])}')
        return live

    def program(s):
        s.wide = {}
        return super().program()


def self_bits(x):
    import struct
    return struct.unpack('<q', struct.pack('<d', x))[0]


def fill_int():
    return '''func @fill_int(i64, i64, i64, i64, i64, i64) -> () {
b0:
  %0 = param.i64 0
  %1 = param.i64 1
  %2 = param.i64 2
  %3 = param.i64 3
  %4 = param.i64 4
  %5 = param.i64 5
  jmp b1
b1:
  %6 = phi.i64 [b0 0] [b7 %20]
  %7 = phi.i64 [b0 %2] [b7 %10]
  %8 = icmp.lt.i64 %6, %1
  br %8, b2, b8
b2:
  %9 = mul.i64 %7, 6364136223846793005
  %10 = add.i64 %9, 1442695040888963407
  %11 = sar.i64 %10, 29
  %12 = xor.i64 %11, %10
  %13 = and.i64 %12, %3
  %14 = add.i64 %13, %4
  %15 = mul.i64 %6, %5
  %16 = add.i64 %0, %15
  switch %5, b6 [1 b3] [2 b4] [4 b5]
b3:
  store.u8 %14, %16[0]
  jmp b7
b4:
  store.u16 %14, %16[0]
  jmp b7
b5:
  store.i32 %14, %16[0]
  jmp b7
b6:
  store.i64 %14, %16[0]
  jmp b7
b7:
  %20 = add.i64 %6, 1
  jmp b1
b8:
  ret
}
'''


def fill_float(ty):
    size = SIZE[ty]
    return f'''func @fill_{ty}(i64, i64, i64) -> () {{
b0:
  %0 = param.i64 0
  %1 = param.i64 1
  %2 = param.i64 2
  jmp b1
b1:
  %6 = phi.i64 [b0 0] [b2 %20]
  %7 = phi.i64 [b0 %2] [b2 %10]
  %8 = icmp.lt.i64 %6, %1
  br %8, b2, b3
b2:
  %9 = mul.i64 %7, 6364136223846793005
  %10 = add.i64 %9, 1442695040888963407
  %11 = sar.i64 %10, 53
  %12 = sitof.{ty}.i64 %11
  %13 = const.{ty} {0x3e000000 if ty == 'f32' else 0x3fc0000000000000}
  %14 = fmul.{ty} %12, %13
  store.{ty} %14, %0[%6*{size}]
  %20 = add.i64 %6, 1
  jmp b1
b3:
  ret
}}
'''


def hash_bytes():
    return '''func @hash_bytes(i64, i64) -> (i64) {
b0:
  %0 = param.i64 0
  %1 = param.i64 1
  jmp b1
b1:
  %6 = phi.i64 [b0 0] [b2 %20]
  %7 = phi.i64 [b0 7] [b2 %10]
  %8 = icmp.lt.i64 %6, %1
  br %8, b2, b3
b2:
  %9 = load.u8 %0[%6]
  %11 = mul.i64 %7, 1000003
  %10 = add.i64 %11, %9
  %20 = add.i64 %6, 1
  jmp b1
b3:
  ret %7
}
'''


def hash_float(ty):
    bits = f'%12 = bits.i64.f64 %13' if ty == 'f64' else '%14 = bits.i32.f32 %13\n  %12 = sext.i64 %14'
    return f'''func @hash_{ty}(i64, i64) -> (i64) {{
b0:
  %0 = param.i64 0
  %1 = param.i64 1
  jmp b1
b1:
  %6 = phi.i64 [b0 0] [b2 %20]
  %7 = phi.i64 [b0 7] [b2 %10]
  %8 = icmp.lt.i64 %6, %1
  br %8, b2, b3
b2:
  %9 = load.{ty} %0[%6*{SIZE[ty]}]
  %15 = fcmp.eq.{ty} %9, %9
  %16 = const.{ty} 0
  %13 = select.{ty} %15, %9, %16
  {bits}
  %11 = mul.i64 %7, 1000003
  %10 = add.i64 %11, %12
  %20 = add.i64 %6, 1
  jmp b1
b3:
  ret %7
}}
'''


HELPERS = [fill_int, lambda: fill_float('f32'), lambda: fill_float('f64'), hash_bytes, lambda: hash_float('f32'), lambda: hash_float('f64')]

if __name__ == '__main__':
    where, first, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    for i in range(first, first + count):
        with open(f'{where}/{i}.rir', 'w') as out: out.write((Gen, VecGen, ScalarGen)[i % 3](i).program())
