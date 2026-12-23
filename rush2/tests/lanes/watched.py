#!/usr/bin/env python3
"""Random exact totals of checked products, with and without the optimiser: watched.py FIRST COUNT

Most numbers are small; some programs hold negative or large ones, so that a step fails, a total needs more than 64 bits, or the loop has to do
rounds again that did not count."""
import random
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BIG = (1 << 63) - 1


def program(seed):
    r = random.Random(seed)
    o, n = [], [9]
    fields = r.randint(1, 8)
    fmts = [r.choice(['i64', 'i64', 'i64', 'u32', 'i32', 'u8', 'i16']) for _ in range(fields)]

    def op(text): n[0] += 1; o.append(f'  %{n[0]} = {text}'); return f'%{n[0]}'
    seen = {}

    def leaf():
        x = r.random()
        if x < 0.1: return str(r.choice([0, 1, 2, 3, -1, 100, 65535, -7]))
        if x < 0.2: return '%3'
        k = r.randrange(fields)
        if k not in seen or r.random() < 0.3: seen[k] = op(f'load.{fmts[k]} %8[{8 * k}]')
        return seen[k]

    def tree(d):
        if d == 0 or r.random() < 0.15: return leaf()
        x = r.choice(['smult', 'smult', 'saddt', 'ssubt', 'add', 'sub', 'mul'])
        a, b = tree(d - 1), tree(d - 1)
        if a[0] != '%' and b[0] != '%': a = leaf_load()
        return op(f'{x}.i64 {a}, {b}' + (f', site {n[0] + 1}' if x[-1] == 't' else ''))

    def leaf_load(): return op(f'load.{fmts[0]} %8[0]')
    if r.random() < 0.8:
        # The usual form: a product of two numbers that are read, and little beside it
        fmts[0] = 'i64'
        if fields > 1: fmts[1] = 'i64'
        x = op(f'smult.i64 %8_0, %8_1, site 5'.replace('%8_0', op('load.i64 %8[0]')).replace('%8_1', op(f'load.i64 %8[{8 * min(1, fields - 1)}]')))
        y = tree(r.randint(0, 1))
        if r.random() < 0.8: x = op(f'{r.choice(["saddt", "ssubt"])}.i64 ' + r.choice([f'{x}, {y}', f'{y}, {x}']) + ', site 6')
    else: x = tree(r.randint(1, 3))
    if x[0] != '%' or x == '%3': x = op(f'smult.i64 {leaf_load()}, 3, site 7')
    body = '\n'.join(o)
    text = f'''func @k(i64, i64, i64, i64, i64) -> (i64, i64) noinline {{
b0:
  %1 = param.i64 0
  %2 = param.i64 1
  %3 = param.i64 2
  %4 = param.i64 3
  %5 = param.i64 4
  %1000 = icmp.gt.i64 %2, 0
  br %1000, b1, b2
b1:
  %6 = phi.i64 [b0 0] [b1 %1010]
  %1001 = phi.i64 [b0 %4] [b1 %1005]
  %1002 = phi.i64 [b0 %5] [b1 %1009]
  %7 = mul.i64 %6, {8 * fields}
  %8 = add.i64 %1, %7
{body}
  %1003 = sar.i64 {x}, 63
  %1005 = add.i64 %1001, {x}
  %1006 = icmp.ult.i64 %1005, {x}
  %1007 = zext.i64 %1006
  %1008 = add.i64 %1002, %1003
  %1009 = add.i64 %1008, %1007
  %1010 = add.i64 %6, 1
  %1011 = icmp.lt.i64 %1010, %2
  br %1011, b1, b2
b2:
  %1012 = phi.i64 [b0 %4] [b1 %1005]
  %1013 = phi.i64 [b0 %5] [b1 %1009]
  ret %1012, %1013
}}
func @main() -> (i64) {{
b0:
'''
    t = [0]

    def step(s): nonlocal text; t[0] += 1; text += f'  %{t[0]} = {s}\n'; return f'%{t[0]}'
    kind = r.choice(['small', 'small', 'one', 'one', 'one', 'negative', 'mixed', 'large'])
    for rounds in [0, 1, 7, 8, 9, 16, r.randint(17, 60), r.randint(60, 200)]:
        p = step(f'callx.i64 @rt_test_alloc({8 * fields * max(rounds, 1)})')
        odd = r.randrange(max(rounds, 1))
        for i in range(rounds):
            for k in range(fields):
                v = r.randrange(1 << r.choice([4, 10, 16, 20]))
                if kind == 'negative' and r.random() < 0.5: v = -v
                if kind == 'mixed': v = r.choice([v, v, v, -v, 1 << 26, (1 << 26) - 1, 1 << 27, 1 << 31, -(1 << 31)])
                if kind == 'large': v = r.choice([v, 1 << 40, -(1 << 33), 1 << 61, -(1 << 62), 3037000500])
                if kind == 'one' and i == odd and r.random() < 0.6: v = r.choice([BIG, -BIG - 1, 1 << 32, -1, 1 << 45, 1 << 62])
                text += f'  store.i64 {v}, {p}[{8 * (i * fields + k)}]\n'
        lo, hi = r.choice([(0, 0), (0, 0), (-1, 0), (-1, -1), (5, 7), (BIG, 0)])
        a = step(f'call.i64 @k({p}, {rounds}, {r.choice([1, 3, 100, -2, 1 << 30, BIG])}, {lo}, {hi})')
        b = step(f'proj.i64 {a}, 1')
        text += f'  callx @rt_test_print({a})\n  callx @rt_test_print({b})\n'
    return text + '  ret 0\n}\n'


def main():
    first, count = int(sys.argv[1]), int(sys.argv[2])
    room = ROOT / 'build' / 'watched'
    room.mkdir(parents=True, exist_ok=True)
    wrong = turns = traps = 0
    for seed in range(first, first + count):
        path = room / f'{seed}.rir'
        path.write_text(program(seed))
        out = subprocess.run([ROOT / 'build/opt', 'compare', path, '--strict'], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        notes = subprocess.run([ROOT / 'build/opt', 'print', path, '--notes'], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        turns += '1 rounds in a vector, 8 vectors' in notes.stderr + notes.stdout
        traps += ' 1 end with a trap' in out.stdout
        if not out.stdout.startswith('1 programs') or ' 0 skipped, 0 wrong' not in out.stdout: wrong += 1; print(path, out.stdout[:200], out.stderr[:200])
        else: path.unlink()
    print(f'watched: {count} totals, {turns} in turns of eight rounds, {traps} end with a trap, {wrong} wrong')
    sys.exit(wrong > 0)


main()
