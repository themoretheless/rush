#!/usr/bin/env python3
"""Writes compiler/elf_names.r: the names that the C library of Linux on ARM64 exports, with their versions.

usage: glibc_names.py OLD NEW > compiler/elf_names.r
OLD and NEW are folders with libc.so.6, libm.so.6, libpthread.so.0, libdl.so.2 and librt.so.1 of glibc 2.28 and of
a version from 2.31 on. The old one tells the library and the usual version of a name, the new one what came with
2.29 to 2.31."""
import struct, sys, textwrap

LIBS = ['libc.so.6', 'libm.so.6', 'libpthread.so.0', 'libdl.so.2', 'librt.so.1']
LAST = 31


def symbols(path):
    """name, version and whether it is the usual one, of everything a library exports"""
    b = open(path, 'rb').read()
    at, = struct.unpack_from('<Q', b, 40)
    n, = struct.unpack_from('<H', b, 60)
    secs = [struct.unpack_from('<IIQQQQIIQQ', b, at + 64 * i) for i in range(n)]
    text = lambda s, o: b[s[4] + o:b.index(b'\0', s[4] + o)].decode()
    table = {s[1]: s for s in secs}
    syms, vers, defs = table[11], table[0x6fffffff], table[0x6ffffffd]
    names, p = {}, defs[4]
    while True:
        _, _, index, _, _, aux, step = struct.unpack_from('<HHHHIII', b, p)
        names[index & 0x7fff] = text(secs[defs[6]], struct.unpack_from('<I', b, p + aux)[0])
        if not step:
            break
        p += step
    for i in range(syms[5] // 24):
        name, info, _, sect = struct.unpack_from('<IBBH', b, syms[4] + 24 * i)
        v, = struct.unpack_from('<H', b, vers[4] + 2 * i)
        version = names.get(v & 0x7fff, '')
        if sect not in (0, 0xfff1) and name and version.startswith('GLIBC_2.'):
            yield text(secs[syms[6]], name), int(version[8:].split('.')[0]), v < 0x8000


def pack(names):
    """Each name as two numbers and its end: how many characters it shares with the name in front, how many follow"""
    out, last = '', ''
    for n in sorted(names):
        k = 0
        while k < min(len(n), len(last), 56) and n[k] == last[k]:
            k += 1
        assert len(n) - k <= 56 and n.isascii(), n
        out += chr(35 + k) + chr(35 + len(n) - k) + n[k:]
        last = n
    return out


def main(old, new):
    home = {}
    for lib in LIBS:
        for name, version, usual in symbols(f'{old}/{lib}'):
            if usual:
                home.setdefault(name, (LIBS.index(lib), version))
    for lib in LIBS:
        for name, version, _ in symbols(f'{new}/{lib}'):
            if name not in home and 28 < version <= LAST:
                # Threads had a library of their own up to 2.33
                home[name] = (2 if name.startswith(('pthread_', 'sem_')) else LIBS.index(lib), version)
    groups = {}
    for name, place in home.items():
        groups.setdefault(place, []).append(name)
    print('// Made by tools/glibc_names.py: what the C library of Linux on ARM64 exports up to version 2.%d.' % LAST)
    print('// By library and version the names in their order, each as two numbers and its end: how many characters it')
    print('// shares with the name in front of it, how many follow. A number is a character, 35 stands for 0.')
    print('fn elf_names(mut b: Bytes, lib: int, version: int) {')
    for (lib, version), names in sorted(groups.items()):
        print(f'    if lib == {lib} && version == {version} {{')
        text = pack(names)
        while text:
            print(f'        put_str(b, "{text[:1000]}")')
            text = text[1000:]
        print('    }')
    print('}')


main(*sys.argv[1:])
