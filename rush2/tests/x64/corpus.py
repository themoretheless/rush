#!/usr/bin/env python3
"""Runs the programs of tests/rir as x86-64 code under Rosetta and compares with the comments at their top.
usage: corpus.py [--dbg] [--scalar] [--show N] [LEVEL..] [-- FILE..]    LEVEL = raw, 0, 1 (all when missing)"""
import glob, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
TOOL, LOADER = ROOT + '/build/tool_x64', ROOT + '/build/x64_loader'
SIZE = 60                                           # programs in one pack


def wanted(text):
    out, last = [], ''
    for l in text.split('\n'):
        if g := re.match(r'; out: ?(.*)', l): out.append(g[1])
        elif g := re.match(r'; expect: (\S+)', l): last = '= ' + g[1]
        elif g := re.match(r'; trap: (\S+) ?(\S*)', l):
            last = 'trap any' if g[1] == 'any' else f'trap kind {g[2]}' if g[1] == 'kind' else f'trap site {g[1]}'
    return '\n'.join(out + ([last] if last else []) + ['exit 0'])


def same(got, want):
    if want.endswith('trap any\nexit 0'): got = re.sub(r'trap (site|kind) \S+\nexit 0$', 'trap any\nexit 0', got)
    return got == want


def pack(files, level, tool=TOOL, extra=()):
    """output of every program by path; a program the compiler does not survive is reported alone"""
    path = f'{ROOT}/build/x64_{level}_{os.getpid()}.pack'
    with open(path, 'wb') as f: r = subprocess.run([tool, 'pack', level] + files, stdin=subprocess.DEVNULL, timeout=100, stdout=f, stderr=subprocess.PIPE)
    if r.returncode:
        os.remove(path)
        if len(files) == 1: return {files[0]: f'compiler: {r.returncode} ' + r.stderr.decode(errors='replace')[:600]}
        k = len(files) // 2
        return pack(files[:k], level, tool, extra) | pack(files[k:], level, tool, extra)
    r = subprocess.run(['arch', '-x86_64', LOADER, path, *extra], stdin=subprocess.DEVNULL, timeout=100, stdout=subprocess.PIPE)
    os.remove(path)
    parts = re.split(r'^== (.*)\n', r.stdout.decode(errors='replace'), flags=re.M)
    return {n: t.rstrip('\n') for n, t in zip(parts[1::2], parts[2::2])}


def main():
    args = sys.argv[1:]
    files = []
    if '--' in args: files = args[args.index('--') + 1:]; args = args[:args.index('--')]
    tool, scalar, show = TOOL, False, 5
    levels = []
    while args:
        a = args.pop(0)
        if a == '--dbg': tool += '.dbg'
        elif a == '--scalar': scalar = True
        elif a == '--show': show = int(args.pop(0))
        else: levels.append(a)
    texts = {f: open(f).read() for f in files or sorted(glob.glob(ROOT + '/tests/rir/*.rir'))}
    texts = {f: t for f, t in texts.items() if not re.search(r'^; needs: (region|stack|math)', t, re.M) and '@rt_region_' not in t}
    if scalar: texts = {f: t for f, t in texts.items() if not re.search(r'\.v\b|\bq(cclr|cget)|chkqc|prefetch|[ .(]v[ ,)]|: v\b', t)}
    bad = 0
    for level in levels or ['raw', '0', '1']:
        names, wrong = list(texts), 0
        for i in range(0, len(names), SIZE):
            got = pack(names[i:i + SIZE], level, tool)
            for n in names[i:i + SIZE]:
                g, w = got.get(n, 'nothing'), wanted(texts[n])
                if same(g, w): continue
                wrong += 1
                if wrong <= show:
                    a, b = g.split('\n'), w.split('\n')
                    k = next((k for k in range(min(len(a), len(b))) if a[k] != b[k]), min(len(a), len(b)))
                    print(f'FAILED {level} {os.path.relpath(n, ROOT)} line {k + 1}: got {a[k:k + 2]}, want {b[k:k + 2]}')
        bad += wrong
        print(f'x64 corpus {level}: {len(names) - wrong} passed, {wrong} failed')
    return bad != 0


if __name__ == '__main__': sys.exit(main())
