#!/usr/bin/env python3
"""Every encoder of compiler/x64enc.r against clang: the same instructions as text and as bytes.
usage: encoders.py   (from the root of the repository; writes to build/)"""
import os, random, re, subprocess, sys

random.seed(7)
cases = []                                          # (statements that write the bytes to o, assembler text)
R64 = 'rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15'.split()
R32 = 'eax ecx edx ebx esp ebp esi edi'.split() + [f'r{i}d' for i in range(8, 16)]
R16 = 'ax cx dx bx sp bp si di'.split() + [f'r{i}w' for i in range(8, 16)]
R8 = 'al cl dl bl spl bpl sil dil'.split() + [f'r{i}b' for i in range(8, 16)]
FILES = {'q': R64, 'd': R32, 'w': R16, 'b': R8, 'x': [f'xmm{i}' for i in range(16)], 'y': [f'ymm{i}' for i in range(16)]}
SIZES = {1: 'byte', 2: 'word', 4: 'dword', 8: 'qword', 16: 'xmmword', 32: 'ymmword'}
CC = ['o', 'no', 'b', 'ae', 'e', 'ne', 'be', 'a', 's', 'ns', 'p', 'np', 'l', 'ge', 'le', 'g']


def add(code, text): cases.append((code, text))
def pick(high=None): return random.randrange(16) if high is None else random.randrange(8) + 8 * high
def number(x): return f'0 - {-x}' if x < 0 else str(x)


def address(size, base=None, index=None, scale=0, disp=0, rip=0):
    """the text of an address and the call that fills it in"""
    if rip: text = f'rip + {disp}'
    else:
        parts = ([R64[base]] if base is not None else []) + ([f'{1 << scale}*{R64[index]}'] if index is not None else [])
        text = ' + '.join(parts + ([str(disp)] if disp or not parts else []))
    call = f'at(a, {number(-1 if base is None else base)}, {number(-1 if index is None else index)}, {scale}, {number(disp)}, {rip})'
    return f'{SIZES[size]} ptr [{text}]', call


def addresses(size):
    for base in range(16):
        for disp in (0, 8, -128, 127, 128, -129, 1 << 20): yield address(size, base, disp=disp)
        index = random.choice([i for i in range(16) if i != 4])
        for scale in range(4): yield address(size, base, index, scale, random.choice([0, 64, 4096]))
    for index in [i for i in range(16) if i != 4]: yield address(size, None, index, random.randrange(1, 4), 40)
    yield address(size, disp=0x1000)
    yield address(size, disp=0x12345, rip=1)


def some_address(size, turn):
    if turn == 0: return address(size, pick(0), disp=random.choice([0, 16]))
    if turn == 1: return address(size, pick(1), disp=300)
    if turn == 2: return address(size, pick(1), random.choice([0, 1, 9, 12, 15]), random.randrange(4), 24)
    return address(size, disp=0x40, rip=1)


def form(word, text, r=None, v=None, m=None, size=0, imm=None, a=None, commutes=False, regs=True):
    """one word: with registers in all halves of the files, and with memory of so many bytes"""
    fields = {'r': r, 'v': v, 'a': a}
    fixed = imm if imm is None or isinstance(imm, (list, tuple)) else [imm]
    for turn in range(8 if regs and m else 0):
        k = {n: pick(turn >> i & 1) for i, n in enumerate('rvm')}
        k['a'] = pick()
        if not v: k['v'] = 0
        if commutes and k['m'] >= 8 and k['v'] < 8: continue            # clang exchanges the two
        i = random.choice(fixed) if fixed else 0
        t = {n: FILES[f][k[n]] for n, f in fields.items() if f}
        t['m'] = FILES[m][k['m']]
        tail = f'; xe_number(o, w, {number(i)})' if fixed else f'; put(o, {k["a"]} * 16)' if a else ''
        add(f'w = {word}; xe_rr(o, w, {k["r"]}, {k["v"]}, {k["m"]}){tail}', text.format(i=i, **t))
    for turn in range(4 if size else 0):
        k = {n: pick(turn & 1) for n in 'rva'}
        if not v: k['v'] = 0
        i = random.choice(fixed) if fixed else 0
        where, call = some_address(size, turn)
        tail = f'; xe_number(o, w, {number(i)})' if fixed else f'; put(o, {k["a"]} * 16)' if a else ''
        # clang counts the address relative to rip from the end of the four bytes, as we do
        add(f'w = {word}; {call}; xe_rm(o, w, {k["r"]}, {k["v"]}, a){tail}', text.format(i=i, m=where, **{n: FILES[f][k[n]] for n, f in fields.items() if f}))


IMM8, IMM32 = [0, 1, 5, 127, -128, -1], [128, 1000, -129, 0x7fffffff, -0x80000000]


def integers():
    ops = ['add', 'or', 'adc', 'sbb', 'and', 'sub', 'xor', 'cmp']
    for sf, g in ((0, 'd'), (1, 'q')):
        size = 4 + 4 * sf
        for op, name in enumerate(ops):
            form(f'xw_alu({op}, {sf})', f'{name} {{r}}, {{m}}', r=g, m=g, size=size)
            form(f'xw_alu({op}, {sf}) - 2', f'{name} {{m}}, {{r}}', r=g, size=size)
            for x in IMM8 + IMM32:
                for r in (0, pick(0), pick(1)): add(f'xe_alu_imm(o, {op}, {sf}, {r}, {number(x)})', f'{name} {FILES[g][r]}, {x}')
                where, call = some_address(size, random.randrange(3))
                add(f'w = xw_alu_imm({op}, {sf}, {number(x)}); {call}; xe_rm(o, w, 0, 0, a); xe_number(o, w, {number(x)})', f'{name} {where}, {x}')
        form(f'XW_TEST() + {sf} * XW_W()', 'test {m}, {r}', r=g, m=g, size=size)
        form(f'XW_MOV() + {sf} * XW_W()', 'mov {r}, {m}', r=g, m=g, size=size)
        form(f'XW_MOVS() + {sf} * XW_W()', 'mov {m}, {r}', r=g, m=g, size=size)
        form(f'XW_ZX8() + {sf} * XW_W()', 'movzx {r}, {m}', r=g, m='b', size=1)
        form(f'XW_ZX16() + {sf} * XW_W()', 'movzx {r}, {m}', r=g, m='w', size=2)
        form(f'XW_SX8() + {sf} * XW_W()', 'movsx {r}, {m}', r=g, m='b', size=1)
        form(f'XW_SX16() + {sf} * XW_W()', 'movsx {r}, {m}', r=g, m='w', size=2)
        form(f'XW_IMUL() + {sf} * XW_W()', 'imul {r}, {m}', r=g, m=g, size=size)
        for w, name in (('POPCNT', 'popcnt'), ('TZCNT', 'tzcnt'), ('LZCNT', 'lzcnt')):
            form(f'XW_{w}() + {sf} * XW_W()', name + ' {r}, {m}', r=g, m=g, size=size)
        form(f'XW_MOVBE() + {sf} * XW_W()', 'movbe {r}, {m}', r=g, size=size)
        form(f'XW_MOVBES() + {sf} * XW_W()', 'movbe {m}, {r}', r=g, size=size)
        form(f'XW_BT() + {sf} * XW_W()', 'bt {m}, {r}', r=g, m=g)
        for c, cc in enumerate(CC): form(f'XW_CMOV() + {c} + {sf} * XW_W()', f'cmov{cc} {{r}}, {{m}}', r=g, m=g, size=size)
        form(f'XW_ANDN() + {sf} * XW_W()', 'andn {r}, {v}, {m}', r=g, v=g, m=g, size=size)
        for w in ('BZHI', 'SHLX', 'SARX', 'SHRX'): form(f'XW_{w}() + {sf} * XW_W()', w.lower() + ' {r}, {m}, {v}', r=g, v=g, m=g, size=size)
        form(f'XW_MULX() + {sf} * XW_W()', 'mulx {r}, {v}, {m}', r=g, v=g, m=g, size=size)
        form(f'XW_RORX() + {sf} * XW_W()', 'rorx {r}, {m}, {i}', r=g, m=g, size=size, imm=[1, 7, 31])
        for w in ('BLSR', 'BLSI', 'BLSMSK'): form(f'XW_{w}() + {sf} * XW_W()', w.lower() + ' {v}, {m}', v=g, m=g, size=size)
        form(f'XW_SHLD() + {sf} * XW_W()', 'shld {m}, {r}, {i}', r=g, m=g, imm=[1, 13, 31])
        form(f'XW_XADD() + {sf} * XW_W()', 'xadd {m}, {r}', r=g, size=size)
        form(f'XW_CMPXCHG() + {sf} * XW_W()', 'cmpxchg {m}, {r}', r=g, size=size)
        form(f'XW_XCHG() + {sf} * XW_W()', 'xchg {m}, {r}', r=g, size=size)
        for w, name in (('NOT', 'not'), ('NEG', 'neg'), ('MUL', 'mul'), ('IMULH', 'imul'), ('DIV', 'div'), ('IDIV', 'idiv')):
            form(f'XW_{w}() + {sf} * XW_W()', name + ' {m}', m=g, size=size)
        for op, name in ((0, 'rol'), (1, 'ror'), (4, 'shl'), (5, 'shr'), (7, 'sar')):
            form(f'xw_shift_cl({op}, {sf})', name + ' {m}, cl', m=g, size=size)
            for k in (1, 2, 31, 31 + 32 * sf):
                for r in (0, 5, 12): add(f'xe_shift_imm(o, {op}, {sf}, {r}, {k})', f'{name} {FILES[g][r]}, {k}')
                form(f'xw_shift_imm({op}, {sf}, {k})', f'{name} {{m}}, {{i}}', size=size, imm=k)
        for op, name in ((4, 'bt'), (5, 'bts'), (6, 'btr'), (7, 'btc')): form(f'xw_bit({op}, {sf})', name + ' {m}, {i}', m=g, size=size, imm=[0, 31, 63 if sf else 17])
        for x in IMM8 + IMM32:
            for r in (0, 3, 6, 9, 13): add(f'xe_test_imm(o, 0, {r}, {number(x)})' if x < 0 or not sf else f'xe_test_imm(o, 1, {r}, {x})', f'test {(R8 if 0 <= x < 128 else R32)[r]}, {x}')
            if x < 0: add(f'xe_test_imm(o, 1, 0, {number(x)})', f'test rax, {x}'); add(f'xe_test_imm(o, 1, 11, {number(x)})', f'test r11, {x}')
            d, n = pick(), pick()
            add(f'xe_imul_imm(o, {sf}, {d}, {n}, {number(x)})', f'imul {FILES[g][d]}, {FILES[g][n]}, {x}')
            where, call = some_address(size, random.randrange(4))
            add(f'w = xw_imul_imm({sf}, {number(x)}); {call}; xe_rm(o, w, {d}, 0, a); xe_number(o, w, {number(x)})', f'imul {FILES[g][d]}, {where}, {x}')
            for w, name in (('MOV', 'mov'), ('TEST', 'test')):
                where, call = some_address(size, random.randrange(4))
                add(f'w = XW_{w}_IMM() + {sf} * XW_W(); {call}; xe_rm(o, w, 0, 0, a); xe_number(o, w, {number(x)})', f'{name} {where}, {x}')
        for r in range(16): add(f'xe_bswap(o, {sf}, {r})', f'bswap {FILES[g][r]}'); add(f'xe_mov(o, {sf}, {r}, {15 - r})', f'mov {FILES[g][r]}, {FILES[g][15 - r]}')
        add(f'xe_cqo(o, {sf})', ['cdq', 'cqo'][sf])
    form('XW_SX32()', 'movsxd {r}, {m}', r='q', m='d', size=4)
    form('XW_CMPB()', 'cmp {r}, {m}', r='b', size=1)
    form('XW_CMPB() - 2', 'cmp {m}, {r}', r='b', size=1)
    form('XW_CMPW()', 'cmp {r}, {m}', r='w', size=2)
    form('XW_TESTB()', 'test {m}, {r}', r='b', m='b', size=1)
    form('XW_MOVSB()', 'mov {m}, {r}', r='b', m='b', size=1)
    form('XW_MOVSW()', 'mov {m}, {r}', r='w', size=2)
    form('XW_CMPB_IMM()', 'cmp {m}, {i}', size=1, imm=IMM8)
    form('XW_CMPW_IMM()', 'cmp {m}, {i}', size=2, imm=[1000, 300, -500])
    form('XW_CMPW_IMM8()', 'cmp {m}, {i}', size=2, imm=IMM8)
    form('XW_TESTB_IMM()', 'test {m}, {i}', size=1, imm=IMM8)
    form('XW_MOVB_IMM()', 'mov {m}, {i}', size=1, imm=IMM8)
    form('XW_MOVW_IMM()', 'mov {m}, {i}', size=2, imm=[0, 1000, 32767])
    form('XW_PREFETCH()', 'prefetcht0 {m}', size=1)
    for w, name in (('PUSHM', 'push'), ('POPM', 'pop'), ('CALLM', 'call'), ('JMPM', 'jmp')): form(f'XW_{w}()', name + ' {m}', m='q' if w in ('CALLM', 'JMPM') else None, size=8)
    for c, cc in enumerate(CC): form(f'xw_set({c})', f'set{cc} {{m}}', m='b', size=1)
    for r in range(16):
        add(f'xe_push(o, {r})', f'push {R64[r]}'); add(f'xe_pop(o, {r})', f'pop {R64[r]}')
        if r: add(f'xe_xchg(o, {r}, {15 - r})', f'xchg {R64[r]}, {R64[15 - r]}') if r != 15 else 0
        for x in (0, 1, 0x7fffffff, 0x80000000, 0xffffffff):
            if r in (0, 5, 10): add(f'xe_mov_imm(o, {r}, {x})', f'mov {R32[r]}, {x}')
        if r in (0, 5, 10):
            for x in (-1, -0x80000000): add(f'xe_mov_imm(o, {r}, {number(x)})', f'mov {R64[r]}, {x}')
            for x in (0x100000000, 0x123456789ABCDEF, -0x80000001): add(f'xe_mov_imm(o, {r}, {number(x)})', f'movabs {R64[r]}, {x}')
    for x in (0, -1, 127, -128, 128, 100000): add(f'xe_push_imm(o, {number(x)})', f'push {x}')
    for name in ('ret', 'ud2', 'mfence', 'vzeroupper'): add(f'xe_{name}(o)', name)
    for where, call in addresses(8): add(f'w = XW_LEA() + XW_W(); {call}; xe_rm(o, w, {(r := pick())}, 0, a)', f'lea {R64[r]}, {where[10:]}')


def floats():
    for ty, (s, p, size) in enumerate([('ss', 'ps', 4), ('sd', 'pd', 8)]):
        for w in ('SQRT', 'ADD', 'MUL', 'SUB', 'MIN', 'DIV', 'MAX'):
            form(f'xw_fop(XF_{w}(), {ty})', f'v{w.lower()}{s} {{r}}, {{v}}, {{m}}', r='x', v='x', m='x', size=size)
            if w == 'SQRT':
                for l, f in enumerate('xy'): form(f'xw_fvec1(XF_SQRT(), {ty}) + {l} * XW_L()', f'vsqrt{p} {{r}}, {{m}}', r=f, m=f, size=16 << l)
                continue
            for l, f in enumerate('xy'): form(f'xw_fvec(XF_{w}(), {ty}) + {l} * XW_L()', f'v{w.lower()}{p} {{r}}, {{v}}, {{m}}', r=f, v=f, m=f, size=16 << l, commutes=w in ('ADD', 'MUL'))
        for w in ('AND', 'ANDN', 'OR', 'XOR'):
            for l, f in enumerate('xy'): form(f'xw_fvec(XF_{w}(), {ty}) + {l} * XW_L()', f'v{w.lower()}{p} {{r}}, {{v}}, {{m}}', r=f, v=f, m=f, size=16 << l, commutes=w != 'ANDN')
        form(f'xw_fload({ty})', f'vmov{s} {{r}}, {{m}}', r='x', size=size)
        form(f'xw_fstore({ty})', f'vmov{s} {{m}}, {{r}}', r='x', size=size)
        form(f'xw_ucomi({ty})', f'vucomi{s} {{r}}, {{m}}', r='x', m='x', size=size)
        form(f'xw_round({ty})', f'vround{s} {{r}}, {{v}}, {{m}}, {{i}}', r='x', v='x', m='x', size=size, imm=[8, 9, 10, 11])
        form(f'xw_cmpf({ty})', f'vcmp{s} {{r}}, {{v}}, {{m}}, {{i}}', r='x', v='x', m='x', size=size, imm=[0, 1, 2, 3, 4, 13, 14])
        for l, f in enumerate('xy'):
            form(f'xw_roundv({ty}) + {l} * XW_L()', f'vround{p} {{r}}, {{m}}, {{i}}', r=f, m=f, size=16 << l, imm=[8, 9, 10, 11])
            form(f'xw_cmpfv({ty}) + {l} * XW_L()', f'vcmp{p} {{r}}, {{v}}, {{m}}, {{i}}', r=f, v=f, m=f, size=16 << l, imm=[1, 2, 13, 14])
            form(f'xw_blendf({ty}) + {l} * XW_L()', f'vblendv{p} {{r}}, {{v}}, {{m}}, {{a}}', r=f, v=f, m=f, a=f, size=16 << l)
            form(f'xw_movmsk({ty}) + {l} * XW_L()', f'vmovmsk{p} {{r}}, {{m}}', r='d', m=f)
        for op, name in enumerate(['madd', 'msub', 'nmadd', 'nmsub']):
            for k, order in enumerate(['132', '213', '231']):
                form(f'xw_fma({k}, {op}, {ty}, 0)', f'vf{name}{order}{s} {{r}}, {{v}}, {{m}}', r='x', v='x', m='x', size=size)
                for l, f in enumerate('xy'): form(f'xw_fma({k}, {op}, {ty}, 1) + {l} * XW_L()', f'vf{name}{order}{p} {{r}}, {{v}}, {{m}}', r=f, v=f, m=f, size=16 << l)
        for sf, g in enumerate('dq'):
            form(f'xw_cvtsi({ty}, {sf})', f'vcvtsi2{s} {{r}}, {{v}}, {{m}}', r='x', v='x', m=g, size=4 + 4 * sf)
            form(f'xw_cvtt({ty}, {sf})', f'vcvtt{s}2si {{r}}, {{m}}', r=g, m='x', size=size)
    form('XW_CVTSS2SD()', 'vcvtss2sd {r}, {v}, {m}', r='x', v='x', m='x', size=4)
    form('XW_CVTSD2SS()', 'vcvtsd2ss {r}, {v}, {m}', r='x', v='x', m='x', size=8)
    for l, f in enumerate('xy'):
        L = f' + {l} * XW_L()'
        for w in ('MOVAPS', 'MOVUPS'): form(f'XW_{w}(){L}', f'v{w.lower()} {{r}}, {{m}}', r=f, m=f, size=16 << l)
        form(f'XW_MOVUPSS(){L}', 'vmovups {m}, {r}', r=f, size=16 << l)
        form(f'XW_CVTPH2PS(){L}', 'vcvtph2ps {r}, {m}', r=f, m='x', size=8 << l)
        form(f'XW_CVTPS2PH(){L}', 'vcvtps2ph {m}, {r}, {i}', r=f, m='x', size=8 << l, imm=[0, 4])
        form(f'XW_CVTDQ2PS(){L}', 'vcvtdq2ps {r}, {m}', r=f, m=f, size=16 << l)
        form(f'XW_CVTTPS2DQ(){L}', 'vcvttps2dq {r}, {m}', r=f, m=f, size=16 << l)
        form(f'XW_CVTDQ2PD(){L}', 'vcvtdq2pd {r}, {m}', r=f, m='x', size=8 << l)
        form(f'XW_CVTPS2PD(){L}', 'vcvtps2pd {r}, {m}', r=f, m='x', size=8 << l)
        form(f'XW_CVTTPD2DQ(){L}', 'vcvttpd2dq {r}, {m}', r='x', m=f, size=16 << l)
        form(f'XW_CVTPD2PS(){L}', 'vcvtpd2ps {r}, {m}', r='x', m=f, size=16 << l)


def between():
    for sf, g in enumerate('dq'):
        form(f'xw_movd({sf})', f'vmov{g} {{r}}, {{m}}', r='x', m=g)
        form(f'xw_movdr({sf})', f'vmov{g} {{m}}, {{r}}', r='x', m=g)
        form(f'xw_pextrd({sf})', f'vpextr{g} {{m}}, {{r}}, {{i}}', r='x', m=g, size=4 + 4 * sf, imm=[0, 1])
        form(f'xw_pinsrd({sf})', f'vpinsr{g} {{r}}, {{v}}, {{m}}, {{i}}', r='x', v='x', m=g, size=4 + 4 * sf, imm=[0, 1])
    form('XW_PEXTRB()', 'vpextrb {m}, {r}, {i}', r='x', m='d', imm=[0, 7, 15]); form('XW_PEXTRB()', 'vpextrb {m}, {r}, {i}', r='x', size=1, imm=[0, 7, 15])
    form('XW_PEXTRW()', 'vpextrw {m}, {r}, {i}', r='x', size=2, imm=[0, 3, 7])
    form('XW_PEXTRWR()', 'vpextrw {r}, {m}, {i}', r='d', m='x', imm=[0, 3, 7])
    form('XW_PINSRB()', 'vpinsrb {r}, {v}, {m}, {i}', r='x', v='x', m='d', size=1, imm=[0, 7, 15])
    form('XW_PINSRW()', 'vpinsrw {r}, {v}, {m}, {i}', r='x', v='x', m='d', size=2, imm=[0, 3, 7])
    form('XW_INSERTPS()', 'vinsertps {r}, {v}, {m}, {i}', r='x', v='x', m='x', size=4, imm=[0x10, 0x2c, 0x30])
    for l, f in enumerate('xy'):
        form(f'XW_PMOVMSKB() + {l} * XW_L()', 'vpmovmskb {r}, {m}', r='d', m=f)
        form(f'XW_PTEST() + {l} * XW_L()', 'vptest {r}, {m}', r=f, m=f, size=16 << l)


INTS = '''paddb 1FC c, paddw 1FD c, paddd 1FE c, paddq 1D4 c, psubb 1F8, psubw 1F9, psubd 1FA, psubq 1FB, paddsb 1EC c, paddsw 1ED c,
paddusb 1DC c, paddusw 1DD c, psubsb 1E8, psubsw 1E9, psubusb 1D8, psubusw 1D9, pminsb 238, pminsw 1EA c, pminsd 239, pminub 1DA c,
pminuw 23A, pminud 23B, pmaxsb 23C, pmaxsw 1EE c, pmaxsd 23D, pmaxub 1DE c, pmaxuw 23E, pmaxud 23F, pcmpeqb 174 c, pcmpeqw 175 c,
pcmpeqd 176 c, pcmpeqq 229, pcmpgtb 164, pcmpgtw 165, pcmpgtd 166, pcmpgtq 237, punpcklbw 160, punpcklwd 161, punpckldq 162,
punpcklqdq 16C, punpckhbw 168, punpckhwd 169, punpckhdq 16A, punpckhqdq 16D, pavgb 1E0 c, pavgw 1E3 c, pmulhw 1E5 c, pmulhuw 1E4 c,
phaddw 201, psignd 20A'''


def vectors():
    names = {'AND': 'pand c', 'ANDN': 'pandn', 'OR': 'por c', 'XOR': 'pxor c', 'SHUFB': 'pshufb', 'MULD': 'pmulld', 'MULW': 'pmullw c', 'MULUDQ': 'pmuludq c',
             'MADDWD': 'pmaddwd c', 'MADDUBS': 'pmaddubsw', 'HADDD': 'phaddd', 'SADBW': 'psadbw c', 'PACKSSWB': 'packsswb', 'PACKSSDW': 'packssdw',
             'PACKUSWB': 'packuswb', 'PACKUSDW': 'packusdw'}
    three = [(f'XI_{w}()', t.split()[0], ' c' in t) for w, t in names.items()] + [(f'0x{t.split()[1]}' + (' + 0x800000' if ' c' in t else ''), t.split()[0], ' c' in t) for t in INTS.replace('\n', ' ').split(', ')]
    for l, f in enumerate('xy'):
        L, size = f' + {l} * XW_L()', 16 << l
        for w, name, c in three: form(f'xw_int({w}){L}', f'v{name} {{r}}, {{v}}, {{m}}', r=f, v=f, m=f, size=size, commutes=c)
        for opc, name in ((0x21C, 'pabsb'), (0x21D, 'pabsw'), (0x21E, 'pabsd')): form(f'xw_int1({opc}){L}', f'v{name} {{r}}, {{m}}', r=f, m=f, size=size)
        for opc, name, part in ((0x220, 'pmovsxbw', 8), (0x223, 'pmovsxwd', 8), (0x225, 'pmovsxdq', 8), (0x230, 'pmovzxbw', 8), (0x233, 'pmovzxwd', 8), (0x235, 'pmovzxdq', 8),
                                (0x221, 'pmovsxbd', 4), (0x231, 'pmovzxbd', 4)):
            form(f'xw_int1({opc}){L}', f'v{name} {{r}}, {{m}}', r=f, m='x', size=part << l)
        for e, opc in (('w', 0x171), ('d', 0x172), ('q', 0x173)):
            for digit, name in ((2, 'psrl'), (4, 'psra'), (6, 'psll')):
                if e + name == 'qpsra': continue
                form(f'xw_shift({opc}, {digit}){L}', f'v{name}{e} {{v}}, {{m}}, {{i}}', v=f, m=f, imm=[1, 7, 15])
        for digit, name in ((3, 'psrldq'), (7, 'pslldq')): form(f'xw_shift(0x173, {digit}){L}', f'v{name} {{v}}, {{m}}, {{i}}', v=f, m=f, imm=[1, 7, 15])
        for opc, name in ((0x1D1, 'psrlw'), (0x1D2, 'psrld'), (0x1D3, 'psrlq'), (0x1E1, 'psraw'), (0x1E2, 'psrad'), (0x1F1, 'psllw'), (0x1F2, 'pslld'), (0x1F3, 'psllq')):
            form(f'xw_int({opc}){L}', f'v{name} {{r}}, {{v}}, {{m}}', r=f, v=f, m='x', size=16)
        for opc, name in ((0x245, 'psrlvd'), (0x246, 'psravd'), (0x247, 'psllvd'), (0x1245, 'psrlvq'), (0x1247, 'psllvq')): form(f'xw_int({opc}){L}', f'v{name} {{r}}, {{v}}, {{m}}', r=f, v=f, m=f, size=size)
        for w in ('PSHUFD', 'PSHUFLW', 'PSHUFHW'): form(f'XW_{w}(){L}', f'v{w.lower()} {{r}}, {{m}}, {{i}}', r=f, m=f, size=size, imm=[0, 0x1b, 0xee])
        for w in ('PALIGNR', 'SHUFPS', 'SHUFPD', 'BLENDPS', 'BLENDPD', 'BLENDW'):
            name = {'BLENDW': 'pblendw'}.get(w, w.lower())
            form(f'XW_{w}(){L}', f'v{name} {{r}}, {{v}}, {{m}}, {{i}}', r=f, v=f, m=f, size=size, imm=[1, 2, 3], commutes=w == 'SHUFPD')
        form(f'XW_BLENDB(){L}', 'vpblendvb {r}, {v}, {m}, {a}', r=f, v=f, m=f, a=f, size=size)
        form(f'XW_MOVSHDUP(){L}', 'vmovshdup {r}, {m}', r=f, m=f, size=size)
        form(f'XW_MOVDDUP(){L}', 'vmovddup {r}, {m}', r=f, m=f, size=32 if l else 8)
        form(f'XW_BROADCASTSS(){L}', 'vbroadcastss {r}, {m}', r=f, m='x', size=4)
        for k, e in enumerate('bwdq'): form(f'xw_pbroadcast({k}){L}', f'vpbroadcast{e} {{r}}, {{m}}', r=f, m='x', size=1 << k)
    form('XW_MOVHLPS()', 'vmovhlps {r}, {v}, {m}', r='x', v='x', m='x')
    form('XW_MOVLHPS()', 'vmovlhps {r}, {v}, {m}', r='x', v='x', m='x')
    form('XW_BROADCASTSD()', 'vbroadcastsd {r}, {m}', r='y', m='x', size=8)
    form('XW_BROADCASTF()', 'vbroadcastf128 {r}, {m}', r='y', size=16)
    form('XW_EXTRACTF()', 'vextractf128 {m}, {r}, {i}', r='y', m='x', size=16, imm=1)
    form('XW_EXTRACTI()', 'vextracti128 {m}, {r}, {i}', r='y', m='x', size=16, imm=1)
    form('XW_INSERTF()', 'vinsertf128 {r}, {v}, {m}, {i}', r='y', v='y', m='x', size=16, imm=1)
    form('XW_PERM2F()', 'vperm2f128 {r}, {v}, {m}, {i}', r='y', v='y', m='y', size=32, imm=[1, 0x20, 0x31])
    form('XW_PERMQ()', 'vpermq {r}, {m}, {i}', r='y', m='y', size=32, imm=[0x4e, 0xd8])


def main():
    integers(); floats(); between(); vectors()
    head = ['fn at(mut a: XMem, base: int, index: int, scale: int, disp: int, rip: int) {',
            '    a.base = base', '    a.index = index', '    a.scale = scale', '    a.disp = disp', '    a.rip = rip', '}',
            'fn done(mut all: Bytes, mut o: Bytes) {', '    put(all, o.n)', '    mut i = 0', '    while i < o.n {', '        put(all, o.d[i])', '        i += 1', '    }', '    o.n = 0', '}']
    src, parts = head, 0
    for at in range(0, len(cases), 60):
        src += [f'fn part{parts}(mut all: Bytes, mut o: Bytes, mut a: XMem) {{', '    mut w = 0']
        for code, _ in cases[at:at + 60]: src += ['    ' + c for c in code.split('; ')] + ['    done(all, o)']
        src += ['    put(o, w)', '    o.n = 0', '}']
        parts += 1
    src += ['fn main() -> int {', '    mut all = bytes_new(65536)', '    mut o = bytes_new(64)', '    mut a = xe_mem_new()'] + [f'    part{i}(all, o, a)' for i in range(parts)]
    src += ['    write_out(1, all)', '    return 0', '}']
    os.makedirs('build', exist_ok=True)
    open('build/x64enc_test.r', 'w').write('\n'.join(src) + '\n')
    open('build/x64enc_test.s', 'w').write('.intel_syntax noprefix\n' + '\n'.join(t for _, t in cases) + '\n')
    out = subprocess.run('clang -cc1as -triple x86_64-apple-macos10.15 -target-cpu x86-64-v3 -filetype asm -show-encoding build/x64enc_test.s -o -'.split(), capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if out.returncode or out.stderr: sys.exit(out.stderr[:4000])
    want = [bytes(int(b, 16) for b in e.split(',')) for e in re.findall(r'encoding: \[([0-9a-fx,]*)\]', out.stdout)]
    if len(want) != len(cases): sys.exit(f'{len(cases)} cases, {len(want)} from clang')
    subprocess.run(['tools/build.sh', 'build/x64enc_test', 'compiler/base.r', 'compiler/x64enc.r', 'build/x64enc_test.r'], check=True, stdin=subprocess.DEVNULL)
    bad = 0
    for binary in ('build/x64enc_test', 'build/x64enc_test.dbg'):
        run = subprocess.run([binary], capture_output=True, stdin=subprocess.DEVNULL)
        raw, have, i = run.stdout, [], 0
        if run.stderr: sys.exit(run.stderr.decode()[:4000])
        while i < len(raw):
            have.append(raw[i + 1:i + 1 + raw[i]])
            i += 1 + raw[i]
        if len(have) != len(cases): sys.exit(f'{binary}: {len(cases)} cases, {len(have)} of ours')
        for (code, text), w, h in zip(cases, want, have):
            if w != h:
                bad += 1
                if bad < 40: print(f'{text:50} clang {w.hex()}  ours {h.hex()}  {code}')
    print(f'x64 encoders: {len(cases) * 2 - bad} passed, {bad} failed')
    sys.exit(bad != 0)
main()
