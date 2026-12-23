#!/usr/bin/env python3
"""Tests of the image writer: programs in memory and in files, linking of object files, archives
and libraries, damaged input. Results are looked at with the tools of the system.

usage: test.py [WORD...]     only the cases whose names contain one of the words
Needs build/tool_image and build/tool_image.dbg (tests/image/run.sh makes them)."""
import os, random, re, shutil, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from macho import File, need

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.join(ROOT, 'build', 'image-test')
TOOLS = {'': os.path.join(ROOT, 'build', 'tool_image'), '.dbg': os.path.join(ROOT, 'build', 'tool_image.dbg')}
CASES = []


def case(f):
    CASES.append(f)
    return f


def run(*cmd, status=0, cwd=WORK, env=None):
    p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, cwd=cwd, timeout=55, env=env)
    out, err = p.stdout.decode(errors='replace'), p.stderr.decode(errors='replace')
    if status is not None and p.returncode != status:
        raise AssertionError(f"{' '.join(cmd)[:300]}\n   status {p.returncode}, expected {status}\n   {out[-600:]}{err[-1500:]}")
    return out if status is not None else (p.returncode, out, err)


def same(got, want, what=''):
    if got != want:
        raise AssertionError(f'{what}\n   got  {got[:700]!r}\n   want {want[:700]!r}')


def path(name):
    return os.path.join(WORK, name)


def compile(src, out, *flags):
    run('clang', '-O2', '-Wall', '-c', os.path.join(HERE, src), '-o', path(out), *flags)
    return path(out)


def module(src, name, entry, *exports, flags=()):
    """A program of a pretended back end: clang makes the machine code, objof.py the object."""
    o = compile(src, name + '.o', '-fno-jump-tables', '-fno-stack-protector', '-fno-inline', *flags)
    return convert(o, name, entry, *exports)


def convert(o, name, entry, *exports):
    text = run(sys.executable, os.path.join(HERE, 'objof.py'), o, entry, *exports)
    with open(path(name + '.obj'), 'w') as f:
        f.write(text)
    return path(name + '.obj')


def write(name, *args, status=0, runtime=True):
    """Both builds of the tool have to write the same bytes. Returns the path of the file."""
    out, files = path(name), {}
    for kind, tool in TOOLS.items():
        r = run(tool, 'write', out, *args, *(('-r', path('runtime.o')) if runtime else ()), status=None)
        if r[0] != status:
            raise AssertionError(f'write {name} {kind}: status {r[0]}\n{r[1]}{r[2]}')
        files[kind] = open(out, 'rb').read() if status == 0 else r[2]
    need(files[''] == files['.dbg'], name + ': the two builds of the tool disagree')
    if status:
        return files['']
    need(os.stat(out).st_mode & 0o777 == 0o755, 'mode of the file')
    clean(out)
    return out


def clean(p):
    """What the system says about a file."""
    File(p).check()
    run('codesign', '--verify', '--strict', p)
    out = run('dyld_info', '-validate_only', p)
    need(len(out.strip().split('\n')) == 1, out)
    need('malformed' not in run('otool', '-l', p) and run('objdump', '--macho', '--all-headers', p), 'load commands')


def both(f):
    for tool in TOOLS.values():
        f(tool)


# ---- programs ------------------------------------------------------------------------------------
CALLS = 'two three 5 0.841 1 2 3 4 5\n9731\n4950\n385\n25\n'


@case
def calls_of_the_system():
    o = module('calls.c', 'calls', 'demo')
    both(lambda tool: same(run(tool, 'run', '-o', o), CALLS + 'result 34\n'))
    p = write('calls', '-o', o)
    same(run(p, status=34), CALLS)
    f = File(p)
    f.info().same_as(o)
    need(f.libs == ['/usr/lib/libSystem.B.dylib'], 'libraries')
    need(os.path.getsize(p) < 60000, 'zeros do not belong into the file')
    names = [s[0] for s in f.syms]
    need('_demo' in names and '_helper' in names and '_rt_run' in names, 'names of functions')
    need('_rt_nobody' not in names and '_getpid' not in names, 'dead code of the runtime')
    q = write('calls-n', '-o', o, '-n')
    same(run(q, status=34), CALLS)
    need(not [s for s in File(q).syms if s[1] != 1], 'names were to be left out')


@case
def failed_checks():
    text = {'bad_index': '151\nerror: kind 1 at demo.rush:100:1, text0, left0 = 5, right = 5\n  called from sum, line L\n  called from bad_index, line L\n',
            'bad_leaf': '42\nerror: kind 2 at demo.rush:101:2, text1, left1 = 77, right = 7\n  called from bad_leaf, line L\n'}
    flags = ('-fno-omit-frame-pointer', '-mno-omit-leaf-frame-pointer')
    for entry in ('good', 'bad_index', 'bad_leaf'):
        o = module('trap.c', entry, entry, flags=flags)
        p = write(entry, '-o', o)
        File(p).info().same_as(o)
        if entry == 'good':
            both(lambda tool: same(run(tool, 'run', '-t', '3', '-o', o), '151\n42\nresult 7\n' * 3))
            same(run(p, status=7), '151\n42\n')
            continue
        for cmd, status in ((TOOLS[''], 'run', '-o', o), 3), ((TOOLS['.dbg'], 'run', '-o', o), 3), ((p,), 101):
            code, out, err = run(*cmd, status=None)
            need(code == status, f'status {code}')
            same(out + re.sub(r'line \d+', 'line L', err), text[entry])


def many_source(n):
    r = random.Random(5)
    out = ['typedef long i64; void rt_test_print(i64);', f'static i64 table[{n}];',
           'static const char *const names[] = {%s};' % ','.join(f'"name {i}"' for i in range(200)), 'i64 f0(i64 a, i64 b) { return a + b; }']
    for i in range(1, n):
        b, c = r.randrange(i), r.randrange(3, 99999)
        if i % 40 == 0:
            out.append(f'i64 f{i}(i64 a, i64 b) {{ table[{i}] += a; if ((a ^ b) & 64) return f{i - 40}(b, a) + table[{b}]; return a * {c} + (names[{i % 200}][5] ^ b); }}')
        else:
            out.append(f'i64 f{i}(i64 a, i64 b) {{ i64 t = table[{b}] + a * {c}; if (t > b) t -= f{i // 40 * 40}(b >> 1, t & 7); table[{i}] = t; return t ^ (b << {i % 13}); }}')
    out.append(f'i64 demo(void) {{ i64 s = 0; for (int i = 0; i < 100; i++) s += f{n - 1}(i, s & 1023) + f{n // 2}(s & 255, i); rt_test_print(s); return s & 127; }}')
    return '\n'.join(out)


@case
def ten_thousand_functions():
    with open(path('many.c'), 'w') as f:
        f.write(many_source(10000))
    run('clang', '-O2', '-fno-inline', '-fno-stack-protector', '-c', 'many.c', '-o', 'many.o')
    o = convert(path('many.o'), 'many', 'demo')
    out = run(TOOLS[''], 'run', '-o', o)
    same(run(TOOLS['.dbg'], 'run', '-o', o), out)
    number, result = re.match(r'(-?\d+)\nresult (\d+)\n$', out).groups()
    p = write('many', '-o', o)
    same(run(p, status=int(result)), number + '\n')
    f = File(p)
    f.check()
    f.info().same_as(o)
    need(len(f.starts) > 10000 and sum(s[0].startswith('_f') for s in f.syms) >= 10000, 'functions')


@case
def names_of_the_runtime_and_of_the_program():
    """The program exports a function called write: the runtime still reaches the one of the system."""
    with open(path('own.c'), 'w') as f:
        f.write('typedef long i64; void rt_test_print(i64); i64 write(i64 x) { return x + 1; }\n'
                'i64 demo(void) { rt_test_print(write(41)); return 5; }')
    run('clang', '-O2', '-fno-inline', '-Wno-everything', '-c', 'own.c', '-o', 'own.o')
    o = convert(path('own.o'), 'own', 'demo', 'write')
    both(lambda tool: same(run(tool, 'run', '-o', o), '42\nresult 5\n'))
    p = write('own', '-o', o)
    same(run(p, status=5), '42\n')
    need('_write' in run('dyld_info', '-exports', p), 'the export')


@case
def session():
    """Several programs in memory, each calls the one in front of it."""
    files = []
    for i, (text, exports) in enumerate([
            ('i64 count; i64 first(i64 x) { count += x; return count; } i64 demo(void) { rt_test_print(first(1)); return 10; }', ['first']),
            ('i64 first(i64); i64 second(i64 x) { return first(x) * 100; } i64 demo(void) { rt_test_print(second(2)); return 20; }', ['second']),
            ('i64 first(i64); i64 second(i64); i64 demo(void) { rt_test_print(second(3) + first(1)); return 30; }', [])]):
        with open(path(f's{i}.c'), 'w') as f:
            f.write('typedef long i64; void rt_test_print(i64); ' + text)
        run('clang', '-O2', '-fno-inline', '-c', f's{i}.c', '-o', f's{i}.o')
        files.append(convert(path(f's{i}.o'), f's{i}', 'demo', *exports))
    # Down the list, then back: every program runs twice but the last one, which runs again too
    want = '1\nresult 10\n300\nresult 20\n607\nresult 30\n1011\nresult 30\n1300\nresult 20\n14\nresult 10\n'
    both(lambda tool: same(run(tool, 'session', *files), want))


@case
def damaged_programs():
    """Mistakes of the caller are told, not run."""
    o = module('calls.c', 'errors', 'demo')
    with open(path('want.c'), 'w') as f:
        f.write('long nowhere(long), nothing(void); long demo(void) { return nowhere(1) + nothing(); }')
    run('clang', '-O2', '-c', 'want.c', '-o', 'want.o')
    w = convert(path('want.o'), 'want', 'demo')
    missing = 'nobody defines _nowhere, asked for by the program, _nothing, asked for by the program\n'
    for tool in TOOLS.values():
        need(run(tool, 'run', '-o', w, status=None) == (2, '', missing), 'missing symbols in memory')
    same(write('want', '-o', w, status=1), missing)
    need('_rt_start' in write('bare', '-o', o, status=1, runtime=False), 'a program without a runtime')
    lines = open(o).read().split('\n')
    with open(path('noentry.obj'), 'w') as f:
        f.write('\n'.join(x for x in lines if not x.startswith('entry')))
    same(write('noentry', '-o', path('noentry.obj'), status=1), 'the program has no entry\n')
    same(write('a/b/c', '-o', o, status=1), f'cannot make a file next to {path("a/b/c")}\n')
    same(write('.', '-o', o, status=1).replace(WORK, ''), 'cannot write /.\n')
    need(not [x for x in os.listdir(WORK) if x.startswith('..')], 'files left behind')


# ---- object files --------------------------------------------------------------------------------
@case
def files_of_a_c_compiler():
    a, b = compile('parts_a.c', 'parts_a.o'), compile('parts_b.c', 'parts_b.o', '-fcommon')
    run('clang', a, b, '-o', 'parts-ref', '-Wl,-dead_strip,-U,_absent')
    p = write('parts', '-f', a, '-f', b, runtime=False)
    got, want = run(p, 'x', status=None), run(path('parts-ref'), 'x', status=None)
    need(got == want and got[0] == 44 and 'weak 2' in got[1], f'{got}\n{want}')
    need(not [s for s in File(p).syms if 'nobody' in s[0] or 'undefined' in s[0]], 'dead code')
    same(write('dead', '-f', b, status=1, runtime=False), 'nobody defines _main, asked for by the program\n')
    # An archive gives only what is asked for: its first member would define main twice
    with open(path('twice.c'), 'w') as f:
        f.write('int main(void) { return 1; } int unasked;')
    run('clang', '-c', 'twice.c', '-o', 'twice.o')
    if os.path.exists(path('parts.a')):
        os.remove(path('parts.a'))
    run('ar', 'rc', 'parts.a', 'twice.o', 'parts_b.o')
    need(run(write('parts', '-f', a, '-f', path('parts.a'), runtime=False), 'x', status=None) == got, 'archive')
    text = write('twice', '-f', a, '-f', b, '-f', path('twice.o'), status=1, runtime=False)
    same(text.replace(WORK, ''), '_main is defined twice: by /parts_a.o and by /twice.o\n')


@case
def every_kind_of_reference():
    a, b = compile('odd.S', 'odd.o'), compile('odd2.S', 'odd2.o')
    run('clang', a, b, '-o', 'odd-ref', '-Wl,-undefined,dynamic_lookup')
    want = run(path('odd-ref'), status=9)
    p = write('odd', '-f', a, '-f', b, runtime=False)
    same(run(p, status=9), want)
    need(not [s for s in File(p).syms if s[0] in ('_unused', '_does_not_exist')], 'dead code')


@case
def address_of_a_cell():
    """An address of eight bytes of the cell of a symbol, which the linker of the system refuses."""
    with open(path('cell.S'), 'w') as f:
        f.write('.data\n.p2align 3\n_cell: .quad _puts@GOT\n.text\n.p2align 2\n.globl _main\n_main:\n  stp x29, x30, [sp, #-16]!\n'
                '  adrp x9, _cell@PAGE\n  ldr x9, [x9, _cell@PAGEOFF]\n  ldr x9, [x9]\n  adrp x0, Ltext@PAGE\n  add x0, x0, Ltext@PAGEOFF\n  blr x9\n'
                '  mov w0, #4\n  ldp x29, x30, [sp], #16\n  ret\n.cstring\nLtext: .asciz "through a cell"\n.subsections_via_symbols\n')
    run('clang', '-c', 'cell.S', '-o', 'cell.o')
    same(run(write('cell', '-f', path('cell.o'), runtime=False), status=4), 'through a cell\n')


@case
def wrong_kinds_of_files():
    """Files somebody may name by mistake are refused with a reason."""
    with open(path('m.c'), 'w') as f:
        f.write('int main(void) { return 0; }')
    for name, flags in ('w-x86.o', ('-arch', 'x86_64')), ('w-lto.o', ('-flto',)), ('w-good.o', ()), ('w-ios.o', ('-target', 'arm64-apple-ios17')), ('w-both.o', ('-arch', 'arm64', '-arch', 'x86_64')):
        run('clang', *flags, '-c', 'm.c', '-o', name)
    good = open(path('w-good.o'), 'rb').read()
    for name, data in ('w-empty.o', b''), ('w-text.o', b'int main(void) { return 0; } // the source'), ('w-cut.o', good[:200]):
        open(path(name), 'wb').write(data)
    run('clang', 'w-good.o', '-o', 'w-program')
    for name, why in {'w-x86.o': 'is made for another processor', 'w-lto.o': 'is not an object file for this processor', 'w-ios.o': 'is made for another system than macOS',
                      'w-empty.o': 'is too short for an object file', 'w-text.o': 'is not an object file for this processor', 'w-cut.o': 'is damaged: the load commands do not fit',
                      'w-program': 'is a Mach-O file but not an object file'}.items():
        same(write('wrong', '-f', path(name), status=1, runtime=False), f'{path(name)}: {why}\n')
    run(write('w-out', '-f', path('w-both.o'), runtime=False))


@case
def object_files_in_memory():
    """The same files next to a program that runs in memory; there are no thread variables there."""
    a, b = compile('odd.S', 'odd-m.o', '-DMEMORY'), compile('odd2.S', 'odd2-m.o')
    with open(path('host.c'), 'w') as f:
        f.write('int odd_main(void); int fflush(void *); long demo(void) { long r = odd_main(); fflush(0); return r; }')
    run('clang', '-O2', '-c', 'host.c', '-o', 'host.o')
    o = convert(path('host.o'), 'host', 'demo')
    run('clang', '-DMEMORY', os.path.join(HERE, 'odd.S'), os.path.join(HERE, 'odd2.S'), 'host.o', '-x', 'c', '-', '-o', 'odd-m-ref', '-Wl,-undefined,dynamic_lookup,-e,_demo')
    want = run(path('odd-m-ref'), status=9)
    both(lambda tool: same(run(tool, 'run', '-o', o, '-f', a, '-f', b), want + 'result 9\n'))
    p = write('host', '-o', o, '-f', a, '-f', b)
    same(run(p, status=9), want)
    a = compile('odd.S', 'odd-t.o', '-DMEMORY', '-DTHREADS')
    for tool in TOOLS.values():
        need('thread variables' in run(tool, 'run', '-o', o, '-f', a, '-f', b, status=None)[2], 'thread variables')


def same_frames(ours, theirs):
    """The tables for exceptions say the same about every function both files have."""
    a, b = File(ours), File(theirs)
    x, y = a.unwind(), b.unwind()
    where = {s[0]: s[4] for s in b.syms if s[1] != 1}
    both = [s for s in a.syms if s[1] != 1 and s[0] in where and a.secs[s[2] - 1]['name'] == '__text']
    need(len(both) > 5, 'functions to compare')
    for s in both:
        same('%x' % a.unwind_of(s[4], x), '%x' % b.unwind_of(where[s[0]], y), 'frame of ' + s[0])


@case
def exceptions_of_cpp():
    src = os.path.join(HERE, 'exceptions.cpp')
    run('clang++', '-std=c++20', '-O2', '-c', src, '-o', 'ex1.o')
    run('clang++', '-std=c++20', '-O1', '-DSECOND', '-c', src, '-o', 'ex2.o')
    run('clang++', 'ex1.o', 'ex2.o', '-o', 'ex-ref', '-Wl,-dead_strip')
    want = run(path('ex-ref'), status=6)
    need('left deep\nleft middle\ncaught too large: 10\n' in want and 'caught -7\n' in want, want)
    p = write('ex', '-f', path('ex1.o'), '-f', path('ex2.o'), '-l', 'c++', runtime=False)
    same(run(p, status=6), want)
    same_frames(p, path('ex-ref'))


@case
def objects_of_objective_c():
    """Calls of methods through routines the linker makes, as clang wants it, and without them."""
    libs = ('-l', 'objc', '-l', 'Foundation', '-l', 'CoreFoundation')
    for name, flags in ('objects', ()), ('objects-old', ('-fno-objc-msgsend-selector-stubs',)):
        o = path(name + '.o')
        run('clang', '-O2', '-c', os.path.join(HERE, 'objects.m'), '-o', o, *flags)
        run('clang', o, '-o', name + '-ref', '-framework', 'Foundation', '-Wl,-dead_strip')
        p = write(name, '-f', o, *libs, runtime=False)
        same(run(p, status=12), run(path(name + '-ref'), status=12))
        same(run(p, status=12), 'cat x3 4\nabab\n6 1\ncaught NSRangeException\n')
        same_frames(p, path(name + '-ref'))
    need('_objc_msgSend$twice' in [s[0] for s in File(path('objects')).syms], 'routines for selectors')
    with open(path('calls-objects.c'), 'w') as f:
        f.write('int main(void); long demo(void) { return main(); }')
    run('clang', '-c', 'calls-objects.c', '-o', 'calls-objects.o')
    o = convert(path('calls-objects.o'), 'calls-objects', 'demo')
    for tool in TOOLS.values():
        need('is Objective-C' in run(tool, 'run', '-o', o, '-f', path('objects.o'), *libs, status=None)[2], 'refused in memory')


@case
def thousands_of_frames():
    """More functions than one page of the table holds, and a program of the module next to them."""
    with open(path('frames.cpp'), 'w') as f:
        f.write('#include <cstdio>\nextern "C" int puts(const char *); int sink; struct G { int x; ~G() { sink += x; } };\n')
        for i in range(2000):
            f.write(f'__attribute__((noinline)) int f{i}(int x) {{ G g{{{i}}}; ' + (f'return f{i - 1}(x) + {i % 7}; }}\n' if i else 'if (x == 3) throw x; return x; }\n'))
        f.write('int main() { int a = f1999(1), b = 0; try { f1999(3); } catch (int e) { b = e; } printf("%d %d %d\\n", a, b, sink); return 0; }\n')
    run('clang++', '-O1', '-fno-optimize-sibling-calls', '-c', 'frames.cpp', '-o', 'frames.o')
    run('clang++', 'frames.o', '-o', 'frames-ref', '-Wl,-dead_strip')
    p = write('frames', '-f', path('frames.o'), '-l', 'c++', runtime=False)
    same(run(p), run(path('frames-ref')))
    need(len(File(p).unwind()) > 2000, 'rows')
    same_frames(p, path('frames-ref'))


# ---- libraries -----------------------------------------------------------------------------------
@case
def library_of_a_program():
    o = module('plugin.c', 'plugin', 'plug_calls', 'plug_add', 'plug_adder', 'plug_calls')
    p = write('libplugin.dylib', '-d', '-i', '@rpath/libplugin.dylib', '-o', o)
    out = run('dyld_info', '-exports', p)
    same(sorted(re.findall(r'\s(_\w+)', out)), ['_plug_add', '_plug_adder', '_plug_calls'])
    File(p).info().same_as(o)
    # clang links it like any other, dlopen finds it, and our own linker as well
    user = compile('user.c', 'user.o')
    run('clang', user, p, '-o', 'user-ref', '-Wl,-rpath,@executable_path')
    want = '22 42\n2\n1 1 1\n'
    same(run(path('user-ref'), p, status=33), want)
    q = write('user', '-f', user, '-l', p, '-p', '@executable_path', runtime=False)
    same(run(q, p, status=33), want)
    need(File(q).libs == ['/usr/lib/libSystem.B.dylib', '@rpath/libplugin.dylib'], 'libraries')


@case
def library_of_object_files():
    b = compile('parts_b.c', 'lib_b.o')
    p = write('libparts.dylib', '-d', '-i', path('libparts.dylib'), '-f', b, runtime=False, status=1)
    need('_undefined_thing' in p, 'a library keeps everything it exports')
    b = compile('parts_b.c', 'lib_b.o', '-Dundefined_thing=abs')
    p = write('libparts.dylib', '-d', '-i', path('libparts.dylib'), '-f', b, runtime=False)
    a = compile('parts_a.c', 'lib_a.o')
    run('clang', a, p, '-o', 'uses-ref', '-Wl,-U,_absent')
    want = run(path('uses-ref'), 'x', status=None)
    q = write('uses', '-f', a, '-l', p, runtime=False)
    need(run(q, 'x', status=None) == want and want[0] == 44 and 'thread 42 2 1005' in want[1], str(want))


@case
def frameworks():
    with open(path('gpu.c'), 'w') as f:
        f.write('#include <CoreFoundation/CoreFoundation.h>\n#include <stdio.h>\n#include <zlib.h>\nvoid *MTLCopyAllDevices(void);\n'
                'int main(void) { CFStringRef s = CFSTR("constant"); printf("%ld %d %d\\n", CFStringGetLength(s), MTLCopyAllDevices() != 0, crc32(0, (const Bytef *)"abc", 3) == 0x352441c2); return 0; }')
    run('clang', '-O2', '-c', 'gpu.c', '-o', 'gpu.o')
    p = write('gpu', '-f', path('gpu.o'), '-l', 'CoreFoundation', '-l', 'Metal.framework', '-l', 'z', runtime=False)
    same(run(p), '8 1 1\n')
    text = run('dyld_info', '-fixups', p)
    for x in 'CoreFoundation/_CFStringGetLength', 'Metal/_MTLCopyAllDevices', 'libz/_crc32', 'libSystem/_printf':
        need(x in text, x + ' is bound to another library')
    same(write('none', '-f', path('gpu.o'), '-l', 'NoSuchThing', status=1, runtime=False), 'there is no library NoSuchThing for this processor\n')


# ---- the rest ------------------------------------------------------------------------------------
@case
def writing_is_atomic():
    """A program that runs may be written anew: it keeps its file, the next start gets the new one."""
    a, b = module('calls.c', 'atomic1', 'demo'), module('trap.c', 'atomic2', 'good')
    p = write('atomic', '-o', a)
    before = os.stat(p).st_ino
    write('atomic', '-o', b)
    need(os.stat(p).st_ino != before, 'the old file was changed')
    same(run(p, status=7), '151\n42\n')
    need(not [x for x in os.listdir(WORK) if x.startswith('atomic.')], 'files left behind')


@case
def tools_of_the_system():
    """strip and codesign change a copy, which runs afterwards; atos and the debugger know the functions."""
    o = module('calls.c', 'tools', 'demo')
    p = write('tools', '-o', o)
    for cmd in ('strip', '-x'), ('codesign', '-f', '-s', '-'):
        q = path('tools-' + cmd[0])
        shutil.copy(p, q)
        run(*cmd, q)
        same(run(q, status=34), CALLS)
        run('codesign', '--verify', '--strict', q)
    places = [f'{s[4]:#x}' for s in File(p).syms if s[0] in ('_demo', '_helper', '_rt_run')]
    same(sorted(run('atos', '-o', p, *places).split('\n')[:-1]), ['demo (in tools) + 0', 'helper (in tools) + 0', 'rt_run (in tools) + 0'], 'atos')
    out = run('lldb', '-b', '-o', 'b helper', '-o', 'run', '-o', 'bt', '-o', 'image lookup -n many', p, status=None)[1]
    for x in 'tools`helper', 'tools`demo', 'tools`rt_run', 'tools`rt_start', 'Summary: tools`many':
        need(x in out, x + ' is missing:\n' + out[-1500:])


@case
def digests():
    run('clang', '-O2', '-Wno-everything', os.path.join(HERE, 'sha_test.c'), os.path.join(ROOT, 'tools', 'sha256_arm64.S'), '-o', 'sha_test')
    need(' 0 bad' in run(path('sha_test')), 'digests')


def fuzz(seed, times, *files):
    """Links damaged copies for a file, a library or the memory; the build with checks must not stop."""
    out = run(TOOLS['.dbg'], 'fuzz', str(seed), str(times), *files)
    need(re.match(rf'{times} damaged files, linked in spite of it \d+\n$', out), out)


@case
def damaged_object_files():
    compile('parts_a.c', 'fuzz_a.o'), compile('parts_b.c', 'fuzz_b.o'), compile('odd.S', 'fuzz_o.o'), compile('odd2.S', 'fuzz_p.o')
    fuzz(1, 4000, 'fuzz_a.o', 'fuzz_b.o')
    fuzz(2, 4000, 'fuzz_o.o', 'fuzz_p.o')


@case
def damaged_objects_with_exceptions():
    run('clang++', '-std=c++20', '-O2', '-c', os.path.join(HERE, 'exceptions.cpp'), '-o', 'fuzz_x.o')
    run('clang', '-O2', '-c', os.path.join(HERE, 'objects.m'), '-o', 'fuzz_m.o')
    fuzz(5, 1500, 'fuzz_x.o', '-l', 'c++')
    fuzz(6, 1500, 'fuzz_m.o', '-l', 'objc', '-l', 'Foundation', '-l', 'CoreFoundation')


@case
def damaged_archives_and_libraries():
    compile('parts_a.c', 'fuzz_c.o'), compile('parts_b.c', 'fuzz_d.o'), compile('odd2.S', 'fuzz_e.o')
    for x in 'fuzz.a', 'fuzz.dylib':
        if os.path.exists(path(x)):
            os.remove(path(x))
    run('ar', 'rc', 'fuzz.a', 'fuzz_d.o', 'fuzz_e.o')
    run('clang', '-dynamiclib', 'fuzz_d.o', '-o', 'fuzz.dylib', '-Wl,-undefined,dynamic_lookup')
    fuzz(3, 4000, 'fuzz_c.o', 'fuzz.a')
    fuzz(4, 4000, 'fuzz_c.o', 'fuzz.dylib')


def main():
    words = sys.argv[1:]
    os.makedirs(WORK, exist_ok=True)
    run('clang', '-c', os.path.join(HERE, 'runtime.S'), '-o', 'runtime.o')
    chosen = [f for f in CASES if not words or any(w in f.__name__ for w in words)]
    start, bad = time.time(), 0

    def one(f):
        try:
            f()
        except Exception as e:
            return e
    with ThreadPoolExecutor(4) as pool:
        for f, e in zip(chosen, pool.map(one, chosen)):
            print(('ok    ' if e is None else 'WRONG ') + f.__name__.replace('_', ' ') + ('' if e is None else f': {type(e).__name__} {e}'))
            bad += e is not None
    print(f'{len(chosen) - bad} of {len(chosen)} cases passed in {time.time() - start:.1f} s')
    return bad != 0


sys.exit(main())
