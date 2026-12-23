#!/usr/bin/env python3
"""Development aid: writes the expected outcome into RIR tests, once the interpreter and clang agree about it.
usage: rirexpect.py FILE.rir...

The program runs in build/interp, there also in the strict mode, and as C made by tools/rir2c.py. When all three print the
same, the lines "; out:", "; expect:" and "; trap:" are put behind the first comments of the file, in the place of old ones
("; trap: any" stays).
Comments between the lines "; out:" are lost. A program that needs `stack` cannot run as C."""
import os, re, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rir2c

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
CLANG = 'clang -std=gnu2x -O0 -ffp-contract=off -mcpu=apple-m4 -Wno-everything'.split()


def run(command):
    r = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
    return r.stdout.decode(errors='replace') + f'exit {r.returncode}\n'


def through_clang(text):
    with tempfile.TemporaryDirectory() as d:
        with open(d + '/a.c', 'w') as f: f.write(rir2c.translate([text]))
        subprocess.run(CLANG + [d + '/a.c', '-o', d + '/a', '-lm'], check=True)
        return run([d + '/a'])


def outcome(path, text):
    """The common output, or None after a message"""
    interp = os.path.join(ROOT, 'build/interp')
    results = [run([interp, 'run', path]), run([interp, 'run', path, '--strict'])]
    if not re.search('^; needs:.*stack', text, re.M): results.append(through_clang(text))
    if results[0].endswith('exit 0\n') and all(r == results[0] for r in results): return results[0].splitlines()[:-1]
    print(f'{path}: no agreement')
    for name, r in zip(('interpreter', 'strict', 'clang'), results): print(f'-- {name}\n{r[:500]}')


def main():
    bad = 0
    for path in sys.argv[1:]:
        with open(path) as f: lines = f.read().split('\n')
        old_any = '; trap: any' in lines
        lines = [l for l in lines if not re.match('; (out|expect|trap):', l)]
        text = '\n'.join(lines)
        got = outcome(path, text)
        if got is None: bad = 1; continue
        head = next((i for i, l in enumerate(lines) if not l.startswith(';')), 0)
        last = got[-1]
        end = f'; expect: {last[2:]}' if last.startswith('= ') else f'; trap: {last[5:].removeprefix("site ")}'
        if last.startswith('trap') and old_any: end = '; trap: any'
        with open(path, 'w') as f: f.write('\n'.join(lines[:head] + [f'; out: {l}' for l in got[:-1]] + [end] + lines[head:]))
    return bad


if __name__ == '__main__': sys.exit(main())
