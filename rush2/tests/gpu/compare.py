#!/usr/bin/env python3
"""Measures kernels against text written by hand.   usage: compare.py FOLDER, after tests/gpu.sh and tests/gpu/build.sh FOLDER compare"""
import os, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build import Kernel

HEAD = '''#include <metal_stdlib>
using namespace metal;
#pragma METAL fp math_mode(fast)
#pragma METAL fp contract(fast)
struct Env { device atomic_ulong *trap; uint3 from; uint nx, ny, nz; %s };
kernel void k_%s(constant Env &e [[buffer(0)]], uint3 g [[thread_position_in_grid]]) { g += uint3(e.from); %s }
'''.replace('uint3 from; uint nx', 'packed_uint3 from; uint nx')


def matmul(k):
    a, b, c = (k.buf(x, 'f32', 1 << 20) for x in 'abc'); P, M = k.num(1024), k.num(1024); s = k.var(0.0, 'f32')
    with k.loop(0, P) as i: s.set(k.fma(a[k.y * P + i], b[i * M + k.x], s.get()))
    c[k.y * M + k.x] = s.get()


def mandelbrot(k):
    o = k.buf('o', 'i32', 1 << 22); w, n = k.num(2048), k.num(256)
    cx, cy = k.x.f32() * (3.0 / 2048) - 2.25, k.y.f32() * (3.0 / 2048) - 1.5
    x, y, i = k.var(0.0, 'f32'), k.var(0.0, 'f32'), k.var(0)
    with k.forever():
        with k.when(i.get() >= n): k.brk()
        a, b = x.get(), y.get(); aa, bb = a * a, b * b
        with k.when(((aa + bb) <= 4.0).eq(0)): k.brk()
        y.set((a + a) * b + cy); x.set(aa - bb + cx); i.set(i.get() + 1)
    o[k.y * w + k.x] = i.get()


def stencil(k):
    a, b = k.buf('a', 'f32', 1 << 24), k.buf('b', 'f32', 1 << 24); w = k.num(4096); i = (k.y + 1) * w + k.x + 1
    b[i] = (a[i - 1] + a[i + 1] + a[i - w] + a[i + w]) * 0.25 - a[i]


def sum(k):
    a, o = k.buf('a', 'f32', 1 << 25), k.buf('o', 'f32', 1 << 15); n = k.num(1024); s = k.var(0.0, 'f32')
    with k.loop(0, n) as i: s.set(s.get() + a[k.x * n + i])
    o[k.x] = s.get()


def add(k):
    a, b, o = (k.buf(x, 'f32', 1 << 25) for x in 'abo'); o[k.x] = a[k.x] + b[k.x]


HAND = {
    matmul: ('device const float *a; long na; device const float *b; long nb; device float *c; long nc; long p, m;',
             'uint n = uint(e.p), m = uint(e.m); float s = 0; device const float *a = e.a + g.y * n, *b = e.b + g.x; for (uint i = 0; i < n; i++) s += a[i] * b[i * m]; e.c[g.y * m + g.x] = s;'),
    mandelbrot: ('device int *o; long no; long w, n;',
                 'float2 c = float2(g.xy) * (3.0f / 2048) - float2(2.25f, 1.5f), z = 0; int i = 0, n = int(e.n); while (i < n && dot(z, z) <= 4) { z = float2(z.x * z.x - z.y * z.y, 2 * z.x * z.y) + c; i++; } e.o[g.y * uint(e.w) + g.x] = i;'),
    stencil: ('device const float *a; long na; device float *b; long nb; long w;',
              'uint w = uint(e.w), i = (g.y + 1) * w + g.x + 1; e.b[i] = (e.a[i - 1] + e.a[i + 1] + e.a[i - w] + e.a[i + w]) * 0.25f - e.a[i];'),
    sum: ('device const float *a; long na; device float *o; long no; long n;', 'uint n = uint(e.n); float s = 0; device const float *a = e.a + g.x * n; for (uint i = 0; i < n; i++) s += a[i]; e.o[g.x] = s;'),
    add: ('device const float *a; long na; device const float *b; long nb; device float *o; long no;', 'e.o[g.x] = e.a[g.x] + e.b[g.x];'),
}
folder = sys.argv[1]
for f, (fields, body) in HAND.items():
    name = f.__name__; k = Kernel(name, 4); f(k)
    path = os.path.join(folder, name)
    open(path + '.rir', 'w').write(k.text())
    open(path + '.hand.metal', 'w').write(HEAD % (fields, name, body))
    for level in '210':
        # The buffers are too large for the test tool to fill, and only the text is wanted: small ones do
        small = '\n'.join(' '.join(w[:4] + ['4', 'zero']) if (w := line.split())[:2] == [';', 'buf'] else line for line in k.text().split('\n'))
        open(path + '.small', 'w').write(small)
        text = subprocess.run([os.path.join(folder, 'tool_gputest'), 'pl' + level, path + '.small'], capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout
        end = text.rfind('\n}')
        if '#include' in text: open(f'{path}.{level}.metal', 'w').write(text[text.index('#include'):end + 2] + '\n')
sys.exit(subprocess.run([os.path.join(folder, 'compare'), folder], stdin=subprocess.DEVNULL).returncode)
