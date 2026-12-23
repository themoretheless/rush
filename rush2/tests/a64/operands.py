#!/usr/bin/env python3
"""What the message of a failed check would show: the operands, read from registers or known as numbers.

usage: operands.py [TOOL]     default build/tool_a64; from the root of the repository, writes to build/

Every program fails in one check. `tool_a64 run FILE --operands` prints the site and both operands as the table of
traps describes them. A wrong operand is an error. "unknown" is allowed, but each kind of check has to show both
operands in its plain form, where nothing else is going on."""
import os, random, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

random.seed(11)
TOOL = sys.argv[1] if len(sys.argv) > 1 else 'build/tool_a64'
M32, M64 = (1 << 32) - 1, (1 << 64) - 1

def signed(x, bits):
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x

def fails(op, bits, a, b):
    if op == 'chkidx': return not 0 <= signed(a, 64) < signed(b, 64)
    low, high = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    s, t = signed(a, bits), signed(b, bits)
    u, w = a & ((1 << bits) - 1), b & ((1 << bits) - 1)
    if op == 'saddt': return not low <= s + t <= high
    if op == 'ssubt': return not low <= s - t <= high
    if op == 'smult': return not low <= s * t <= high
    if op == 'uaddt': return u + w > (1 << bits) - 1
    if op == 'usubt': return u < w
    if op == 'umult': return u * w > (1 << bits) - 1
    c = op[4:]
    x, y = (u, w) if c[0] == 'u' else (s, t)
    return not {'eq': x == y, 'ne': x != y, 'lt': x < y, 'le': x <= y, 'gt': x > y, 'ge': x >= y}[c[-2:]]

def number(bits):
    k = random.randrange(5)
    if k == 0: return random.randrange(-20, 20)
    if k == 1: return random.choice([(1 << (bits - 1)) - 1, -(1 << (bits - 1)), -1, 0, 1])
    if k == 2: return signed(random.getrandbits(bits), bits)
    if k == 3: return signed(random.getrandbits(bits // 2 + 4), bits)
    return random.randrange(-5000, 5000)

def program(op, bits, a, b, konst, busy, used, call):
    """a and b come as parameters or as numbers (konst: 1 = b, 2 = a); busy more values live across the check"""
    ty = f'i{bits}'
    t, body, v = [], [], 0
    def ins(x):
        nonlocal v
        body.append(f'  %{v} = {x}')
        v += 1
        return v - 1
    pa = ins(f'param.{ty} 0')
    pb = ins(f'param.{ty} 1')
    if konst == 1: pb = ins(f'const.{ty} {b}')
    if konst == 2: pa = ins(f'const.{ty} {a}')
    addr = ins('addr.i64 @cells') if busy else 0
    many = [ins(f'load.i64 %{addr}[+{8 * i}]') for i in range(busy)]
    if call: ins('call.i64 @other()')
    r = -1
    if op == 'chkidx': body.append(f'  chkidx %{pa}, %{pb}, site 7')
    elif op.startswith('chk.'):
        c = ins(f'icmp.{op[4:]}.{ty} %{pa}, %{pb}')
        body.append(f'  chk %{c}, site 7')
    else: r = ins(f'{op}.{ty} %{pa}, %{pb}, site 7')
    s = ins('const.i64 0')
    for x in many: s = ins(f'add.i64 %{s}, %{x}')
    if r >= 0 and used:
        x = ins(f'sext.i64 %{r}') if bits == 32 else r
        s = ins(f'add.i64 %{s}, %{x}')
    t = [f'data @cells align 8 rw zero 512', 'func @other() -> (i64) noinline {', 'b0:', '  %0 = const.i64 3', '  ret %0', '}',
         f'func @f({ty}, {ty}) -> (i64) noinline {{', 'b0:', *body, f'  ret %{s}', '}',
         'func @main() -> (i64) {', 'b0:', f'  %0 = const.{ty} {a}', f'  %1 = const.{ty} {b}', '  %2 = call.i64 @f(%0, %1)', '  ret %2', '}']
    return '\n'.join(t) + '\n'

def run(case):
    i, (op, bits, a, b, konst, busy, used, call) = case
    name = f'build/operands{i % 8}_{i}.rir'
    with open(name, 'w') as f: f.write(program(op, bits, a, b, konst, busy, used, call))
    p = subprocess.run([TOOL, 'run', name, '--operands'], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    got = p.stdout.split('\n')
    plain = busy == 0 and call == 0
    what = f'{name}: {op}.i{bits} {a}, {b}'
    if got[0] != 'trap site 7': return f'{what}: {p.stdout} {p.stderr}'
    unknown = 0
    for line, want in ((got[1], a), (got[2], b)):
        shown = line.split()[1]
        if shown == 'unknown': unknown += 1
        elif int(shown) != want: return f'{what}: {line} instead of {want}'
    os.remove(name)
    return (op, bits, plain, unknown, max(abs(a), abs(b)) < 1 << 23 or konst == 0)

cases = []
ops = ['chkidx', 'saddt', 'ssubt', 'smult', 'uaddt', 'usubt', 'umult'] + ['chk.' + c for c in 'eq ne lt le gt ge ult ule ugt uge'.split()]
for op in ops:
    for bits in ([64] if op == 'chkidx' else [32, 64]):
        done = 0
        while done < 20:
            a, b = number(bits), number(bits)
            if op == 'chkidx': b = abs(b)
            if not fails(op, bits, a, b): continue
            konst = done % 3
            busy = [0, 0, 5, 30][done % 4]
            cases.append((op, bits, a, b, konst, busy, done % 5 != 0, done % 7 == 6))
            done += 1
bad, seen = 0, {}
with ThreadPoolExecutor(3) as pool:
    for r in pool.map(run, enumerate(cases)):
        if isinstance(r, str):
            bad += 1
            if bad < 20: print(r)
        else:
            op, bits, plain, unknown, small = r
            n = seen.setdefault((op, bits), [0, 0, 0])
            n[0] += 1
            n[1] += unknown == 0
            n[2] += plain and unknown == 0
for (op, bits), n in seen.items():
    if n[2] == 0: print(f'{op}.i{bits}: never shows both operands in its plain form'); bad += 1
total = sum(n[0] for n in seen.values())
print(f'{len(cases)} failed checks, {sum(n[1] for n in seen.values())} of {total} show both operands, {bad} wrong')
sys.exit(bad != 0)
