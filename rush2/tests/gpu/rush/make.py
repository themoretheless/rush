"""make.py RUSH TOOL_CUDA OUT   kernels of the programs in this folder: `rush kernel --target rir` with the memory the program has at its loop
becomes a test case in OUT; the memory the kernel leaves has to lead to the number the program prints. Texts for CUDA of all levels go to
OUT/texts.cases for ptxi_check, and loops that cannot run on the GPU have to be refused with the messages of refused.txt."""
import struct, subprocess, sys
from pathlib import Path

rush, tool, out, here = sys.argv[1], sys.argv[2], Path(sys.argv[3]), Path(__file__).parent
do = lambda *a: subprocess.run([str(x) for x in a], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
f32 = lambda *x: struct.pack(f'<{len(x)}f', *x).hex()
i64 = lambda *x: struct.pack(f'<{len(x)}q', *x).hex()
# grid, memory (format, count, bytes) in the order of the fields, from the memory afterwards to the number the program prints
CASES = {
    'saxpy': ((100, 1, 1), [('f32', 100, f32(*[2.0] * 100)), ('f32', 100, f32(*[1.0] * 100))], lambda m: m[1][99]),
    'mandel': ((60, 20, 1), [('i64', 1200, i64(*[0] * 1200))], lambda m: sum(m[0])),
    'bodies': ((50, 1, 1), [('f32', 50, f32(*[4.0] * 50)), ('f32', 150, f32(*[0.0, 0.0, 2.0] * 50))], lambda m: 6 * m[1][21]),     # one of three steps: x = 0.5, then 1.5 and 3
    'planes': ((4, 3, 2), [('i64', 7, i64(7, 1, 8, 2, 9, 3, 5)), ('i64', 24, i64(*[0] * 24))], lambda m: sum(m[1])),
}
out.mkdir(parents=True, exist_ok=True)
bad = 0
texts = 'x\nBODY\n'
for name, (grid, mem, answer) in CASES.items():
    r = do(rush, 'kernel', here / f'{name}.rush', '--target', 'rir')
    if r.returncode: sys.exit(f'{name}: {r.stderr}')
    fun = r.stdout.split('func @')[1].split('(')[0]
    head = [f'; {name}.rush', f'; kernel @{fun} {" ".join(map(str, grid))}']
    head += [f'; buf m{i} {f} {n} hex {b}' for i, (f, n, b) in enumerate(mem)]
    # Addresses in the order of the memory; a number from outside is the length of the memory that is written
    places = iter(range(len(mem)))
    for l in r.stdout.split('\n'):
        if l.startswith(';   field '): at, what = l.split()[2:4]; head.append(f'; env {at} ' + (f'ptr m{next(places)} 0' if what.startswith('address') else f'i64 {mem[-1][1]}'))
    (out / f'{name}.rir').write_text('\n'.join(head) + '\n' + '\n'.join(l for l in r.stdout.split('\n') if l[:1] != ';'))

    w = do(tool, 'x', 'w', out / f'{name}.rir').stdout
    after = [bytes.fromhex(l.split()[3]) for l in w.split('\ncase ')[0].split('\n') if l.startswith('memory ')]
    mine = answer([struct.unpack(f'<{len(b) // (4 if f == "f32" else 8)}{"f" if f == "f32" else "q"}', b) for b, (f, _, _) in zip(after, mem)])
    said = do(rush, here / f'{name}.rush').stdout.strip()
    if 'failed\n' not in w or float(said or 'nan') != mine: bad += 1; print(f'{name}: the program prints {said}, its kernel gives {mine}')
    texts += do(rush, 'kernel', here / f'{name}.rush', '--target', 'cuda', '--all').stdout.replace('// rush-ptx', '==! valid\n// rush-ptx')
(out / 'texts.cases').write_text(texts)
no = do(rush, 'kernel', here / 'refused.rush', '--target', 'cuda')
if no.returncode != 1 or no.stdout or [l.split(': ', 1)[1] for l in no.stderr.strip().split('\n')] != (here / 'refused.txt').read_text().strip().split('\n'): bad += 1; print('refused.rush: other messages\n' + no.stderr)
print(f'programs: {len(CASES)} kernels give what the program prints, {texts.count("==! valid")} texts, {bad} wrong')
sys.exit(bool(bad))
