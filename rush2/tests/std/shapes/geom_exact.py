#!/usr/bin/env python3
"""Compares std/geom.rush with exact arithmetic: random numbers go through a program of the language, its answers come back as
bits, and fractions of python (or f64, where a root or an angle is involved) say how far they are from the truth.

The bounds are in units of 2^-24 of the size of the terms that are added up, so a wrong sign or a lost product cannot hide."""
import math
import random
import struct
import subprocess
import sys
import tempfile
from fractions import Fraction as F

# geom_exact.py [-v] COMMAND...   the command runs a program whose file name is added, for example: build/rush run
command = [a for a in sys.argv[1:] if a != "-v"]

rnd = random.Random(7)
f32 = lambda x: struct.unpack("f", struct.pack("f", x))[0]
bits = lambda x: struct.unpack("I", struct.pack("f", x))[0]
back = lambda b: struct.unpack("f", struct.pack("I", b))[0]
num = lambda x: "f32.from_bits(%d)" % bits(x)


def v(n=3, k=4.0):
    return [f32(rnd.uniform(-k, k)) for _ in range(n)]


def unit(n):
    while True:
        a = [rnd.gauss(0, 1) for _ in range(n)]
        d = math.sqrt(sum(x * x for x in a))
        if d > 0.1:
            return [f32(x / d) for x in a]


T = {2: "Vec2", 3: "Vec3", 4: "Vec4"}
vec = lambda a: "%s(%s)" % (T[len(a)], ", ".join(map(num, a)))
quat = lambda q: "Quat(%s)" % ", ".join(map(num, q))
mat = lambda t, m: "%s(%s)" % (t, ", ".join(map(vec, m)))
dot = lambda a, b: sum(F(x) * F(y) for x, y in zip(a, b))
size = lambda a, b: sum(abs(F(x) * F(y)) for x, y in zip(a, b))
cross = lambda a, b: [F(a[1]) * F(b[2]) - F(a[2]) * F(b[1]), F(a[2]) * F(b[0]) - F(a[0]) * F(b[2]), F(a[0]) * F(b[1]) - F(a[1]) * F(b[0])]
length = lambda a: math.sqrt(sum(float(x) ** 2 for x in a))
mulmv = lambda m, a: [sum(F(m[j][i]) * F(a[j]) for j in range(len(m))) for i in range(len(m[0]))]
mulqq = lambda a, b: [float(a[3]) * b[0] + a[0] * float(b[3]) + float(a[1]) * b[2] - float(a[2]) * b[1],
                      float(a[3]) * b[1] + a[1] * float(b[3]) + float(a[2]) * b[0] - float(a[0]) * b[2],
                      float(a[3]) * b[2] + a[2] * float(b[3]) + float(a[0]) * b[1] - float(a[1]) * b[0],
                      float(a[3]) * b[3] - float(a[0]) * b[0] - float(a[1]) * b[1] - float(a[2]) * b[2]]


def turn(q, a):
    """q a q* with f64"""
    x, y, z, w = map(float, q)
    r = mulqq(mulqq([x, y, z, w], list(map(float, a)) + [0.0]), [-x, -y, -z, w])
    return r[:3]


def axis_q(a, t):
    n = length(a)
    return [float(x) / n * math.sin(t / 2) for x in a] + [math.cos(t / 2)]


def solve(m):
    """The inverse of a matrix given by columns, exactly"""
    n = len(m)
    a = [[F(m[j][i]) for j in range(n)] + [F(int(i == j)) for j in range(n)] for i in range(n)]
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(a[r][c]))
        a[c], a[p] = a[p], a[c]
        a[c] = [x / a[c][c] for x in a[c]]
        for r in range(n):
            if r != c:
                a[r] = [x - a[r][c] * y for x, y in zip(a[r], a[c])]
    return [[a[i][n + j] for i in range(n)] for j in range(n)]


def det3(m):
    return dot(m[0], cross(m[1], m[2]))


cases = []                                              # name, expression that gives a run of f32, exact values, sizes, bound


def case(name, text, want, scale, bound):
    cases.append((name, text, [float(x) for x in want], [float(x) for x in scale], bound))


for i in range(24):
    k = 10.0 ** rnd.uniform(-3, 3)
    a, b, c, t = v(3, k), v(3, k), v(3, 1), f32(rnd.random())
    for n in (2, 3, 4):
        p, q = v(n, k), v(n, k)
        P, Q = vec(p), vec(q)
        case("dot", "[%s.dot(%s)]" % (P, Q), [dot(p, q)], [size(p, q)], 3)
        case("length", "[%s.length()]" % P, [length(p)], [length(p)], 3)
        d = [F(y) - F(x) for x, y in zip(p, q)]
        case("distance", "[%s.distance(%s)]" % (P, Q), [length(d)], [length(d)], 5)
        case("normalize", "parts%d(%s.normalize())" % (n, P), [x / length(p) for x in p], [1] * n, 2)
        case("lerp", "parts%d(%s.lerp(%s, %s))" % (n, P, Q, num(t)), [F(x) + (F(y) - F(x)) * F(t) for x, y in zip(p, q)], [abs(x) + abs(y) for x, y in zip(p, q)], 3)
        u = unit(n)
        case("reflect", "parts%d(%s.reflect(%s))" % (n, P, vec(u)), [F(x) - 2 * dot(p, u) * F(y) for x, y in zip(p, u)], [length(p)] * n, 8)
        pp, qq = list(map(float, p)), list(map(float, q))
        cc = max(-1.0, min(1.0, sum(x * y for x, y in zip(pp, qq)) / length(pp) / length(qq)))
        case("angle_between", "[%s.angle_between(%s)]" % (P, Q), [math.acos(cc)], [1], 8)
        case("any_orthogonal", "[%s.any_orthogonal().dot(%s), %s.any_orthogonal().length()]" % (P, P, P), [0, 1], [length(p), 1], 4)
        case("operators", "parts%d((%s + %s) * %s / %s - %s)" % (n, P, Q, P, Q, Q),
             [(F(x) + F(y)) * F(x) / F(y) - F(y) for x, y in zip(p, q)], [abs((F(x) + F(y)) * F(x) / F(y)) + abs(F(y)) for x, y in zip(p, q)], 4)
    case("cross", "parts3(%s.cross(%s))" % (vec(a), vec(b)), cross(a, b),
         [size([a[1], a[2]], [b[2], b[1]]), size([a[2], a[0]], [b[0], b[2]]), size([a[0], a[1]], [b[1], b[0]])], 2)
    q, r, w = unit(4), unit(4), rnd.uniform(-3, 3)
    n2 = float(dot(q, q))
    case("quat * vec", "parts3(%s * %s)" % (quat(q), vec(a)), turn(q, a), [length(a)] * 3, 10)
    case("quat * quat", "partsq(%s * %s)" % (quat(q), quat(r)), mulqq(q, r), [1] * 4, 5)
    m = [turn(q, e) for e in ([1, 0, 0], [0, 1, 0], [0, 0, 1])]
    case("to_mat3", "partsm(%s.to_mat3())" % quat(q), sum(m, []), [1] * 9, 6)
    case("from_axis_angle", "partsq(Quat.from_axis_angle(%s, %s))" % (vec(a), num(w)), axis_q(a, f32(w)), [1] * 4, 4)
    y, p, o = (f32(rnd.uniform(-3, 3)) for _ in range(3))
    e = mulqq(mulqq(axis_q([0, 1, 0], y), axis_q([1, 0, 0], p)), axis_q([0, 0, 1], o))
    case("from_euler", "partsq(Quat.from_euler(yaw: %s, pitch: %s, roll: %s))" % (num(y), num(p), num(o)), e, [1] * 4, 8)
    case("from_rotation_arc", "parts3(Quat.from_rotation_arc(%s, %s) * %s.normalize())" % (vec(a), vec(b), vec(a)), [x / length(b) for x in b], [1] * 3, 12)
    s = sum(x * z for x, z in zip(q, r))
    r2 = r if s >= 0 else [-x for x in r]
    an = math.acos(min(1.0, abs(s)))
    sl = [(math.sin((1 - t) * an) * x + math.sin(t * an) * z) / math.sin(an) for x, z in zip(q, r2)]
    case("slerp", "partsq(%s.slerp(%s, %s))" % (quat(q), quat(r), num(t)), [x / length(sl) for x in sl], [1] * 4, 10)
    ax = [math.copysign(1, q[3]) * x / length(q[:3]) for x in q[:3]]
    case("to_axis_angle", "axis_angle(%s)" % quat(q), ax + [2 * math.atan2(length(q[:3]), abs(q[3]))], [1 / length(q[:3])] * 3 + [1], 5)

    m = [v(3, 2) for _ in range(3)]
    if abs(det3(m)) > 0.5:
        inv = solve(m)
        big = max(abs(float(x)) for c1 in inv for x in c1)
        cond = 1 + big * max(length(c1) for c1 in m)
        case("Mat3.inverse", "partsm(%s.inverse().unwrap())" % mat("Mat3", m), sum(inv, []), [big] * 9, 8 * cond)
        case("Mat3.determinant", "[%s.determinant()]" % mat("Mat3", m), [det3(m)], [length(m[0]) * length(m[1]) * length(m[2])], 4)
        A = mat("Affine3", m + [c])
        case("Affine3.transform_point", "parts3(%s.transform_point(%s))" % (A, vec(a)), [x + F(z) for x, z in zip(mulmv(m, a), c)],
             [sum(abs(m[j][i] * a[j]) for j in range(3)) + abs(c[i]) for i in range(3)], 4)
        case("Affine3.inverse", "parts3(%s.inverse().unwrap().transform_point(%s))" % (A, vec(a)), mulmv(inv, [F(x) - F(z) for x, z in zip(a, c)]),
             [big * (length(a) + length(c)) * 2] * 3, 12 * cond)
        nn = mulmv([[inv[j][i] for j in range(3)] for i in range(3)], a)
        nc = [cross(m[1], m[2]), cross(m[2], m[0]), cross(m[0], m[1])]
        case("Affine3.transform_normal", "parts3(%s.transform_normal(%s))" % (A, vec(a)), [float(x) / length(nn) for x in nn], [1] * 3,
             8 * sum(length(x) for x in m) ** 2 * length(a) / length(mulmv(nc, a)))
        m2 = [v(3, 2) for _ in range(3)]
        case("Mat3 * Mat3", "partsm(%s * %s)" % (mat("Mat3", m), mat("Mat3", m2)), sum((mulmv(m, x) for x in m2), []), [12] * 9, 4)
        case("Affine3 * Affine3", "parts3((%s * %s).transform_point(%s))" % (A, mat("Affine3", m2 + [a]), vec(c)),
             [x + F(z) for x, z in zip(mulmv(m, [x + F(z) for x, z in zip(mulmv(m2, c), a)]), c)], [40 + 6 * k] * 3, 6)
        sc = [f32(rnd.uniform(0.2, 3) * rnd.choice((-1, 1))) for _ in range(3)]
        trs = [[f32(x * k2) for x in turn(q, e2)] for k2, e2 in zip(sc, ([1, 0, 0], [0, 1, 0], [0, 0, 1]))]
        case("Affine3.from_trs", "partsm3(Affine3.from_trs(%s, %s, %s))" % (vec(c), quat(q), vec(sc)), sum(trs, []) + c, [3] * 12, 8)
        case("Affine3.decompose", "again(%s)" % mat("Affine3", trs + [c]), sum(trs, []) + c, [3] * 12, 12)
    m = [v(4, 2) for _ in range(4)]
    inv = solve(m)
    big = max(abs(float(x)) for c1 in inv for x in c1)
    if big < 20:
        case("Mat4.inverse", "partsm4(%s.inverse().unwrap())" % mat("Mat4", m), sum(inv, []), [big] * 16, 30 * (1 + big))
    case("Mat4 * Vec4", "parts4(%s * %s)" % (mat("Mat4", m), vec(m[1])), mulmv(m, m[1]), [16] * 4, 3)
    # boxes and rays: entry and exit are quotients of exact differences
    lo = v(3, 2)
    hi = [f32(x + rnd.uniform(0.1, 3)) for x in lo]
    og, to = v(3, 6), [rnd.uniform(x, z) for x, z in zip(lo, hi)]
    di = [f32(x - z) for x, z in zip(to, og)]
    ts = [sorted(((F(l) - F(p1)) / F(d1), (F(h) - F(p1)) / F(d1))) for l, h, p1, d1 in zip(lo, hi, og, di)]
    n1, f1 = max([F(0)] + [x[0] for x in ts]), min(x[1] for x in ts)
    if f1 - n1 > 0.001:
        case("Aabb.intersect_ray", "pair(Aabb(%s, %s).intersect_ray(Ray(%s, %s)).unwrap())" % (vec(lo), vec(hi), vec(og), vec(di)), [n1, f1], [float(n1) + 0.01, float(f1) + 0.01], 6)

for d in list(range(-720, 721, 7)) + [90, 180, 360, 45, 30, 60] + [rnd.uniform(-1000, 1000) for _ in range(60)]:
    d = f32(d)
    case("radians", "[geom.radians(%s)]" % num(d), [F(d) * F(31415926535897932384626433832795, 18 * 10 ** 32)], [abs(F(d) * F(314159, 18000000))], 1.0001)

prog = """fn parts2(v: Vec2) -> List<f32> { [v.x, v.y] }
fn parts3(v: Vec3) -> List<f32> { [v.x, v.y, v.z] }
fn parts4(v: Vec4) -> List<f32> { [v.x, v.y, v.z, v.w] }
fn partsq(v: Quat) -> List<f32> { [v.x, v.y, v.z, v.w] }
fn partsm(m: Mat3) -> List<f32> { [m.x.x, m.x.y, m.x.z, m.y.x, m.y.y, m.y.z, m.z.x, m.z.y, m.z.z] }
fn partsm3(m: Affine3) -> List<f32> { [m.x.x, m.x.y, m.x.z, m.y.x, m.y.y, m.y.z, m.z.x, m.z.y, m.z.z, m.t.x, m.t.y, m.t.z] }
fn partsm4(m: Mat4) -> List<f32> { [m.x, m.y, m.z, m.w].flat_map(|c| parts4(c)).collect() }
fn axis_angle(q: Quat) -> List<f32> { let (v, a) = q.to_axis_angle(); [v.x, v.y, v.z, a] }
fn again(m: Affine3) -> List<f32> { let (at, turn, scale) = m.decompose(); partsm3(Affine3.from_trs(at, turn, scale)) }
fn pair(p: (f32, f32)) -> List<f32> { [p.0, p.1] }
fn show(xs: List<f32>) { print(xs.map(|x| u32.from_bits(x).to_string()).join(" ")) }
"""
prog += "".join("show(%s)\n" % c[1] for c in cases)
with tempfile.NamedTemporaryFile("w", suffix=".rush") as file:
    file.write(prog)
    file.flush()
    done = subprocess.run(command + [file.name], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=100)
lines = [x for x in done.stdout.split("\n") if x and x[0] in "0123456789"]
if len(lines) != len(cases):
    print("geom: %d of %d results: %s" % (len(lines), len(cases), (done.stderr + done.stdout)[-600:]))
    sys.exit(1)
worst, failed = {}, 0
for (name, text, want, scale, bound), line in zip(cases, lines):
    got = [back(int(x)) for x in line.split()]
    assert len(got) == len(want), (name, got, want)
    err = max((abs(g - w) / max(s, 1e-30) for g, w, s in zip(got, want, scale)), default=0) * 2 ** 24
    if not err <= bound:
        failed += 1
        if failed < 9:
            print("%s: %s = %r, exact %r: %.1f units, allowed %.1f" % (name, text[:160], got, want, err, bound))
    worst[name] = max(worst.get(name, 0), err / bound)
if "-v" in sys.argv:
    for k, x in sorted(worst.items(), key=lambda p: -p[1]):
        print("%-28s %.2f of the bound" % (k, x))
print("geom: %d results of %d functions against exact arithmetic, %d wrong" % (len(cases), len(worst), failed))
sys.exit(failed > 0)
