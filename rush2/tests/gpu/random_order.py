#!/usr/bin/env python3
"""Random programs that mix launches with work of the processor on the same arrays: rush and rush --no-gpu have to print the same.
usage: random_order.py FOLDER FIRST NUMBER [RUSH]   without RUSH the programs are only written"""
import os, random, subprocess, sys


class Gen:
    def __init__(s, seed):
        s.r = random.Random(seed); s.funs = []; s.depth = 0; s.names = 0

    def fresh(s): s.names += 1; return f'v{s.names}'

    def stmt(s, lists, frame, nums, deep):
        r = s.r; k = r.randrange(15 if deep < 3 else 11); a, b, c = (r.choice(lists) for _ in range(3)); n = r.choice(nums)
        if k < 3: return [f'par(gpu: always) for i in 0..N {{ {a}[i] = {a}[i] * {r.randint(1, 5)} % 1000003 + i + {n} }}']
        if k == 3:
            if a == b: b = [x for x in lists if x != a][0]
            return [f'par(gpu: always) for i in 1..N - 1 {{ {a}[i] = ({b}[i - 1] + {b}[i + 1]) % 1000003 }}']
        if k == 4: return [f'{a}[{r.randrange(300)}] = {r.randint(-99, 99)} + {n}']
        if k == 5: return [f'{n} = ({n} + {a}[{r.randrange(300)}]) % 100003']
        if k == 6: return [f'mut {(v := s.fresh())} = 0', f'par(gpu: always) for i in 0..N {{ {v} += {a}[i] % 97 }}', f'{n} = ({n} + {v}) % 100003']
        if k == 7: return [f'print(f"{{{a}[{r.randrange(300)}]}} {{{n}}}")']
        if k == 8 and frame: f = r.choice(frame); return [f'par(gpu: always) for i in 0..64 {{ {f}[i] = {f}[i] + {a}[i] % 11 }}']
        if k == 9 and frame: f = r.choice(frame); return [f'{f}[{r.randrange(64)}] = {n}', f'{n} = ({n} + {f}[{r.randrange(64)}]) % 100003']
        if k == 10 and s.funs:
            f = r.choice(s.funs)
            if a == b: b = [x for x in lists if x != a][0]
            return [f'{n} = {f}(mut {a}, mut {b}, {n})']
        if k == 11: return [f'if {n} % {r.randint(2, 4)} == 0 {{'] + s.block(lists, frame, nums, deep + 1) + ['} else {'] + s.block(lists, frame, nums, deep + 1) + ['}']
        if k == 12: return [f'for {s.fresh()} in 0..{r.randint(1, 4)} {{'] + s.block(lists, frame, nums, deep + 1) + ['}']
        if k == 13:
            v, f = s.fresh(), s.fresh()
            return ['{' if False else f'mut {v} = List<int>.from({a})', f'mut {f}: [int; 64] = [{n}; 64]'] + s.block(lists + [v], frame + [f], nums, deep + 1) + [f'{n} = ({n} + {v}[{r.randrange(300)}] + {f}[{r.randrange(64)}]) % 100003']
        return [f'{n} = ({n} * 7 + 3) % 100003']

    def block(s, lists, frame, nums, deep):
        out = []
        for _ in range(s.r.randint(1, 5)): out += s.stmt(lists, frame, nums, deep)
        return out

    def program(s):
        text = ['const N = 300']
        for i in range(s.r.randint(1, 4)):
            body = s.block(['p', 'q'], [], ['x'], 1) + s.block(['p', 'q'], [], ['x'], 1)
            text += [f'fn f{i}(mut p: [int], mut q: [int], x0: int) -> int {{', 'mut x = x0'] + body + ['x', '}']
            s.funs.append(f'f{i}')
        body = []
        for _ in range(6): body += s.block(['a', 'b', 'c'], ['g'], ['m', 'n'], 0)
        ends = ['mut sum = 0', 'for i in 0..N { sum = (sum * 31 + a[i] + b[i] * 3 + c[i] * 7) % 1000003 }', 'print(f"{sum} {m} {n} {g[5]}")']
        text += ['fn main() {', 'mut a = List<int>.from((0..N).map(|i| i).collect())', 'mut b = [1; N]', 'mut c = [2; N]', 'mut g: [int; 64] = [3; 64]', 'mut (m, n) = (1, 2)'] + body + ends + ['}']
        return '\n'.join(text) + '\n'


folder, first, number = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
os.makedirs(folder, exist_ok=True)
bad = launched = refused = 0
for seed in range(first, first + number):
    path = os.path.join(folder, f'order{seed}.rush')
    with open(path, 'w') as f: f.write(Gen(seed).program())
    if len(sys.argv) < 5: continue
    run = [subprocess.run([sys.argv[4], *o, path], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60) for o in ([], ['--no-gpu'])]
    if 'error[' in run[1].stderr: refused += 1; print(path, 'does not compile:', run[1].stderr.split('\n')[0]); continue
    if 'runs on the processor' in run[0].stderr: launched += 1
    if run[0].stdout != run[1].stdout or run[0].returncode != run[1].returncode: bad += 1; print('DIFFERENT', path)
if len(sys.argv) > 4: print(f'{number} programs, {bad} different, {refused} refused, {launched} with a loop on the processor')
sys.exit(bad > 0 or refused > 0)
