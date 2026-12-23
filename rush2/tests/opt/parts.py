"""Writes tests/rir/parts_index*.rir: index k * i + e for i below n / d, against a length of (n + more) / d2 * k2. The rule of opt_facts.r (ft_parts)
may take a check away only where it holds for every n; the lengths that are too short stand beside those that fit."""
import pathlib

OUT = pathlib.Path(__file__).resolve().parent.parent / "rir"
NS = (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 24)
SHAPES = [(k, e, d, more, d2, k2) for d in (3, 4) for k in (3, 4) for e in (0, k - 1, k) for more, d2, k2 in
          ((2, d, 4), (0, d, 4), (0, d, 3), (-1, d, 4), (0, d + 1, 4), (0, 1, 1))]


def run(shape, n):
    k, e, d, more, d2, k2 = shape
    size = int((n + more) / d2) * k2             # sdiv rounds towards 0
    s = 0
    for i in range(n // d):
        if not 0 <= k * i + e < size:
            return None
        s = s * 31 + k * i + e
    return s


def function(name, shape):
    k, e, d, more, d2, k2 = shape
    return f"""func @{name}(i64) -> (i64) noinline {{
b0:
  %1 = param.i64 0
  %30 = icmp.ugt.i64 %1, 1000
  br %30, b5, b1
b1:
  %2 = sdiv.i64 %1, {d}
  %20 = add.i64 %1, {more}
  %21 = sdiv.i64 %20, {d2}
  %22 = mul.i64 %21, {k2}
  jmp b2
b2:
  %4 = phi.i64 [b1 0] [b3 %5]
  %6 = phi.i64 [b1 0] [b3 %7]
  %13 = icmp.lt.i64 %4, %2
  br %13, b3, b4
b3:
  %8 = mul.i64 %4, {k}
  %9 = add.i64 %8, {e}
  chkidx %9, %22, site 3
  %12 = mul.i64 %6, 31
  %7 = add.i64 %12, %9
  %5 = add.i64 %4, 1
  jmp b2
b4:
  ret %6
b5:
  ret -1
}}
"""


def main(calls):
    t = "func @main() -> (i64) {\nb0:\n"
    for j, (f, n) in enumerate(calls):
        t += f"  %{j + 1} = call.i64 @{f}({n})\n  callx @rt_test_print(%{j + 1})\n"
    return t + "  ret 0\n}\n"


good, bad = [], []
for j, s in enumerate(SHAPES):
    for n in NS:
        (good if run(s, n) is not None else bad).append((j, n))
signed = lambda v: (v + 2**63) % 2**64 - 2**63
(OUT / "parts_index.rir").write_text("; made by tests/opt/parts.py: all of these stay inside\n" + "".join(f"; out: {signed(run(SHAPES[j], n))}\n" for j, n in good) + "; expect: 0\n"
                                     + "".join(function(f"f{j}", s) for j, s in enumerate(SHAPES)) + main([(f"f{j}", n) for j, n in good]))
firsts = {}
for j, n in bad:
    firsts.setdefault(j, n)
for j, n in list(firsts.items())[::4]:
    (OUT / f"parts_index_{j}.rir").write_text(f"; made by tests/opt/parts.py: {SHAPES[j]} is too short for n = {n}\n; out: 0\n; trap: 3\n" + function("f", SHAPES[j]) + main([("f", 0), ("f", n)]))
fit = [j for j, s in enumerate(SHAPES) if all(run(s, n) is not None for n in range(0, 200))]
print(len(good), "calls,", len(firsts), "shapes that fail,", len(fit), "that always fit:", *fit)

# Places in a table: at = x & (cap + m) in a loop, index at + at + e, length cap * k2 + r. cap may be 0, and need not be a power of two
TABLES = [(m, e, k2, r, low) for low in (1, 0) for m in (-1, 0, -2) for e in (0, 1, 2) for k2, r in ((2, 0), (3, 0), (1, 0), (2, -1), (4, 0))]
CAPS = (0, 1, 2, 3, 4, 8, 13, 16)


def run_table(shape, cap):
    m, e, k2, r, low = shape
    if cap < low:
        return -1
    size = cap * k2 + r
    at, s = 0, 0
    for i in range(20):
        at = signed((at + i * 5 + 1) & (cap + m))
        if not 0 <= at + at + e < size:
            return None
        s = s * 31 + at + at + e
    return s


def table(name, shape):
    m, e, k2, r, low = shape
    size = "  %20 = saddt.i64 %1, %1, site 1" if k2 == 2 else f"  %20 = smult.i64 %1, {k2}, site 1"
    return f"""func @{name}(i64) -> (i64) noinline {{
b0:
  %1 = param.i64 0
  %30 = icmp.lt.i64 %1, {low}
  br %30, b5, b1
b1:
{size}
  %22 = add.i64 %20, {r}
  %21 = add.i64 %1, {m}
  jmp b2
b2:
  %3 = phi.i64 [b1 0] [b2 %10]
  %4 = phi.i64 [b1 0] [b2 %5]
  %6 = phi.i64 [b1 0] [b2 %7]
  %14 = mul.i64 %4, 5
  %15 = add.i64 %3, %14
  %16 = add.i64 %15, 1
  %10 = and.i64 %16, %21
  %8 = saddt.i64 %10, %10, site 2
  %9 = add.i64 %8, {e}
  chkidx %9, %22, site 3
  %12 = mul.i64 %6, 31
  %7 = add.i64 %12, %9
  %5 = add.i64 %4, 1
  %13 = icmp.lt.i64 %5, 20
  br %13, b2, b4
b4:
  ret %7
b5:
  ret -1
}}
"""


good, bad = [], {}
for j, s in enumerate(TABLES):
    for n in CAPS:
        if run_table(s, n) is not None:
            good.append((j, n))
        elif n and n * s[2] + s[3] >= 0:         # with a mask of -1 the sum at + at may leave the numbers, which is site 2
            bad.setdefault(j, n)
(OUT / "parts_table.rir").write_text("; made by tests/opt/parts.py: places in tables, all inside\n" + "".join(f"; out: {signed(run_table(TABLES[j], n))}\n" for j, n in good) + "; expect: 0\n"
                                     + "".join(table(f"f{j}", s) for j, s in enumerate(TABLES)) + main([(f"f{j}", n) for j, n in good]))
for j, n in list(bad.items())[::7]:
    (OUT / f"parts_table_{j}.rir").write_text(f"; made by tests/opt/parts.py: {TABLES[j]} leaves the table for cap = {n}\n; trap: 3\n" + table("f", TABLES[j]) + main([("f", n)]))
print(len(good), "calls,", len(bad), "tables that fail, always inside:", *[j for j, s in enumerate(TABLES) if all(run_table(s, n) is not None for n in range(70))])
