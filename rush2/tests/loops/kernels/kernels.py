#!/usr/bin/env python3
"""The kernels as the front end writes them, with the checks of the language. usage: kernels.py > kernels.rir

Every kernel gets the addresses of its arrays, then their lengths where the program could not prove an index,
then numbers. The same loops stand in kernels.c."""
import os, re, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../../tools'))
from loopcases import numbered

OUT = []


# Runs of elements among the parameters: address, length, bytes of an element
RUNS = {'sum_i64': 'a n 8', 'sum_i32': 'a n 4', 'dot_i8': 'a n 1 b m 1', 'saxpy_f32': 'x n 4 y m 4', 'saxpy_f64': 'x n 8 y m 8', 'convert': 'a n 2 b n 4', 'count_over': 'a n 4', 'least_most': 'a n 4',
        'clamp': 'a n 1 b n 1', 'prefix': 'a n 4 b n 8', 'reverse': 'a m 4 b n 4', 'stencil': 'a n 4 b n 4', 'histogram': 'a n 1 h 256 8', 'gather': 'a n 4 w m 8', 'count_byte': 'a n 1', 'blend': 'a n 1 b n 1',
        'structs': 'a n 32', 'find': 'a n 4', 'interleave': 'a n 2 b n 2', 'sum_f32': 'a n 4'}


def kernel(name, params, result, text):
    """params: name:type, the types of address and number are i64"""
    runs = RUNS.get(name, '').split()
    text = ''.join(f'  extent %{p}, {n if n.isdigit() else "%" + n}, {z}\n' for p, n, z in zip(runs[::3], runs[1::3], runs[2::3])) + text
    ps = [p.split(':') if ':' in p else (p, 'i64') for p in params.split()]
    head = ''.join(f'  %{n} = param.{t} {i}\n' for i, (n, t) in enumerate(ps))
    OUT.append(numbered(f'func @{name}({", ".join(t for _, t in ps)}) -> ({result}) export {{\nb0:\n{head}{text}}}\n'))


def loop(body, state=(), result=None, start='0', bound='%n', facts=''):
    """for i in start..bound; state: (name, type, start value, value for the next round)"""
    phis = ''.join(f'  %{n} = phi.{t} [b0 {v}] [b9 {w}]\n' for n, t, v, w in state)
    return f'''  jmp b1
b1:{facts}
  %i = phi.i64 [b0 {start}] [b9 %in]
{phis}  %go = icmp.lt.i64 %i, {bound}
  br %go, b2, b3
b2:
{body}  jmp b9
b9:
  %in = add.i64 %i, 1
  jmp b1
b3:
  ret{" " + result if result else ""}
'''


S = [('s', 'i64', '0', '%s1')]
kernel('sum_i64', 'a n', 'i64', loop('''  %x = load.i64 %a[%i*8] ro
  %s1 = saddt.i64 %s, %x, site 1
''', S, '%s'))
kernel('sum_i32', 'a n', 'i64', loop('''  %x = load.i32 %a[%i*4] ro
  %s1 = saddt.i64 %s, %x, site 1
''', S, '%s'))
kernel('dot_i8', 'a b n m', 'i64', loop('''  %x = load.i8 %a[%i] ro
  chkidx %i, %m, site 1
  %y = load.i8 %b[%i] ro
  %p = mul.i64 %x, %y
  %s1 = saddt.i64 %s, %p, site 2
''', S, '%s'))
for f, z in (('f32', 4), ('f64', 8)):
    kernel(f'saxpy_{f}', f'x y n m k:{f}', '', loop(f'''  %v = load.{f} %x[%i*{z}] ro
  chkidx %i, %m, site 1
  %w = load.{f} %y[%i*{z}] tag 1
  %p = fmul.{f} %v, %k
  %q = fadd.{f} %w, %p
  store.{f} %q, %y[%i*{z}] tag 1
'''))
kernel('convert', 'a b n k:f32', '', loop('''  %x = load.i16 %a[%i*2] ro
  %f = sitof.f32.i64 %x
  %g = fmul.f32 %f, %k
  store.f32 %g, %b[%i*4] tag 1
'''))
kernel('count_over', 'a n t', 'i64', loop('''  %x = load.i32 %a[%i*4] ro
  %q = icmp.gt.i64 %x, %t
  br %q, b4, b5
b4:
  %s2 = add.i64 %s, 1
  jmp b5
b5:
  %s1 = phi.i64 [b2 %s] [b4 %s2]
''', S, '%s'))
kernel('least_most', 'a n', 'i64', loop('''  %x = load.i32 %a[%i*4] ro
  %l1 = smin.i64 %l, %x
  %h1 = smax.i64 %h, %x
''', [('l', 'i64', '9223372036854775807', '%l1'), ('h', 'i64', '-9223372036854775808', '%h1')]).replace('  ret\n', '  %d = sub.i64 %h, %l\n  ret %d\n'))
kernel('clamp', 'a b n lo hi', '', loop('''  %x = load.u8 %a[%i] ro
  %y = smax.i64 %x, %lo
  %z = smin.i64 %y, %hi
  store.u8 %z, %b[%i] tag 1
'''))
kernel('prefix', 'a b n', '', loop('''  %x = load.i32 %a[%i*4] ro
  %s1 = saddt.i64 %s, %x, site 1
  store.i64 %s1, %b[%i*8] tag 1
''', S))
kernel('reverse', 'a b n m', '', loop('''  %l = add.i64 %n, -1
  %j = sub.i64 %l, %i
  chkidx %j, %m, site 1
  %x = load.i32 %a[%j*4] ro
  store.i32 %x, %b[%i*4] tag 1
'''))
kernel('matmul', 'a b c n', '', '''  jmp b1
b1:
  %i = phi.i64 [b0 0] [b8 %in]
  %c1 = icmp.lt.i64 %i, %n
  br %c1, b2, b9
b2:
  jmp b3
b3:
  %k = phi.i64 [b2 0] [b7 %kn]
  %c2 = icmp.lt.i64 %k, %n
  br %c2, b4, b8
b4:
  %r = mul.i64 %i, %n
  %rk = add.i64 %r, %k
  %x = load.f64 %a[%rk*8] ro
  jmp b5
b5:
  %j = phi.i64 [b4 0] [b6 %jn]
  %c3 = icmp.lt.i64 %j, %n
  br %c3, b6, b7
b6:
  %rb = mul.i64 %k, %n
  %at = add.i64 %rb, %j
  %y = load.f64 %b[%at*8] ro
  %to = add.i64 %r, %j
  %z = load.f64 %c[%to*8] tag 1
  %w = fma.f64 %x, %y, %z
  store.f64 %w, %c[%to*8] tag 1
  %jn = add.i64 %j, 1
  jmp b5
b7:
  %kn = add.i64 %k, 1
  jmp b3
b8:
  %in = add.i64 %i, 1
  jmp b1
b9:
  ret
''')
kernel('stencil', 'a b n k:f32', '', '''  %e = add.i64 %n, -1
''' + loop('''  %h = add.i64 %i, -1
  %x = load.f32 %a[%h*4] ro
  %y = load.f32 %a[%i*4] ro
  %j = add.i64 %i, 1
  %z = load.f32 %a[%j*4] ro
  %p = fadd.f32 %x, %y
  %q = fadd.f32 %p, %z
  %w = fmul.f32 %q, %k
  store.f32 %w, %b[%i*4] tag 1
''', start='1', bound='%e'))
kernel('histogram', 'a h n', '', loop('''  %x = load.u8 %a[%i] ro
  %y = load.i64 %h[%x*8] tag 1
  %z = saddt.i64 %y, 1, site 1
  store.i64 %z, %h[%x*8] tag 1
'''))
kernel('gather', 'a w n m', 'i64', loop('''  %x = load.u32 %a[%i*4] ro
  chkidx %x, %m, site 1
  %y = load.i64 %w[%x*8] ro
  %s1 = saddt.i64 %s, %y, site 2
''', S, '%s'))
kernel('count_byte', 'a n t', 'i64', loop('''  %x = load.u8 %a[%i] ro
  %q = icmp.eq.i64 %x, %t
  %z = zext.i64 %q
  %s1 = add.i64 %s, %z
''', S, '%s'))
kernel('blend', 'a b n k', '', loop('''  %x = load.u8 %a[%i] ro
  %y = load.u8 %b[%i] tag 1
  %k1 = and.i64 %k, 255
  %k2 = sub.i64 256, %k1
  %p = mul.i64 %x, %k1
  %q = mul.i64 %y, %k2
  %r = add.i64 %p, %q
  %t = add.i64 %r, 128
  %u = sar.i64 %t, 8
  store.u8 %u, %b[%i] tag 1
'''))
kernel('structs', 'a n', 'f64', loop('''  %o = mul.i64 %i, 32
  %p = add.i64 %a, %o
  %x = load.f64 %p[+0] ro
  %y = load.f64 %p[+8] ro
  %z = load.f64 %p[+16] ro
  %q = fmul.f64 %x, %y
  %r = fadd.f64 %q, %z
  %s1 = fadd.f64 %s, %r
''', [('s', 'f64', '0', '%s1')], '%s'))
kernel('triangle', 'a n', 'i64', '''  jmp b1
b1:
  %i = phi.i64 [b0 0] [b5 %in]
  %s = phi.i64 [b0 0] [b5 %t]
  %c1 = icmp.lt.i64 %i, %n
  br %c1, b2, b6
b2:
  jmp b3
b3:
  %j = phi.i64 [b2 0] [b4 %jn]
  %t = phi.i64 [b2 %s] [b4 %t1]
  %c2 = icmp.le.i64 %j, %i
  br %c2, b4, b5
b4:
  %r = mul.i64 %i, %n
  %at = add.i64 %r, %j
  %x = load.i32 %a[%at*4] ro
  %t1 = saddt.i64 %t, %x, site 1
  %jn = add.i64 %j, 1
  jmp b3
b5:
  %in = add.i64 %i, 1
  jmp b1
b6:
  ret %s
''')
kernel('find', 'a n t', 'i64', loop('''  %x = load.i32 %a[%i*4] ro
  %q = icmp.eq.i64 %x, %t
  br %q, b4, b5
b4:
  ret %i
b5:
''', result='-1'))
kernel('interleave', 'a b c n', '', loop('''  %x = load.i16 %a[%i*2] ro
  %y = load.i16 %b[%i*2] ro
  %j = shl.i64 %i, 1
  store.i16 %x, %c[%j*2] tag 1
  %k = add.i64 %j, 1
  store.i16 %y, %c[%k*2] tag 1
'''))
kernel('sum_f32', 'a n', 'f32', '''  %w = and.i64 %n, -8
  jmp b1
b1:
  %i = phi.i64 [b0 0] [b2 %in]
''' + ''.join(f'  %s{q} = phi.f32 [b0 0] [b2 %t{q}]\n' for q in range(8)) + '''  %go = icmp.lt.i64 %i, %w
  br %go, b2, b3
b2:
''' + ''.join(f'  %x{q} = load.f32 %a[%i*4+{4 * q}] ro\n  %t{q} = fadd.f32 %s{q}, %x{q}\n' for q in range(8)) + '''  %in = add.i64 %i, 8
  jmp b1
b3:
  %u0 = fadd.f32 %s0, %s1
  %u1 = fadd.f32 %s2, %s3
  %u2 = fadd.f32 %s4, %s5
  %u3 = fadd.f32 %s6, %s7
  %v0 = fadd.f32 %u0, %u1
  %v1 = fadd.f32 %u2, %u3
  %z = fadd.f32 %v0, %v1
  ret %z
''')

if __name__ == '__main__': sys.stdout.write('\n'.join(OUT))
