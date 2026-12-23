# Computes the pictures of image.rush again, from the definitions, with 64 bits and as slowly as they are written down, and compares.
# python3 image.py OUTPUT: every number may be one step away (rounding), but at most one of a thousand.
import math, sys
from math import floor

def lin(c): u = c / 255; return u / 12.92 if u <= .04045 else ((u + .055) / 1.055) ** 2.4
def code(l): l = min(max(l, 0), 1); return floor(255 * (l * 12.92 if l <= .0031308 else 1.055 * l ** (1 / 2.4) - .055) + .5)
def byte(v): return min(max(floor(v + .5), 0), 255)
def light(p): return (lin(p[0]), lin(p[1]), lin(p[2]), p[3] / 255)
def cov(p): r, g, b, a = light(p); return (r * a, g * a, b * a, a)
def uncov(c): return (0, 0, 0, 0) if c[3] <= 0 else (code(c[0] / c[3]), code(c[1] / c[3]), code(c[2] / c[3]), byte(c[3] * 255))
def lum(c): return .2126 * c[0] + .7152 * c[1] + .0722 * c[2]
def mix(ws, cs): return tuple(sum(w * c[i] for w, c in zip(ws, cs)) for i in range(4))
def turn(m): return [list(r) for r in zip(*m)]

def noise(w, h, s, clear):
    img = []
    for y in range(h):
        row = []
        for x in range(w):
            v = [0, 0, 0, 255]
            for k in range(4 if clear else 3): s = s * 16807 % 2147483647; v[k] = s >> 8 & 255
            row.append(tuple(v))
        img.append(row)
    return img

def cubic(t):                                       # the kernel of Keys with a = -1/2, by distance
    t = abs(t)
    return 1.5 * t ** 3 - 2.5 * t ** 2 + 1 if t <= 1 else -.5 * t ** 3 + 2.5 * t ** 2 - 4 * t + 2 if t < 2 else 0

def scale_rows(m, n):
    k = len(m[0]); out = []
    for r in m:
        if n < k: out.append([mix([max(0, min(i + 1, (x + 1) * k / n) - max(i, x * k / n)) * n / k for i in range(k)], r) for x in range(n)])
        else:
            o = []
            for x in range(n):
                c = (x + .5) * k / n - .5; near = range(floor(c) - 1, floor(c) + 3)
                o.append(mix([cubic(c - i) for i in near], [r[min(max(i, 0), k - 1)] for i in near]))
            out.append(o)
    return out

def resize(m, w, h): return [[uncov(c) for c in r] for r in turn(scale_rows(turn(scale_rows([[cov(p) for p in r] for r in m], w)), h))]

def box(dev):                                       # weights with total 1 and variance dev^2 / 3: whole pixels and two equal parts
    v = dev * dev / 3; l = 0
    while sum(i * i for i in range(-l - 1, l + 2)) / (2 * l + 3) <= v: l += 1
    lo, hi = 0, 1
    for _ in range(100):
        a = (lo + hi) / 2; var = (sum(i * i for i in range(-l, l + 1)) + 2 * a * (l + 1) ** 2) / (2 * l + 1 + 2 * a)
        lo, hi = (a, hi) if var < v else (lo, a)
    t = 2 * l + 1 + 2 * a
    return [(a if abs(i) > l else 1) / t for i in range(-l - 1, l + 2)], l + 1

def blur(m, dev):
    ws, l = box(dev)
    def rows(m):
        for _ in range(3): m = [[mix(ws, [r[min(max(x + i, 0), len(r) - 1)] for i in range(-l, l + 1)]) for x in range(len(r))] for r in m]
        return m
    return [[uncov(c) for c in r] for r in turn(rows(turn(rows([[cov(p) for p in r] for r in m]))))]

def sharpen(m, k):
    h, w = len(m), len(m[0]); out = []
    for y in range(h):
        out.append([])
        for x in range(w):
            def around(i): return sum((2 - abs(a)) * (2 - abs(b)) * m[min(max(y + a, 0), h - 1)][min(max(x + b, 0), w - 1)][i] for a in (-1, 0, 1) for b in (-1, 0, 1)) / 16
            p = m[y][x]
            out[y].append(tuple(byte(p[i] + k * (p[i] - around(i))) for i in range(3)) + (p[3],))
    return out

def each(m, f): return [[f(p) for p in r] for r in m]
def adjust(m, e, k, s):
    def f(p):
        c = [.18 * (l * 2 ** e / .18) ** k for l in light(p)[:3]]; g = lum(c)
        return tuple(code(g + (v - g) * s) for v in c) + (p[3],)
    return each(m, f)

def neutral(c):                                     # as Khronos writes it down
    x = min(c); f = x - 6.25 * x * x if x < .08 else .04; c = [v - f for v in c]; p = max(c)
    if p < .8 - .04: return c
    d = 1 - (.8 - .04); n = 1 - d * d / (p + d - (.8 - .04)); c = [v * n / p for v in c]; g = 1 / (.15 * (p - n) + 1)
    return [n * (1 - g) + v * g for v in c]
def agx(c):
    A = ((.842479062253094, .0784335999999992, .0792237451477643), (.0423282422610123, .878468636469772, .0791661274605434), (.0423756549057051, .0784336, .879142973793104))
    B = ((1.19687900512017, -.0980208811401368, -.0990297440797205), (-.0528968517574562, 1.15190312990417, -.0989611768448433), (-.0529716355144438, -.0980434501171241, 1.15107367264116))
    def film(v): x = (min(max(math.log2(max(v, 1e-10)), -12.47393), 4.026069) + 12.47393) / (12.47393 + 4.026069); return 15.5 * x ** 6 - 40.14 * x ** 5 + 31.96 * x ** 4 - 6.868 * x ** 3 + .4298 * x * x + .1191 * x - .00232
    v = [film(sum(a * b for a, b in zip(r, c))) for r in A]
    return [max(0, sum(a * b for a, b in zip(r, v))) ** 2.2 for r in B]
def tonemap(m, e, f): return each(m, lambda p: tuple(code(v) for v in f([3 * l * 2 ** e for l in light(p)[:3]])) + (byte(p[3] * 3),))

def over(p, c, cover):
    a = c[3] * min(max(cover, 0), 1); q = light(p); t = a + q[3] * (1 - a)
    return p if a == 0 else tuple(code((c[i] * a + q[i] * q[3] * (1 - a)) / t) for i in range(3)) + (byte(t * 255),)
def paint(m, c, cover): return [[over(p, c, cover(x, y)) for x, p in enumerate(r)] for y, r in enumerate(m)]
def line(m, ax, ay, bx, by, c, w):
    def cover(x, y): t = min(max(((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2), 0), 1); return w / 2 + .5 - math.hypot(x - ax - t * (bx - ax), y - ay - t * (by - ay))
    return paint(m, c, cover)

A, B, C = noise(37, 23, 7, False), noise(37, 23, 8, True), noise(2, 2, 5, False)
def wanted(name):
    w = name.split(); m = {'a': A, 'b': B, 'c': C}[w[0]]; n = [float(x) for x in w[2:] if x[-1].isdigit()]
    if len(w) == 1: return m
    if w[1] == 'resize': return resize(m, int(n[0]), int(n[1]))
    if w[1] == 'tonemap': return tonemap(m, -.5, {'Neutral': neutral, 'Linear': list, 'Agx': agx}[w[2]])
    if w[1] == 'to_u8': return each(m, lambda p: (code((lum(light(p)) - .1) / .6),) * 3 + (255,))
    if w[1] == 'draw':
        m = line(m, 3, 2, 30, 17, (1, .25, 0, 1), 1); m = line(m, 33, 20, 5, 9, (0, .5, 1, .6), 4); m = line(m, 20, 30, 22, -9, (1, 1, 1, 1), 2)
        m = paint(m, (.2, 1, .2, .5), lambda x, y: 5 - math.hypot(x - 30, y - 5))
        return paint(m, (1, 1, 0, .3), lambda x, y: x < 6 and 15 <= y < 35)
    return {'blur': blur, 'sharpen': sharpen, 'adjust': adjust}[w[1]](m, *n)

lines = open(sys.argv[1]).read().split('\n'); at = pictures = numbers = near = 0
while lines[at]:
    if lines[at].startswith('diff'):
        d = [abs(p[i] - q[i]) for r, s in zip(A, B) for p, q in zip(r, s) for i in range(4)]
        want = f'diff {max(d)} {sum(d) / len(d):.9f} {10 * math.log10(65025 * len(d) / sum(v * v for v in d)):.9f} {sum(p != q for r, s in zip(A, B) for p, q in zip(r, s))}'
        if lines[at] != want: sys.exit(f'{lines[at]} but {want}')
        at += 1; continue
    name, w, h = lines[at].rsplit(' ', 2); w, h = int(w), int(h)
    got = [tuple(map(int, l.split())) for l in lines[at + 1:at + 1 + w * h]]; want = [p for r in wanted(name) for p in r]; at += 1 + w * h
    if len(got) != len(want): sys.exit(f'{name}: {len(got)} pixels, not {len(want)}')
    for i, (p, q) in enumerate(zip(got, want)):
        for a, b in zip(p, q):
            if abs(a - b) > 1: sys.exit(f'{name}: pixel {i % w}, {i // w} is {p}, not {q}')
            near += a != b; numbers += 1
    pictures += 1
if near * 1000 > numbers: sys.exit(f'{near} of {numbers} numbers are one step away')
print(f'{pictures} pictures, {numbers} numbers, {near} of them one step away')
