#!/usr/bin/env python3
"""Programs of tests/image/rir through the back end, the image writer and the runtime: what they
print and their status must be the same in memory, in a file, and as written in FILE.out.

usage: rir.py [WORD...]      needs build/tool_rir and build/tool_rir.dbg (tests/image/rir.sh makes them)"""
import glob, os, random, re, shlex, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from macho import File, need

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.join(ROOT, 'build', 'image-rir')
TOOLS = [os.path.join(ROOT, 'build', 'tool_rir' + x) for x in ('', '.dbg')]


def run(*cmd):
    p = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=WORK, timeout=55)
    # How deep a stack reaches depends on the thread
    return p.returncode, re.sub(r'\d+ more callers', 'N more callers', p.stdout.decode(errors='replace'))


def must(*cmd):
    status, out = run(*cmd)
    need(status == 0, f"{' '.join(cmd)[:200]}\n   status {status}\n   {out[-1500:]}")
    return out


def clean(path):
    File(path).check()
    must('codesign', '--verify', '--strict', path)
    need(len(must('dyld_info', '-validate_only', path).strip().split('\n')) == 1, 'dyld_info finds something')


def write(kind, name, src, runtime):
    """A file from each build of the tool; they have to be equal."""
    out, made = os.path.join(WORK, name), []
    for tool in TOOLS:
        must(tool, kind, out, src, runtime)
        made.append(open(out, 'rb').read())
    need(made[0] == made[1], 'the two builds of the tool disagree')
    clean(out)
    return out


def program(src, runtime):
    name = os.path.basename(src)[:-4]
    first = open(src).readline()[1:].split()
    if first == ['library']:
        return library(src, name, runtime)
    if first[0] == 'each':
        for tool in TOOLS:
            got = run(tool, 'each', src, *first[1:])
            need(got == (0, open(src[:-4] + '.out').read()), f'functions one by one: {got}')
        return
    status, args = int(first[1]), shlex.split(' '.join(first[2:]))[1:]
    want = (status, open(src[:-4] + '.out').read())
    exe = write('write', name, src, runtime)
    ways = {'file': (exe, *args)}
    if not args:
        ways.update({'memory': (TOOLS[0], 'run', src), 'memory, checked build': (TOOLS[1], 'run', src)})
    for way, cmd in ways.items():
        got = run(*cmd)
        need(got == want, f'{way}\n   got  {got}\n   want {want}')
    if not args and status != 101:
        need(run(TOOLS[0], 'run', src, '3') == (status, want[1] * 3), 'three times in one process')


def library(src, name, runtime):
    lib = write('library', f'lib{name}.dylib', src, runtime)
    must('clang', '-O1', os.path.join(HERE, 'rir', name + '.c'), lib, '-o', name + '-user')
    want = open(src[:-4] + '.out').read().split('--\n')
    need(run(os.path.join(WORK, name + '-user'), lib) == (14, want[0]), 'a program in C')
    got = run(os.path.join(WORK, name + '-user'), lib, '3')
    need(got == (101, want[0] + want[1]), f'a check that fails under C: {got}')


def thousands(runtime):
    """Ten thousand functions, calls near and far, constants with addresses, checks."""
    r, n = random.Random(8), 10000
    out = ['data @cells align 8 rw zero 80000', 'data @links align 8 x"' + '00' * 800 + '" ' + ' '.join(f'ptr {8 * i} @f{r.randrange(n)}' for i in range(100))]
    out.append('func @f0(i64, i64) -> (i64) noinline {\nb0:\n  %0 = param.i64 0\n  %1 = param.i64 1\n  %2 = add.i64 %0, %1\n  ret %2\n}')
    for i in range(1, n):
        out.append(f'func @f{i}(i64, i64) -> (i64) noinline {{\nb0:\n  %0 = param.i64 0\n  %1 = param.i64 1\n  %2 = addr.i64 @cells\n'
                   f'  %3 = load.i64 %2[{8 * r.randrange(n)}]\n  %4 = mul.i64 %0, {r.randrange(3, 99999)}\n  %5 = xor.i64 %4, %3\n  %6 = and.i64 %5, 4095\n  chkidx %6, 4096, site {i}\n'
                   f'  store.i64 %5, %2[%6*8+0]\n  %7 = icmp.lt.i64 %1, 1\n  br %7, b1, b2\nb1:\n  ret %5\nb2:\n  %8 = sub.i64 %1, 1\n'
                   f'  %9 = call.i64 @f{r.randrange(i)}(%5, %8)\n  %10 = add.i64 %9, {i}\n  ret %10\n}}')
    out.append('func @main() -> (i64) {\nb0:\n  %0 = addr.i64 @links\n  jmp b1\nb1:\n  %1 = phi.i64 [b0 0] [b1 %6]\n  %2 = phi.i64 [b0 0] [b1 %5]\n  %3 = load.i64 %0[%1*8+0]\n'
               '  %4 = callp.i64(%3, %2, 9)\n  %5 = xor.i64 %4, %2\n  %6 = add.i64 %1, 1\n  %7 = icmp.lt.i64 %6, 100\n  br %7, b1, b2\nb2:\n  callx @rt_test_print(%5)\n  %8 = and.i64 %5, 63\n  ret %8\n}')
    src = os.path.join(WORK, 'thousands.rir')
    with open(src, 'w') as f:
        f.write('\n'.join(out))
    got = run(TOOLS[0], 'run', src)
    need(re.match(r'-?\d+\n$', got[1]) and got[0] == int(got[1]) & 63, str(got)[:500])
    need(run(TOOLS[1], 'run', src) == got, 'the checked build disagrees')
    exe = write('write', 'thousands', src, runtime)
    need(run(exe) == got, 'the file disagrees')
    need(sum(s[0].startswith('_f') for s in File(exe).syms) >= n, 'names of functions')


def main():
    os.makedirs(WORK, exist_ok=True)
    parts, runtime = [], os.path.join(WORK, 'runtime.a')
    for s in sorted(glob.glob(os.path.join(ROOT, 'runtime', 'arm64', '*.S'))):
        parts.append('rt_' + os.path.basename(s)[:-2] + '.o')
        must('clang', '-c', s, '-o', parts[-1])
    if os.path.exists(runtime):
        os.remove(runtime)
    must('ar', 'rc', runtime, *parts)
    cases = [(os.path.basename(s)[:-4], lambda s=s: program(s, runtime)) for s in sorted(glob.glob(os.path.join(HERE, 'rir', '*.rir')))]
    cases.append(('thousands', lambda: thousands(runtime)))
    chosen = [c for c in cases if len(sys.argv) < 2 or any(w in c[0] for w in sys.argv[1:])]
    start, bad = time.time(), 0

    def one(c):
        try:
            c[1]()
        except Exception as e:
            return e
    with ThreadPoolExecutor(4) as pool:
        for c, e in zip(chosen, pool.map(one, chosen)):
            print(('ok    ' if e is None else 'WRONG ') + c[0] + ('' if e is None else f': {type(e).__name__} {e}'))
            bad += e is not None
    print(f'{len(chosen) - bad} of {len(chosen)} programs passed in {time.time() - start:.1f} s')
    return bad != 0


sys.exit(main())
