"""damage.py CHECK TOOL COUNT SEED DIRECTORY FILES...   damaged inputs: nothing may crash, hang or give invalid text

Kernels in RIR (*.rir) go through TOOL (tool_cuda, only the text): it says what is wrong or gives a text that CHECK
(ptxi_check) takes. Texts of PTX (*.ptx) go to CHECK itself, which may say anything but must come to its end."""
import random, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

check, tool, count, seed, where = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), Path(sys.argv[5])
files = [Path(f) for f in sys.argv[6:]]
where.mkdir(parents=True, exist_ok=True)
WORDS = re.compile(r'%?[\w.$@]+|[^\w\s]|\s+')
NUMBERS = ['0', '1', '-1', '2', '3', '7', '8', '31', '32', '63', '64', '255', '256', '4095', '65535', '65536', '2147483647', '2147483648', '-2147483648',
           '4294967295', '9223372036854775807', '-9223372036854775808', '18446744073709551615', '99999999999999999999']

TYPES = 'i32 i64 f32 f64 b32 b64 u32 u64 s32 s64 u8 i8 u16 i16 f16 bf16 v pred'.split()


def damage(t, r, pool):
    """One to three small changes"""
    lines = t.split('\n')
    for _ in range(r.choice((1, 1, 1, 2, 3))):
        i = r.randrange(len(lines))
        if lines[i][:1] == ';' and r.random() < .9: i = r.randrange(len(lines))      # the case around the kernel is not so interesting
        how = r.randrange(13)
        w = WORDS.findall(lines[i])
        if how == 0: del lines[i]
        elif how == 1: lines.insert(i, lines[r.randrange(len(lines))])
        elif how == 2:
            k = r.randrange(len(lines)); lines[i], lines[k] = lines[k], lines[i]
        elif how == 3 and w: del w[r.randrange(len(w))]; lines[i] = ''.join(w)
        elif how == 4 and w: w[r.randrange(len(w))] = r.choice(pool); lines[i] = ''.join(w)
        elif how in (5, 6):
            at = [k for k, x in enumerate(w) if re.fullmatch(r'\d+', x)]
            if at: w[r.choice(at)] = r.choice(NUMBERS); lines[i] = ''.join(w)
        elif how in (7, 8):
            at = [k for k, x in enumerate(w) if re.fullmatch(r'%\w+', x)]
            if at:
                k = r.choice(at); w[k] = r.choice([x for x in pool if x[0] == '%'] or ['%0']); lines[i] = ''.join(w)
        elif how == 9 and lines[i]:
            k = r.randrange(len(lines[i])); lines[i] = lines[i][:k] + chr(r.randrange(1, 256)) + lines[i][k + 1:]
        elif how == 10: lines = lines[:i] + [lines[i][:r.randrange(len(lines[i]) + 1)]]
        elif how in (11, 12):                            # another type or format
            lines[i] = re.sub(r'\.(i32|i64|f32|f64|b32|b64|u32|u64|s32|s64|u8|i8|u16|i16|f16|bf16|v)\b', lambda x: '.' + r.choice(TYPES) if r.random() < .5 else x[0], lines[i])
        if not lines: lines = ['']
    return '\n'.join(lines)


def make(n):
    r = random.Random(seed * 1000003 + n)
    f = files[n % len(files)]
    t = f.read_text(errors='replace')
    p = where / f'{n}{f.suffix}'
    p.write_bytes(damage(t, r, WORDS.findall(t) or ['x']).encode('latin-1', 'replace'))
    return p


def run(cmd, seconds=60):
    try: return subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=seconds)
    except subprocess.TimeoutExpired: return None


def crashed(r): return r is None or r.returncode not in (0, 1, 2) or b'Sanitizer' in r.stderr or b'runtime error' in r.stderr or b'out of range' in r.stderr


def group(ps):
    """Many inputs in one run of the program; when it crashes one after the other"""
    bad, good = [], 0
    rir, ptx = [p for p in ps if p.suffix == '.rir'], [p for p in ps if p.suffix == '.ptx']
    if ptx:
        r = run([check, *ptx])
        if crashed(r): bad += [(p, 'the validator crashes or hangs') for p in ptx if crashed(run([check, p], 10))] or [(ptx[0], 'the validator crashes with this one and those behind it')]
        else: good += r.stdout.count(b': valid')
    if rir:
        level = f'l{int(rir[0].stem) // 50 % 3}p2'
        r = run([tool, 'x', level, *rir])
        if crashed(r): bad += [(p, 'the emitter crashes or hangs') for p in rir if crashed(run([tool, 'x', level, p], 10))] or [(rir[0], 'the emitter crashes with this one and those behind it')]
        else:
            t = where / (rir[0].name + '.cases'); t.write_bytes(b'x\nBODY\n' + r.stdout)
            good += r.stdout.count(b'\n==! valid')
            if b'==! valid' in r.stdout:
                q = run([check, '-cases', t])
                if q is None or q.returncode: bad.append((t, 'invalid text: ' + ('no end' if q is None else q.stdout.decode(errors='replace')[:300])))
    return bad, good


paths = [make(n) for n in range(count)]
groups = [paths[i:i + 50] for i in range(0, count, 50)]
wrong, valid = [], 0
with ThreadPoolExecutor(2) as pool:
    for b, g in pool.map(group, groups): wrong += b; valid += g
for p, what in wrong[:8]: print(f'{p}: {what}')
print(f'damaged inputs: {count}, {valid} valid texts among the results, {len(wrong)} wrong')
sys.exit(bool(wrong))
