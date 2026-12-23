#!/usr/bin/env python3
"""Random loops that add to 32 lanes in memory (compiler/vec_lanes.r), as RIR: the interpreter runs each one as it is, the tool runs it optimised.
usage: rings.py COUNT [SEED] [--tool 'COMMAND'] [--write DIR]   --write only makes the programs, for `rirc corpus`. Prints how many loops became vectors. Exit code 1 when a result differs, when a loop that must
stay as it is became vectors, or when fewer than a third of the others did."""
import os, random, struct, subprocess, sys
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SIZE = {'f32': 4, 'f64': 8}
ODD = ['skew', 'mask', 'peek', 'escape']        # a counter that starts askew, 16 lanes, another load of the lanes, an address that others know


def program(r, odd):
    ty = r.choice(['f32', 'f64']); size = SIZE[ty]; w = 8 * size
    form = r.choice(['fadd', 'fadd2', 'fsub', 'fmul', 'fma', 'fnma'])
    guard = r.choice([None, None, 'less', 'index'])
    checks = r.random() < 0.4
    parts = r.random() < 0.4                    # a loop over parts of 64 rounds around it, as sums of many blocks have it
    also = r.random() < 0.3                     # a sum of integers beside it
    n = r.choice([r.randrange(0, 70), r.randrange(0, 700), 32 * r.randrange(1, 9)])
    start = r.choice([0, 0, 32, 64]) if odd != 'skew' else r.randrange(1, 32)
    mask = 31 if odd != 'mask' else 15
    bits = lambda x: struct.unpack('<I' if ty == 'f32' else '<Q', struct.pack('<f' if ty == 'f32' else '<d', x))[0]
    def number():
        if r.random() < 0.02: return r.choice([float('inf'), -0.0, 0.0, 1e-40 if ty == 'f32' else 5e-324])
        return r.uniform(-1.5, 1.5) if form == 'fmul' else r.uniform(-1, 1) * 10 ** r.randrange(-6, 7)
    a, b = ([number() for _ in range(max(n, 1))] for _ in range(2))
    data = lambda l: b''.join(struct.pack('<f' if ty == 'f32' else '<d', x) for x in l).hex()
    o = [f'data @a align 16 x"{data(a)}"', f'data @b align 16 x"{data(b)}"']
    o += ['data @known align 8 rw zero 8', f'data @many align 8 rw x"{struct.pack("<q", n).hex()}"']
    o += ['func @sum(i64, i64, i64, i64) -> (i64) noinline {', 'b0:', '  %0 = param.i64 0', '  %1 = param.i64 1', '  %2 = param.i64 2', '  %3 = param.i64 3',
          f'  %4 = slot.i64 {32 * size} align 16', f'  %5 = const.{ty} {bits(1.0 if form == "fmul" else -0.0)}']
    o += [f'  store.{ty} %5, %4[+{i * size}]' for i in range(32)]
    if odd == 'escape': o += ['  %7 = addr.i64 @known', '  store.i64 %4, %7[+0]']
    if parts: o += ['  %6 = icmp.lt.i64 0, %2', '  br %6, b20, b9', 'b20:', '  %60 = phi.i64 [b0 0] [b5 %40]', '  %61 = phi.i64 [b0 0] [b5 %42]', '  %62 = sub.i64 %2, %60',
                    '  %63 = smin.i64 %62, 64', '  %64 = add.i64 %60, %63', '  jmp b1', 'b1:', '  %10 = phi.i64 [b20 %60] [b4 %40]', '  %11 = phi.i64 [b20 %3] [b4 %41]', '  %12 = phi.i64 [b20 %61] [b4 %42]']
    else: o += ['  %6 = icmp.lt.i64 0, %2', '  br %6, b1, b9', 'b1:', '  %10 = phi.i64 [b0 0] [b4 %40]', '  %11 = phi.i64 [b0 %3] [b4 %41]', '  %12 = phi.i64 [b0 0] [b4 %42]']
    if checks: o += ['  chkidx %10, %2, site 3']
    o += [f'  %13 = load.{ty} %0[%10*{size}+0] ro', f'  %14 = load.{ty} %1[%10*{size}+0] ro', f'  %15 = and.i64 %11, {mask}']
    if guard == 'less': o += [f'  %16 = fcmp.lt.{ty} %13, %14', '  br %16, b2, b4']
    elif guard == 'index': o += ['  %16 = icmp.gt.i64 %10, 5', '  br %16, b2, b4']
    else: o += ['  jmp b2']
    o += ['b2:']
    if form == 'fadd2': o += [f'  %17 = fsub.{ty} %13, %14', f'  %18 = fmul.{ty} %17, %13']
    o += [f'  %20 = load.{ty} %4[%15*{size}+0]']
    o += ['  ' + {'fadd': f'%21 = fadd.{ty} ' + ', '.join(r.sample(['%20', '%13'], 2)), 'fadd2': f'%21 = fadd.{ty} %20, %18', 'fsub': f'%21 = fsub.{ty} %20, %13',
                  'fmul': f'%21 = fmul.{ty} %13, %20', 'fma': f'%21 = fma.{ty} %13, %14, %20', 'fnma': f'%21 = fnma.{ty} %13, %14, %20'}[form]]
    o += [f'  store.{ty} %21, %4[%15*{size}+0]', '  jmp b4', 'b4:']
    if odd == 'peek': o += [f'  %30 = load.{ty} %4[+{size * r.randrange(32)}]', f'  %31 = bits.{"i32" if w == 32 else "i64"}.{ty} %30'] + (['  %32 = zext.i64 %31'] if w == 32 else [])
    o += [f'  %42 = add.i64 %12, {("%32" if w == 32 else "%31") if odd == "peek" else "%10" if also else "0"}', '  %40 = add.i64 %10, 1', '  %41 = add.i64 %11, 1', '  %43 = icmp.lt.i64 %40, ' + ('%64' if parts else '%2'), '  br %43, b1, ' + ('b5' if parts else 'b9')]
    if parts: o += ['b5:', '  %65 = icmp.lt.i64 %40, %2', '  br %65, b20, b9']
    o += ['b9:', f'  %50 = phi.i64 [b0 0] [{"b5" if parts else "b4"} %42]', '  jmp b10', 'b10:', '  %51 = phi.i64 [b9 0] [b10 %56]', '  %52 = phi.i64 [b9 %50] [b10 %55]',
          f'  %53 = load.{"u32" if w == 32 else "i64"} %4[%51*{size}+0]', '  %57 = mul.i64 %52, 1000003', '  %55 = add.i64 %57, %53', '  %56 = add.i64 %51, 1',
          '  %58 = icmp.lt.i64 %56, 32', '  br %58, b10, b11', 'b11:', '  ret %55', '}']
    o += ['func @main() -> (i64) {', 'b0:', '  %0 = addr.i64 @a', '  %1 = addr.i64 @b', '  %3 = addr.i64 @many', '  %4 = load.i64 %3[+0]', f'  %2 = call.i64 @sum(%0, %1, %4, {start})', '  ret %2', '}']
    return '\n'.join(o) + '\n', f'{ty} {form} {guard or "plain"}{" parts" if parts else ""}'


def total(r, odd):
    """An exact total of integers: lo, hi and the carry. The numbers are small, or so large that lanes overflow"""
    n = r.choice([r.randrange(0, 70), r.randrange(0, 700), 32 * r.randrange(1, 9)])
    kind = r.choice(['small', 'small', 'large', 'same', 'edge', 'u8', 'i32', 'late'])
    top = (1 << 63) - 1
    one = {'small': lambda i: r.randrange(-1000, 1000), 'large': lambda i: r.randrange(-top - 1, top + 1), 'same': lambda i: top, 'edge': lambda i: r.choice([top, -top - 1, 0, -1, 1]),
           'u8': lambda i: r.randrange(256), 'i32': lambda i: r.randrange(-1 << 31, 1 << 31), 'late': lambda i: 1 if i + 20 < n else top}[kind]
    fmt, size, code = {'u8': ('u8.i64', 1, '<B'), 'i32': ('i32.i64', 4, '<i')}.get(kind, ('i64', 8, '<q'))
    a = [one(i) for i in range(max(n, 1))]
    lo, hi = r.choice([(0, 0), (r.randrange(-top, top), r.randrange(-5, 5))])
    both = r.random() < 0.3                     # the total of the products with 3 beside it
    order = r.choice(['ult %21, %13', 'ugt %13, %21'])
    o = [f'data @a align 16 x"{b"".join(struct.pack(code, x) for x in a).hex()}"', f'data @many align 8 rw x"{struct.pack("<q", n).hex()}"']
    o += ['func @sum(i64, i64) -> (i64) noinline {', 'b0:', '  %0 = param.i64 0', '  %2 = param.i64 1', '  %6 = icmp.lt.i64 0, %2', '  br %6, b1, b9', 'b1:',
          '  %10 = phi.i64 [b0 0] [b1 %40]', f'  %11 = phi.i64 [b0 {lo}] [b1 %21]', f'  %12 = phi.i64 [b0 {hi}] [b1 %25]']
    if both: o += ['  %14 = phi.i64 [b0 0] [b1 %31]', '  %15 = phi.i64 [b0 0] [b1 %35]']
    o += [f'  %13 = load.{fmt} %0[%10*{size}+0]' + (' ro' if r.random() < 0.5 else '')]
    o += ['  %21 = add.i64 ' + ', '.join(r.sample(['%11', '%13'], 2)), '  %22 = sar.i64 %13, 63', f'  %23 = icmp.{order.split()[0]}.i64 {order[4:]}', '  %24 = zext.i64 %23']
    o += r.choice([['  %26 = add.i64 %12, %22', '  %25 = add.i64 %26, %24'], ['  %26 = add.i64 %22, %24', '  %25 = add.i64 %12, %26']])
    if both: o += ['  %30 = and.i64 %13, 1048575', '  %31 = add.i64 %14, %30', '  %32 = sar.i64 %30, 63', '  %33 = icmp.ult.i64 %31, %30', '  %34 = zext.i64 %33', '  %36 = add.i64 %15, %32', '  %35 = add.i64 %36, %34']
    o += ['  %40 = add.i64 %10, 1', '  %43 = icmp.lt.i64 %40, %2', '  br %43, b1, b9', 'b9:', f'  %50 = phi.i64 [b0 {lo}] [b1 %21]', f'  %51 = phi.i64 [b0 {hi}] [b1 %25]',
          '  %52 = phi.i64 [b0 0] ' + ('[b1 %31]' if both else '[b1 0]'), '  %53 = mul.i64 %50, 1000003', '  %54 = add.i64 %53, %51', '  %55 = mul.i64 %54, 1000003', '  %56 = add.i64 %55, %52', '  ret %56', '}']
    o += ['func @main() -> (i64) {', 'b0:', '  %0 = addr.i64 @a', '  %3 = addr.i64 @many', '  %4 = load.i64 %3[+0]', '  %2 = call.i64 @sum(%0, %4)', '  ret %2', '}']
    return '\n'.join(o) + '\n', f'total {kind}'


def any_program(r):
    if r.random() < 0.3: return total(r, None) + (None,)
    odd = r.choice(ODD) if r.random() < 0.25 else None
    return program(r, odd) + (odd,)


def run(command): return subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60).stdout.decode(errors='replace')


def main(argv):
    tool = [os.path.join(ROOT, 'build/opt')]
    if '--tool' in argv: i = argv.index('--tool'); tool = argv[i + 1].split(); del argv[i:i + 2]
    if '--write' in argv:
        i = argv.index('--write'); to = argv[i + 1]; os.makedirs(to, exist_ok=True)
        for s in range(int(argv[1]), int(argv[1]) + int(argv[0])):
            r = random.Random(s); text, kind, odd = any_program(r); open(os.path.join(to, f'{s}.rir'), 'w').write(text)
        return 0
    count = int(argv[0]); seed = int(argv[1]) if len(argv) > 1 else 1
    os.makedirs(os.path.join(ROOT, 'build/rings'), exist_ok=True)
    bad = became = could = 0
    for s in range(seed, seed + count):
        r = random.Random(s); text, kind, odd = any_program(r); path = os.path.join(ROOT, f'build/rings/{s}.rir'); open(path, 'w').write(text)
        want = run([os.path.join(ROOT, 'build/interp'), 'run', path, '--strict']); got = run(tool + ['run', path])
        sum_ = run(tool + ['print', path]).split('func @sum')[-1].split('\n}')[0]
        # Registers that go round: a vector phi can only come from the lanes here
        vector = 'phi.v' in sum_
        if odd is None: could += 1; became += vector
        if '-v' in sys.argv and odd is None: print('vector' if vector else 'scalar', kind)
        wrong = 'results differ' if got != want or not want.startswith('= ') else 'must stay as it is' if odd and vector else None
        if wrong: bad += 1; print(f'{path}: {wrong} ({odd})', want.strip()[:90], '|', got.strip()[:90])
        else: os.remove(path)
    print(f'rings: {count} loops, {bad} wrong, {became} of {could} became vectors')
    return 1 if bad or became * 3 < could else 0


if __name__ == '__main__': sys.exit(main(sys.argv[1:]))
