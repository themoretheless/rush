#!/usr/bin/env python3
"""c2rir.py [--checked] [--clang] FILE.c > FILE.rir

Test programs for the optimiser from C. The way: clang makes LLVM IR, this script writes the same program as RIR.
Without options the IR is what clang has before its own passes: every variable is a slot, nothing is folded. With
--clang it is the result of -O2 (without vectors and unrolling), which our own result is compared with.
--checked turns additions, subtractions and multiplications that must not overflow in C into checked ones.
Only what the kernels in tests/opt/kernels need is translated; anything else ends with a message.
"""
import re, struct, subprocess, sys

FLAGS = {'nsw', 'nuw', 'exact', 'inbounds', 'nneg', 'disjoint', 'samesign', 'nusw', 'fast', 'nnan', 'ninf', 'nsz', 'arcp',
         'contract', 'afn', 'reassoc', 'volatile', 'tail', 'musttail', 'notail'}
CONDITIONS = {'eq': 'eq', 'ne': 'ne', 'slt': 'lt', 'sle': 'le', 'sgt': 'gt', 'sge': 'ge', 'ult': 'ult', 'ule': 'ule', 'ugt': 'ugt', 'uge': 'uge'}
INTEGER = {'add': 'add', 'sub': 'sub', 'mul': 'mul', 'and': 'and', 'or': 'or', 'xor': 'xor', 'shl': 'shl', 'lshr': 'shr', 'ashr': 'sar',
           'sdiv': 'sdiv', 'udiv': 'udiv', 'srem': 'srem', 'urem': 'urem'}
FLOAT = {'fadd': 'fadd', 'fsub': 'fsub', 'fmul': 'fmul', 'fdiv': 'fdiv'}
TOKEN = re.compile(r'\s*(-?\d+\.\d+e[-+]\d+|c"(?:[^"\\]|\\[0-9A-Fa-f]{2})*"|"[^"]*"|%"[^"]*"|@"[^"]*"|[%@!#]?[-\w.$]+|\.\.\.|[<>\[\]{}(),=*:|])')


def tokens(text):
    out, at = [], 0
    text = text.split(', !')[0]
    while at < len(text):
        m = TOKEN.match(text, at)
        if not m:
            if text[at:].strip().startswith(';') or not text[at:].strip(): break
            raise SyntaxError(text[at:])
        out.append(m.group(1))
        at = m.end()
    return out


class Reader:
    """Tokens of one line with the few pieces of LLVM syntax that occur everywhere"""

    def __init__(s, toks, types):
        s.t, s.i, s.types = toks, 0, types

    def peek(s): return s.t[s.i] if s.i < len(s.t) else ''

    def next(s):
        s.i += 1
        return s.t[s.i - 1]

    def take(s, x):
        if s.peek() == x:
            s.i += 1
            return True
        return False

    def want(s, x):
        if not s.take(x): raise SyntaxError(f'{x} expected at {" ".join(s.t[s.i:s.i + 8])} in {" ".join(s.t)}')

    def flags(s):
        found = set()
        while s.peek() in FLAGS: found.add(s.next())
        return found

    def type(s):
        x = s.next()
        if x in ('float', 'double', 'ptr', 'void') or re.fullmatch(r'i\d+', x): return x
        if x == '[':
            n = int(s.next())
            s.want('x')
            t = s.type()
            s.want(']')
            return ('array', n, t)
        if x == '{' or x == '<':
            packed = x == '<'
            if packed: s.want('{')
            l = []
            while not s.take('}'):
                l.append(s.type())
                s.take(',')
            if packed: s.want('>')
            return ('struct', packed, l)
        if x[0] == '%': return s.types[x]
        raise SyntaxError(f'type {x} in {" ".join(s.t)}')

    def attributes(s):
        """Words between a type and a value that say something about the argument"""
        while s.peek() and s.peek()[0] not in '%@' and re.fullmatch(r'[a-z_]+', s.peek()) and s.peek() not in ('null', 'undef', 'poison', 'true', 'false', 'zeroinitializer', 'getelementptr'):
            s.next()
            if s.peek() == '(':
                depth = 0
                while True:
                    x = s.next()
                    depth += (x == '(') - (x == ')')
                    if depth == 0: break
            elif re.fullmatch(r'\d+', s.peek()) and s.t[s.i - 1] == 'align': s.next()


def size_of(t):
    """Bytes and alignment"""
    if isinstance(t, str):
        if t in ('ptr', 'double'): return 8, 8
        if t == 'float': return 4, 4
        n = int(t[1:])
        b = 1
        while b * 8 < n: b *= 2
        return b, b
    if t[0] == 'array':
        n, a = size_of(t[2])
        return n * t[1], a
    at, most = 0, 1
    for f in t[2]:
        n, a = size_of(f)
        if t[1]: a = 1
        at = (at + a - 1) // a * a + n
        most = max(most, a)
    return (at + most - 1) // most * most, most


def field_at(t, k):
    at = 0
    for i, f in enumerate(t[2]):
        n, a = size_of(f)
        if t[1]: a = 1
        at = (at + a - 1) // a * a
        if i == k: return at, f
        at += n
    raise IndexError(k)


def rir_type(t):
    if t == 'ptr': return 'i64'
    if t == 'float': return 'f32'
    if t == 'double': return 'f64'
    if isinstance(t, str) and t[0] == 'i':
        n = int(t[1:])
        if n <= 32: return 'i32'
        if n == 64: return 'i64'
    raise SyntaxError(f'no type for {t}')


def bits_of(t): return 64 if t == 'ptr' else int(t[1:])


def float_bits(t, text):
    """LLVM writes both kinds as a double, in decimal or as its bits"""
    x = struct.unpack('>d', bytes.fromhex(text[2:].rjust(16, '0')))[0] if text.startswith('0x') else float(text)
    return struct.unpack('<I', struct.pack('<f', x))[0] if t == 'float' else struct.unpack('<Q', struct.pack('<d', x))[0]


def signed(x, bits):
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x


class Module:
    def __init__(s, checked):
        s.types, s.out, s.checked, s.noinline, s.sites = {}, [], checked, set(), 0

    def read(s, text):
        lines = text.split('\n')
        for l in lines:
            m = re.match(r'(%[\w.$"]+) = type (.*)', l)
            if m: s.types[m.group(1)] = Reader(tokens(m.group(2)), s.types).type()
            m = re.match(r'attributes (#\d+) = \{(.*)', l)
            if m and re.search(r'\bnoinline\b', m.group(2)): s.noinline.add(m.group(1))
        i = 0
        while i < len(lines):
            l = lines[i]
            if l.startswith('@'): s.data(l)
            if l.startswith('define '):
                body = []
                i += 1
                while lines[i] != '}':
                    body.append(lines[i])
                    i += 1
                s.out.append(Function(s, l, body).text())
            i += 1
        return '\n'.join(s.out)

    def data(s, line):
        name, rest = line.split(' = ', 1)
        r = Reader(tokens(rest), s.types)
        writable = False
        while r.peek() in ('internal', 'private', 'unnamed_addr', 'local_unnamed_addr', 'global', 'constant', 'common', 'dso_local', 'hidden'):
            if r.next() == 'global': writable = True
        t = r.type()
        n, align = size_of(t)
        image, places = bytearray(n), []
        s.value_bytes(r, t, image, 0, places)
        while r.take(','):
            if r.next() == 'align': align = int(r.next())
            else: r.next()
        head = f'data @{plain(name)} align {align}{" rw" if writable else ""}'
        if not any(image) and not places: s.out.append(f'{head} zero {n}')
        else: s.out.append(f'{head} x"{image.hex()}"' + ''.join(f' ptr {at} @{plain(g)}' for at, g in places))

    def value_bytes(s, r, t, image, at, places):
        x = r.peek()
        if x == 'zeroinitializer' or x == 'null' or x == 'undef' or x == 'poison': return r.next()
        if isinstance(t, tuple):
            if x.startswith('c"'):
                raw = r.next()[2:-1]
                b = re.sub(rb'\\([0-9A-Fa-f]{2})', lambda m: bytes([int(m.group(1), 16)]), raw.encode())
                image[at:at + len(b)] = b
                return
            packed = r.take('<')
            r.next()
            k = 0
            while r.peek() not in ('}', ']'):
                f = r.type()
                n = size_of(f)[0]
                off = k * n if t[0] == 'array' else field_at(t, k)[0]
                s.value_bytes(r, f, image, at + off, places)
                r.take(',')
                k += 1
            r.next()
            if packed: r.want('>')
            return
        x = r.next()
        if t == 'ptr':
            if x[0] != '@': raise SyntaxError(f'address {x}')
            places.append((at, x))
            return
        if t in ('float', 'double'): v = float_bits(t, x)
        else: v = {'true': 1, 'false': 0}.get(x) if x in ('true', 'false') else int(x)
        n = size_of(t)[0]
        image[at:at + n] = (v & ((1 << (8 * n)) - 1)).to_bytes(n, 'little')


def plain(name): return re.sub(r'\W', '_', name.strip('@%"').replace('"', ''))


class Function:
    def __init__(s, module, head, body):
        s.m, s.names, s.blocks, s.first, s.count = module, {}, {}, [], 0
        toks = tokens(head)
        r = Reader(toks, module.types)
        inside = False
        r.next()
        while True:
            x = r.peek()
            if x in ('internal', 'private'): inside = True
            if x in ('void', 'ptr', 'float', 'double', '[', '{', '<') or re.fullmatch(r'i\d+', x) or x.startswith('%'): break
            r.next()
            if r.peek() == '(':
                while r.next() != ')': pass
            if x == 'align': r.next()
        ret = r.type()
        s.name = plain(r.next())
        r.want('(')
        s.lines, params = [], []
        while not r.take(')'):
            t = r.type()
            r.attributes()
            v = s.fresh()
            s.names[r.next()] = v
            s.first.append(f'  {v} = param.{rir_type(t)} {len(params)}')
            params.append(rir_type(t))
            r.take(',')
        s.ret = ret
        rets = '' if ret == 'void' else rir_type(ret)
        attr = ''
        if any(x in module.noinline for x in toks[r.i:]): attr += ' noinline'
        if not inside and s.name != 'main': attr += ' export'
        s.head = f'func @{s.name}({", ".join(params)}) -> ({rets}){attr} {{'
        s.phis = []
        s.now = 'entry'
        # The entry block has the number behind the parameters or a name
        joined = []
        for l in body:
            if joined and (joined[-1].rstrip().endswith('[') or (joined[-1].startswith('  switch') and not joined[-1].rstrip().endswith(']'))): joined[-1] += ' ' + l.strip()
            else: joined.append(l)
        s.order = [s.now]
        s.code = {s.now: []}
        s.alias = {}
        for l in joined:
            m = re.match(r'([\w.$"-]+):', l)
            if m:
                if not s.code[s.now] and len(s.order) == 1:
                    s.alias['%' + m.group(1)] = s.now
                    continue
                s.now = m.group(1)
                s.order.append(s.now)
                s.code[s.now] = []
            elif l.strip(): s.code[s.now].append(l.strip())
        if '%entry' not in s.alias: s.alias[f'%{len(params)}'] = 'entry'
        s.out = {}
        for b in s.order:
            s.now, s.lines = b, []
            for l in s.code[b]: s.instruction(l)
            s.out[b] = s.lines
        s.finish_phis()

    def fresh(s):
        s.count += 1
        return f'%{s.count - 1}'

    def label(s, x):
        x = s.alias.get(x, x.strip('%'))
        return f'b{s.order.index(x)}'

    def named(s, x):
        """The RIR value of an LLVM name, which may be defined further down"""
        if x not in s.names: s.names[x] = s.fresh()
        return s.names[x]

    def const(s, ty, bits):
        v = s.fresh()
        s.first.append(f'  {v} = const.{ty} {bits}')
        return v

    def value(s, r, t):
        x = r.next()
        if x[0] == '%': return s.named(x)
        if x[0] == '@':
            v = s.fresh()
            s.first.append(f'  {v} = addr.i64 @{plain(x)}')
            return v
        if x in ('null', 'undef', 'poison', 'zeroinitializer', 'false'): return s.const(rir_type(t), 0)
        if x == 'true': return s.const('i32', 1)
        if x == 'getelementptr':
            r.flags()
            r.want('(')
            keep, s.lines = s.lines, s.first
            v = s.gep(r)
            s.lines = keep
            r.want(')')
            return v
        if t in ('float', 'double'): return s.const(rir_type(t), float_bits(t, x))
        b = bits_of(t)
        # Narrow numbers are kept with zeros above
        return s.const(rir_type(t), signed(int(x), b) if b in (32, 64) else int(x) & ((1 << b) - 1))

    def emit(s, text, v=None):
        v = v or s.fresh()
        s.lines.append(f'  {v} = {text}')
        return v

    def typed(s, r):
        t = r.type()
        r.attributes()
        return t, s.value(r, t)

    def low(s, v, t, name=None):
        """The low bits of v as a value of type t"""
        b = bits_of(t)
        if b in (32, 64): return v if name is None else s.emit(f'or.{rir_type(t)} {v}, 0', name)
        return s.emit(f'and.i32 {v}, {(1 << b) - 1}', name)

    def high(s, v, t):
        """Sign extended to 32 bits"""
        b = bits_of(t)
        if b in (32, 64): return v
        if b == 8: return s.emit(f'sext8.i32 {v}')
        if b == 16: return s.emit(f'sext16.i32 {v}')
        return s.emit(f'sar.i32 {s.emit(f"shl.i32 {v}, {32 - b}")}, {32 - b}')

    def gep(s, r):
        t = r.type()
        r.want(',')
        _, v = s.typed(r)
        offset, first = 0, True
        while r.take(','):
            ty = r.type()
            r.attributes()
            step = 0
            if not first and t[0] == 'struct':
                step, t = field_at(t, int(r.next()))
                offset += step
                continue
            if not first: t = t[2]
            first = False
            n = size_of(t)[0]
            if re.fullmatch(r'-?\d+', r.peek()):
                offset += int(r.next()) * n
                continue
            i = s.value(r, ty)
            if bits_of(ty) < 64: i = s.emit(f'sext.i64 {s.high(i, ty)}')
            if n != 1: i = s.emit(f'mul.i64 {i}, {n}')
            v = s.emit(f'add.i64 {v}, {i}')
        if offset: v = s.emit(f'add.i64 {v}, {offset}')
        return v

    def instruction(s, line):
        r = Reader(tokens(line), s.m.types)
        name = None
        if r.peek()[0] == '%':
            name = s.named(r.next())
            r.want('=')
        r.flags()
        op = r.next()
        flags = r.flags()
        if op in INTEGER:
            t = r.type()
            a = s.value(r, t)
            r.want(',')
            b = s.value(r, t)
            ty = rir_type(t)
            if s.m.checked and 'nsw' in flags and op in ('add', 'sub', 'mul') and bits_of(t) >= 32:
                s.m.sites += 1
                s.emit(f's{op}t.{ty} {a}, {b}, site {s.m.sites}', name)
                return
            if bits_of(t) in (32, 64): s.emit(f'{INTEGER[op]}.{ty} {a}, {b}', name)
            else:
                if op in ('ashr', 'sdiv', 'srem'): a = s.high(a, t)
                if op in ('sdiv', 'srem'): b = s.high(b, t)
                s.low(s.emit(f'{INTEGER[op]}.{ty} {a}, {b}'), t, name)
        elif op in FLOAT:
            t = r.type()
            a = s.value(r, t)
            r.want(',')
            s.emit(f'{FLOAT[op]}.{rir_type(t)} {a}, {s.value(r, t)}', name)
        elif op == 'fneg':
            t, a = s.typed(r)
            s.emit(f'fneg.{rir_type(t)} {a}', name)
        elif op == 'icmp':
            cc = r.next()
            t = r.type()
            a = s.value(r, t)
            r.want(',')
            b = s.value(r, t)
            if cc[0] == 's': a, b = s.high(a, t), s.high(b, t)
            s.emit(f'icmp.{CONDITIONS[cc]}.{rir_type(t)} {a}, {b}', name)
        elif op == 'fcmp':
            cc = r.next()
            t = r.type()
            a = s.value(r, t)
            r.want(',')
            b = s.value(r, t)
            ty = rir_type(t)
            if cc[0] == 'o' and cc not in ('one', 'ord'): s.emit(f'fcmp.{cc[1:]}.{ty} {a}, {b}', name)
            elif cc == 'une': s.emit(f'fcmp.ne.{ty} {a}, {b}', name)
            elif cc in ('uno', 'ord'):
                x, y = s.emit(f'fcmp.eq.{ty} {a}, {a}'), s.emit(f'fcmp.eq.{ty} {b}, {b}')
                both = s.emit(f'and.i32 {x}, {y}', name if cc == 'ord' else None)
                if cc == 'uno': s.emit(f'xor.i32 {both}, 1', name)
            else:
                no = {'ugt': 'le', 'uge': 'lt', 'ult': 'ge', 'ule': 'gt'}[cc]
                s.emit(f'xor.i32 {s.emit(f"fcmp.{no}.{ty} {a}, {b}")}, 1', name)
        elif op == 'alloca':
            t = r.type()
            n, a = size_of(t)
            while r.take(','):
                if r.next() == 'align': a = int(r.next())
            s.first.append(f'  {name} = slot.i64 {n} align {a}')
        elif op == 'load':
            r.flags()
            t = r.type()
            r.want(',')
            _, p = s.typed(r)
            s.load(t, p, name)
        elif op == 'store':
            r.flags()
            t, v = s.typed(r)
            r.want(',')
            _, p = s.typed(r)
            s.lines.append(f'  store.{ {1: "u8", 2: "u16", 4: "u32", 8: "i64"}[size_of(t)[0]] if t not in ("float", "double") else rir_type(t)} {v}, {p}[0]')
        elif op == 'getelementptr':
            v = s.gep(r)
            s.emit(f'add.i64 {v}, 0', name)
        elif op == 'br':
            if r.take('label'):
                s.lines.append(f'  jmp {s.label(r.next())}')
                return
            _, c = s.typed(r)
            r.want(',')
            r.want('label')
            yes = s.label(r.next())
            r.want(',')
            r.want('label')
            s.lines.append(f'  br {c}, {yes}, {s.label(r.next())}')
        elif op == 'switch':
            t, v = s.typed(r)
            r.want(',')
            r.want('label')
            other = s.label(r.next())
            r.want('[')
            if bits_of(t) < 64: v = s.emit(f'{"sext" if bits_of(t) == 32 else "zext"}.i64 {v}')
            cases = []
            while not r.take(']'):
                r.type()
                k = int(r.next())
                if bits_of(t) < 32: k &= (1 << bits_of(t)) - 1
                r.want(',')
                r.want('label')
                cases.append(f'[{k} {s.label(r.next())}]')
            s.lines.append(f'  switch {v}, {other} {" ".join(cases)}')
        elif op == 'ret':
            if r.peek() == 'void': s.lines.append('  ret')
            else: s.lines.append(f'  ret {s.typed(r)[1]}')
        elif op == 'unreachable': s.lines.append('  unreachable')
        elif op == 'phi':
            t = r.type()
            pairs = []
            while r.take('['):
                v = s.value(r, t)
                r.want(',')
                pairs.append((r.next(), v))
                r.want(']')
                r.take(',')
            s.phis.append((s.now, len(s.lines), name, rir_type(t), pairs))
            s.lines.append(None)
        elif op == 'select':
            _, c = s.typed(r)
            r.want(',')
            t, a = s.typed(r)
            r.want(',')
            _, b = s.typed(r)
            s.emit(f'select.{rir_type(t)} {c}, {a}, {b}', name)
        elif op == 'freeze':
            t, a = s.typed(r)
            s.copy(t, a, name)
        elif op in ('zext', 'sext', 'trunc', 'fpext', 'fptrunc', 'sitofp', 'uitofp', 'fptosi', 'fptoui', 'bitcast', 'ptrtoint', 'inttoptr'): s.convert(op, r, name)
        elif op == 'call': s.call(r, name)
        else: raise SyntaxError(f'instruction {line}')

    def copy(s, t, a, name):
        ty = rir_type(t)
        if ty[0] == 'i': s.emit(f'or.{ty} {a}, 0', name)
        else: s.emit(f'fneg.{ty} {s.emit(f"fneg.{ty} {a}")}', name)

    def load(s, t, p, name):
        if t in ('float', 'double'): s.emit(f'load.{rir_type(t)} {p}[0]', name)
        else: s.emit({1: 'load.u8.i32', 2: 'load.u16.i32', 4: 'load.u32.i32', 8: 'load.i64'}[size_of(t)[0]] + f' {p}[0]', name)

    def convert(s, op, r, name):
        t, a = s.typed(r)
        r.want('to')
        to = r.type()
        x, y = rir_type(t), rir_type(to)
        if op == 'zext':
            if y == 'i64': s.emit(f'zext.i64 {a}' if x == 'i32' else f'or.i64 {a}, 0', name)
            else: s.emit(f'or.i32 {a}, 0', name)
        elif op == 'sext':
            a = s.high(a, t)
            if y == 'i64': s.emit(f'sext.i64 {a}', name)
            else: s.low(a, to, name)
        elif op == 'trunc': s.low(s.emit(f'trunc.i32 {a}') if x == 'i64' and y == 'i32' else a, to, name)
        elif op == 'fpext': s.emit(f'fext.f64 {a}', name)
        elif op == 'fptrunc': s.emit(f'fcut.f32 {a}', name)
        elif op == 'sitofp': s.emit(f'sitof.{y}.{x} {s.high(a, t)}', name)
        elif op == 'uitofp': s.emit(f'uitof.{y}.{x} {a}', name)
        elif op == 'fptosi': s.emit(f'ftosi.{y}.{x} {a}', name)
        elif op == 'fptoui': s.emit(f'ftoui.{y}.{x} {a}', name)
        elif x[0] != y[0]: s.emit(f'bits.{y}.{x} {a}', name)
        else: s.copy(t, a, name)

    def call(s, r, name):
        while not (r.peek() in ('void', 'ptr', 'float', 'double', '{') or re.fullmatch(r'i\d+', r.peek())):
            r.next()
            if r.peek() == '(':
                while r.next() != ')': pass
        ret = r.type()
        if r.peek() == '(':
            while r.next() != ')': pass
        f = r.next()
        r.want('(')
        types, args = [], []
        while not r.take(')'):
            if r.peek() == 'metadata': return
            t, v = s.typed(r)
            types.append(t)
            args.append(v)
            r.take(',')
        if f.startswith('@llvm.'):
            s.intrinsic(f[6:], ret, types, args, name)
            return
        known = re.search(r'^define .*' + re.escape(f) + r'\(', s.m.source, re.M)
        what = f'{"call" if known else "callx"}{"" if ret == "void" else "." + rir_type(ret)} @{plain(f)}({", ".join(args)})'
        if ret == 'void': s.lines.append('  ' + what)
        else: s.emit(what, name)

    def intrinsic(s, f, ret, types, a, name):
        base = f.split('.')[0]
        ty = rir_type(ret) if ret != 'void' else ''
        if base in ('lifetime', 'assume', 'experimental', 'dbg', 'prefetch'): return
        if base in ('memcpy', 'memmove'): s.lines.append(f'  mcopy {a[0]}, {a[1]}, {a[2]}')
        elif base == 'memset': s.lines.append(f'  mfill {a[0]}, {s.emit(f"zext.i64 {a[1]}")}, {a[2]}')
        elif base in ('smin', 'smax', 'umin', 'umax'):
            if base[0] == 's' and bits_of(ret) < 32: s.low(s.emit(f'{base}.{ty} {s.high(a[0], ret)}, {s.high(a[1], ret)}'), ret, name)
            else: s.emit(f'{base}.{ty} {a[0]}, {a[1]}', name)
        elif base == 'abs': s.low(s.emit(f'abs.{ty} {s.high(a[0], ret)}'), ret, name)
        elif base in ('ctpop', 'bswap', 'bitreverse', 'ctlz', 'cttz') and bits_of(ret) in (32, 64):
            s.emit(f'{ {"ctpop": "popcnt", "bswap": "bswap", "bitreverse": "rbit", "ctlz": "clz", "cttz": "ctz"}[base]}.{ty} {a[0]}', name)
        elif base == 'ctpop': s.emit(f'popcnt.i32 {a[0]}', name)
        elif base == 'bswap' and bits_of(ret) == 16: s.emit(f'shr.i32 {s.emit(f"bswap.i32 {a[0]}")}, 16', name)
        elif base in ('fshl', 'fshr') and bits_of(ret) in (32, 64):
            w = bits_of(ret)
            if a[0] == a[1]: s.emit(f'ror.{ty} {a[0]}, {a[2] if base == "fshr" else s.emit(f"sub.{ty} 0, {a[2]}")}', name)
            else:
                n = s.emit(f'and.{ty} {a[2]}, {w - 1}')
                if base == 'fshr': n = s.emit(f'sub.{ty} {w}, {n}')
                x = s.emit(f'shl.{ty} {a[0]}, {n}')
                y = s.emit(f'shr.{ty} {s.emit(f"shr.{ty} {a[1]}, 1")}, {s.emit(f"sub.{ty} {w - 1}, {n}")}')
                s.emit(f'or.{ty} {x}, {y}', name)
        elif base == 'usub': s.emit(f'sub.{ty} {s.emit(f"umax.{ty} {a[0]}, {a[1]}")}, {a[1]}', name)
        elif base in ('fabs', 'sqrt', 'floor', 'ceil', 'trunc', 'roundeven', 'rint'):
            s.emit(f'{ {"fabs": "fabs", "sqrt": "fsqrt", "floor": "ffloor", "ceil": "fceil", "trunc": "ftrunc", "roundeven": "fround", "rint": "fround"}[base]}.{ty} {a[0]}', name)
        elif base in ('fma', 'fmuladd'): s.emit(f'fma.{ty} {a[0]}, {a[1]}, {a[2]}', name)
        elif base in ('minnum', 'maxnum', 'minimumnum', 'maximumnum'): s.emit(f'f{base[:3]}.{ty} {a[0]}, {a[1]}', name)
        elif base in ('fptosi', 'fptoui'): s.emit(f'fto{base[4:]}.{ty}.{rir_type(types[0])} {a[0]}', name)
        else: raise SyntaxError(f'intrinsic {f}')

    def finish_phis(s):
        for b, at, name, ty, pairs in s.phis:
            s.out[b][at] = f'  {name} = phi.{ty} ' + ' '.join(f'[{s.label(p)} {v}]' for p, v in pairs)

    def text(s):
        l = [s.head]
        for b in s.order:
            l.append(f'b{s.order.index(b)}:')
            if b == 'entry': l += s.first
            l += s.out[b]
        return '\n'.join(l) + '\n}\n'


def clang(path, options):
    return subprocess.run(['clang', '-S', '-emit-llvm', '-o', '-', '-fno-stack-protector', '-ffp-contract=off', '-fno-math-errno', *options, path],
                          capture_output=True, text=True, check=True).stdout


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    m = Module('--checked' in sys.argv)
    if '--clang' in sys.argv: text = clang(args[0], ['-O2', '-fno-vectorize', '-fno-slp-vectorize', '-fno-unroll-loops', '-mllvm', '-disable-loop-idiom-all'])
    else: text = clang(args[0], ['-O1', '-Xclang', '-disable-llvm-passes'])
    m.source = text
    print(m.read(text))


main()
