#!/usr/bin/env python3
"""Shows the machine code of a program.   usage: listing.py [LEVEL] FILE.rir [FUNCTION]    LEVEL = raw, 0, 1"""
import os, struct, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def code(level, file):
    """bytes of the code, and (name, size) of the functions in their order"""
    run = lambda what: subprocess.run([ROOT + '/build/tool_x64', what, level, file], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, check=True).stdout
    p, at = run('pack'), 0

    def word():
        nonlocal at
        at += 8
        return struct.unpack_from('<Q', p, at - 8)[0]
    word(); n = word(); at += n
    if word(): sys.exit(p[at + 8:].decode())
    word()
    for _ in range(word()): word()
    n = word()
    text = p[at:at + n]
    return text, [(l.rsplit(' ', 1)[0], int(l.rsplit(' ', 1)[1])) for l in run('words').decode().splitlines()]


def listing(level, file):
    text, funs = code(level, file)
    out, at = {}, 0
    with tempfile.TemporaryDirectory() as d:
        with open(d + '/a.s', 'w') as f:
            f.write('.intel_syntax noprefix\n.text\n')
            for i, (name, size) in enumerate(funs):
                at = (at + 15) & -16
                f.write(f'f{i}:\n' + ''.join(f'.byte {b}\n' for b in text[at:at + size]))
                at += size
        subprocess.run(['clang', '-arch', 'x86_64', '-c', d + '/a.s', '-o', d + '/a.o'], check=True)
        r = subprocess.run(['objdump', '-d', '--x86-asm-syntax=intel', '--no-show-raw-insn', d + '/a.o'], stdout=subprocess.PIPE, check=True).stdout.decode()
    for part in r.split('\n\n'):
        l = part.strip().split('\n')
        if l[0].endswith('>:'): out[funs[int(l[0].split('<f')[1][:-2])][0]] = l[1:]
    return out


if __name__ == '__main__':
    args = sys.argv[1:]
    level = args.pop(0) if args[0] in ('raw', '0', '1') else 'raw'
    for name, lines in listing(level, args[0]).items():
        if len(args) < 2 or name == args[1]: print(name + ':', *lines, sep='\n')
