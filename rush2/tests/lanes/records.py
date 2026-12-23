#!/usr/bin/env python3
"""Random loops over records of 2 to 5 numbers in a row, with and without the vectoriser: records.py FIRST COUNT

Memory is exactly as large as the loop needs, so that `build/opt compare FILE --strict` sees every access of a wrong place."""
import random
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / 'tools')]
from loopgen import HELPERS, SIZE  # noqa: E402


def program(seed):
    r = random.Random(seed)
    fmt = r.choice(['f32', 'f32', 'f64', 'i32', 'u8', 'i16', 'i64', 'u32'])
    fl = fmt[0] == 'f'
    ty, size, o, names = (fmt if fl else 'i64'), SIZE[fmt], [], iter(range(10, 10 ** 6))
    count = r.choice([1, 2, 2, 3])
    arrays = [(r.choice([2, 3, 3, 3, 4, 4, 5]), r.choice([0, 0, 0, 1])) for _ in range(count)]      # width, records read ahead
    same = count > 1 and r.random() < 0.15                                                         # two names of one memory

    def op(text): v = f'%{next(names)}'; o.append(f'  {v} = {text}'); return v

    def small(a, ahead=0):
        """A smaller integer somewhere in a record, as an i64"""
        k = r.choice([q for q in ('u8', 'i8', 'u16', 'i16', 'u32', 'i32') if SIZE[q] < size])
        return op(f'load.{k} %a{a}[{ahead * arrays[a][0] * size + r.randrange(arrays[a][0] * size // SIZE[k]) * SIZE[k]}]')

    def load(a, field, ahead=0): return op(f'load.{fmt} %a{a}[{(ahead * arrays[a][0] + field) * size}]')

    def value(depth):
        if live and r.random() < 0.5: return r.choice(live)
        if small_too and r.random() < 0.3:
            v = small(r.randrange(count))
            if fl: v = op(f'sitof.{fmt}.i64 {op(f"and.i64 {v}, 65535")}')
        elif depth == 0 or r.random() < 0.3:
            a = r.randrange(count)
            v = load(a, r.randrange(arrays[a][0]), r.randint(0, arrays[a][1]))
        else:
            x, y = value(depth - 1), value(depth - 1)
            v = op(f'{r.choice(["fadd", "fsub", "fmul"] if fl else ["add", "sub", "xor", "and"])}.{ty} {x}, {y}')
        live.append(v); return v

    live, stores = [], 0
    small_too = size > 2 and r.random() < 0.5
    total = r.random() < 0.4 and not fl
    for a in range(count): x = op(f'mul.i64 %i, {arrays[a][0] * size}'); o.append(f'  %a{a} = add.i64 %p{a}, {x}')
    for _ in range(r.choice([1, 1, 2])):
        a = r.randrange(count); w = arrays[a][0]
        fields = list(range(w))
        if r.random() < 0.15: fields.remove(r.choice(fields))
        if r.random() < 0.5: r.shuffle(fields)
        early = [value(2) for _ in fields] if r.random() < 0.5 else None
        for k, field in enumerate(fields):
            v = early[k] if early else value(2)
            o.append(f'  store.{fmt} {v}, %a{a}[{field * size}]'); stores += 1
            if r.random() < 0.1: live.append(load(a, r.randrange(w)))
    s = op(f'add.i64 %s, {value(1)}') if total else '%s'
    if small_too and r.random() < 0.6:
        # Counted, and added up, where a small number says so
        yes = op(f'icmp.ne.i64 {small(r.randrange(count))}, {r.choice([0, 0, 1, 7])}') if r.random() < 0.7 else op(f'icmp.gt.i64 {small(0)}, 3')
        s = op(f'add.i64 {s}, {op(f"zext.i64 {yes}")}')
        if not fl: s = op(f'add.i64 {s}, {op(f"select.i64 {yes}, {value(1)}, 0")}')
    text = '\n'.join(o)
    # Names of the text form are numbers
    body = f'''func @k({', '.join(['i64'] * (count + 1))}) -> (i64) noinline {{
b0:
''' + ''.join(f'  %p{a} = param.i64 {a}\n' for a in range(count)) + f'''  %n = param.i64 {count}
  %go = icmp.gt.i64 %n, 0
  br %go, b1, b2
b1:
  %i = phi.i64 [b0 0] [b1 %in]
  %s = phi.i64 [b0 0] [b1 {s}]
{text}
  %in = add.i64 %i, 1
  %more = icmp.lt.i64 %in, %n
  br %more, b1, b2
b2:
  %end = phi.i64 [b0 0] [b1 {s}]
  ret %end
}}
'''
    for k, word in enumerate(['%p0', '%p1', '%p2', '%a0', '%a1', '%a2', '%n', '%go', '%in', '%i', '%s', '%more', '%end']):

        body = re.sub(re.escape(word) + r'(?!\w)', f'%{2000000 + k}', body)
    main, t = ['func @main() -> (i64) {', 'b0:'], iter(range(1, 10 ** 6))

    def step(text): v = f'%{next(t)}'; main.append(f'  {v} = {text}'); return v
    for n in [1, 3, 4, 5, r.randint(6, 20), r.randint(20, 70), r.randint(64, 200)]:
        at = []
        for a, (w, ahead) in enumerate(arrays):
            room = w * (n + ahead)
            if same and a == 1 and arrays[0][0] * (n + arrays[0][1]) >= room: at.append(at[0]); continue
            p = step(f'callx.i64 @rt_test_alloc({room * size})')
            if fl: main.append(f'  call @fill_{fmt}({p}, {room}, {seed + a + n})')
            else: main.append(f'  call @fill_int({p}, {room}, {seed + a + n}, 255, 0, {size})')
            at.append(p)
        x = step(f'call.i64 @k({", ".join(at)}, {n})'); main.append(f'  callx @rt_test_print({x})')
        for a, (w, ahead) in enumerate(arrays):
            h = step(f'call.i64 @hash_{fmt}({at[a]}, {w * (n + ahead)})' if fl else f'call.i64 @hash_bytes({at[a]}, {w * (n + ahead) * size})')
            main.append(f'  callx @rt_test_print({h})')
    return body + '\n'.join(main + ['  ret 0', '}']) + '\n' + '\n'.join(h() for h in HELPERS)


def main():
    first, count = int(sys.argv[1]), int(sys.argv[2])
    room = ROOT / 'build' / 'records'
    room.mkdir(parents=True, exist_ok=True)
    wrong = vectors = records = 0
    for seed in range(first, first + count):
        path = room / f'{seed}.rir'
        path.write_text(program(seed))
        out = subprocess.run([ROOT / 'build/opt', 'compare', path, '--strict'], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        text = subprocess.run([ROOT / 'build/opt', 'print', path], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60).stdout
        vectors += 'vadd.' in text or 'vf' in text or 'load.v' in text or 'loadn' in text
        records += 'loadn' in text or 'storen' in text
        if ', 0 wrong' not in out.stdout or ' 0 skipped' not in out.stdout or not out.stdout.startswith('1 programs') or not text: wrong += 1; print(path, out.stdout[:200], out.stderr[:200])
        else: path.unlink()
    print(f'records: {count} loops, {vectors} in vectors, {records} with records of 3 or 4, {wrong} wrong')
    sys.exit(wrong > 0)


main()
