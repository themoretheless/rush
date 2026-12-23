#!/usr/bin/env python3
"""Random operations on masks and other lanes that are cut and extended, with and without the optimiser: masks.py FIRST COUNT"""
import random
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHAPES = ['16b', '8h', '4s', '2d']


def program(seed):
    r = random.Random(seed)
    o, live, n = [], [], 2

    def op(text):
        nonlocal n
        n += 1; o.append(f'  %{n} = {text}'); return f'%{n}'

    def leaf(k):
        """Lanes of 1 << k bytes: a comparison most of the time, else anything"""
        x, y = r.choice(live[:4]), r.choice(live[:4])
        if r.random() < 0.2: return x
        if r.random() < 0.2: k = r.randrange(4)                                         # narrower or wider than it is used
        return op(f'{r.choice(["vcmgt", "vcmhs", "vcmeq", "vcmge", "vcmhi"] + (["vfcmgt", "vfcmge", "vfcmeq"] if k > 1 else []))}.v.{SHAPES[k]} {x}, {y}')

    def lanes(k, depth):
        x = r.random()
        if depth == 0 or x < 0.15: return leaf(k)
        if x < 0.5: return op(f'{r.choice(["vand", "vand", "vor", "vxor"])}.v.16b {lanes(k, depth - 1)}, {lanes(k, depth - 1)}')
        if x < 0.65: return op(f'vnot.v.16b {lanes(k, depth - 1)}')
        if x < 0.85 and k < 3:
            low = lanes(k + 1, depth - 1)
            return op(f'vxtn.v.{SHAPES[k]} {low}' + (', none' if r.random() < 0.5 else f', {lanes(k + 1, depth - 1)}'))
        if k > 0: return op(f'vsxtl.v.{SHAPES[k - 1]} {lanes(k - 1, depth - 1)}, {r.choice([0, 0, 1])}')
        return leaf(k)

    for i in range(4): live.append(op(f'load.v %0[{16 * i}]'))
    for i in range(r.randint(2, 5)):
        k = r.randrange(4); v = lanes(k, r.randint(2, 6)); live.append(v)
        if r.random() < 0.5: v = op(f'vbsl.v.16b {v}, {live[0]}, {live[1]}')
        o.append(f'  store.v {v}, %1[{16 * i}]')
    text = ['func @f(i64, i64) -> () noinline {', 'b0:', '  %0 = param.i64 0', '  %1 = param.i64 1', *o, '  ret', '}', 'func @main() -> (i64) {', 'b0:']
    text += ['  %0 = callx.i64 @rt_test_alloc(64)', '  %1 = callx.i64 @rt_test_alloc(80)', '  mfill %1, 0, 80']
    for i in range(8): text.append(f'  store.i64 {r.choice([r.getrandbits(63) - (1 << 62), -1, 0, 0x3f800000bf800000, 0x00ff00ff80007fff, 0x7fc000003f800000])}, %0[{8 * i}]')
    text.append('  call @f(%0, %1)')
    for i in range(10): text += [f'  %{10 + i} = load.i64 %1[{8 * i}]', f'  callx @rt_test_print(%{10 + i})']
    return '\n'.join(text + ['  ret 0', '}']) + '\n'


def main():
    first, count = int(sys.argv[1]), int(sys.argv[2])
    room = ROOT / 'build' / 'masks'
    room.mkdir(parents=True, exist_ok=True)
    wrong = less = 0
    for seed in range(first, first + count):
        path = room / f'{seed}.rir'
        path.write_text(program(seed))
        out = subprocess.run([ROOT / 'build/opt', 'compare', path, '--strict'], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        text = subprocess.run([ROOT / 'build/opt', 'print', path], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60).stdout
        less += text.count('vxtn') + text.count('vsxtl') < path.read_text().count('vxtn') + path.read_text().count('vsxtl')
        if ', 0 wrong' not in out.stdout or ' 0 skipped' not in out.stdout or not out.stdout.startswith('1 programs') or not text: wrong += 1; print(path, out.stdout[:200], out.stderr[:200])
        else: path.unlink()
    print(f'masks: {count} programs, {less} with fewer changes of width, {wrong} wrong')
    sys.exit(wrong > 0)


main()
