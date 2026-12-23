#!/usr/bin/env python3
"""Every encoder of compiler/a64enc.r against clang: the same instructions as text and as words.
usage: encoders.py   (from the root of the repository; writes to build/)"""
import os, random, struct, subprocess, sys

random.seed(7)
cases = []                                          # (rush expression, assembler text)
CC = ['eq', 'ne', 'hs', 'lo', 'mi', 'pl', 'vs', 'vc', 'hi', 'ls', 'ge', 'lt', 'gt', 'le']
SH = ['16b', '8h', '4s', '2d']
EL = 'bhsd'

def add(text, word, d=0, n=0, m=0, a=0):
    cases.append((f'{word} + {d + (n << 5) + (m << 16) + (a << 10)}', text))

def regs(k=4):
    return [random.randrange(0, 31) for _ in range(k)]
def x(r, sf=1): return ('x' if sf else 'w') + (str(r) if r != 31 else 'zr')
def xsp(r, sf=1): return ('x' if sf else 'w') + str(r) if r != 31 else ('sp' if sf else 'wsp')

def integers():
    for size, sh in enumerate(['16b', '8h', '4s', '2d']):
        for n in (2, 3, 4):
            group = ', '.join(f'v{4 + i}.{sh}' for i in range(n))
            add(f'ld{n} {{{group}}}, [x7]', f'enc_records(1, {n}, {size})', 4, 7)
            add(f'st{n} {{{group}}}, [x7]', f'enc_records(0, {n}, {size})', 4, 7)
    add('mrs x3, fpsr', 'W_MRS_FPSR()', 3)
    add('ubfx w3, w5, #27, #1', 'enc_bfm(2, 0, 27, 27)', 3, 5)
    for sf in (0, 1):
        for op, name in enumerate(['add', 'adds', 'sub', 'subs']):
            for imm in [0, 1, 7, 4095, 4096, 8192, 4095 << 12, random.randrange(4096)]:
                d, n, m, _ = regs()
                add(f'{name} {x(d, sf)}, {xsp(n, sf)}, #{imm}', f'enc_addi({op}, {sf}, {imm})', d, n)
            for s, sn in enumerate(['lsl', 'lsr', 'asr']):
                for k in [0, 1, 31, 32 * sf + 31]:
                    d, n, m, _ = regs()
                    add(f'{name} {x(d, sf)}, {x(n, sf)}, {x(m, sf)}, {sn} #{k}', f'enc_addr({op}, {sf}, {s}, {k})', d, n, m)
            for e, en in enumerate(['uxtb', 'uxth', 'uxtw', 'uxtx', 'sxtb', 'sxth', 'sxtw', 'sxtx']):
                for k in range(5):
                    d, n, m, _ = regs()
                    add(f'{name} {x(d, sf)}, {xsp(n, sf)}, {x(m, 1 if sf and e in (3, 7) else 0)}, {en} #{k}', f'enc_addx({op}, {sf}, {e}, {k})', d, n, m)
        for op, names in enumerate([('and', 'bic'), ('orr', 'orn'), ('eor', 'eon'), ('ands', 'bics')]):
            for inv in (0, 1):
                for s, sn in enumerate(['lsl', 'lsr', 'asr', 'ror']):
                    for k in [0, 1, 32 * sf + 31]:
                        d, n, m, _ = regs()
                        add(f'{names[inv]} {x(d, sf)}, {x(n, sf)}, {x(m, sf)}, {sn} #{k}', f'enc_logr({op}, {inv}, {sf}, {s}, {k})', d, n, m)
            size = 2
            while size <= 32 + 32 * sf:
                for ones in {1, size // 2, size - 1, random.randrange(1, size)}:
                    for rot in {0, 1, size - 1, random.randrange(size)}:
                        e = (1 << ones) - 1
                        e = ((e >> rot) | (e << (size - rot))) & ((1 << size) - 1)
                        v = 0
                        for i in range(0, 32 + 32 * sf, size): v |= e << i
                        d, n, _, _ = regs()
                        s = v - (1 << 64) if v >> 63 else v
                        add(f'{names[0]} {x(d, sf)}, {x(n, sf)}, #{v:#x}', f'enc_logi({op}, {sf}, logic_code({s}, {sf}))', d, n)
                size *= 2
        for op, name in [(0, 'movn'), (2, 'movz'), (3, 'movk')]:
            for h in range(2 + 2 * sf):
                for v in [0, 1, 65535, random.randrange(65536)]:
                    d = regs()[0]
                    add(f'{name} {x(d, sf)}, #{v}, lsl #{16 * h}', f'enc_mov16({op}, {sf}, {h}, {v})', d)
        top = 31 + 32 * sf
        for op, name in [(0, 'sbfm'), (1, 'bfm'), (2, 'ubfm')]:
            for r, s in [(0, 7), (0, 15), (3, top), (top, top - 1), (5, 2)]:
                d, n, _, _ = regs()
                add(f'{name} {x(d, sf)}, {x(n, sf)}, #{r}, #{s}', f'enc_bfm({op}, {sf}, {r}, {s})', d, n)
        for k in [1, 5, top]:
            d, n, m, _ = regs()
            add(f'lsl {x(d, sf)}, {x(n, sf)}, #{k}', f'enc_lsli({sf}, {k})', d, n)
            add(f'lsr {x(d, sf)}, {x(n, sf)}, #{k}', f'enc_shri(2, {sf}, {k})', d, n)
            add(f'asr {x(d, sf)}, {x(n, sf)}, #{k}', f'enc_shri(0, {sf}, {k})', d, n)
            add(f'extr {x(d, sf)}, {x(n, sf)}, {x(m, sf)}, #{k}', f'enc_extr({sf}, {k})', d, n, m)
        for op, name in enumerate(['adc', 'sbc']): add(f'{name} {x(d, sf)}, {x(n, sf)}, {x(m, sf)}', f'enc_adc({op}, {sf})', d, n, m)
        for op, name in enumerate(['csel', 'csinc', 'csinv', 'csneg']):
            for c, cn in enumerate(CC):
                d, n, m, _ = regs()
                add(f'{name} {x(d, sf)}, {x(n, sf)}, {x(m, sf)}, {cn}', f'enc_csel({op}, {sf}, {c})', d, n, m)
        for neg, name in enumerate(['ccmp', 'ccmn']):
            for c, cn in enumerate(CC):
                _, n, m, _ = regs()
                f = random.randrange(16)
                add(f'{name} {x(n, sf)}, {x(m, sf)}, #{f}, {cn}', f'enc_ccmp({neg}, {sf}, 0 - 1, {c}, {f})', 0, n, m)
                i = random.randrange(32)
                add(f'{name} {x(n, sf)}, #{i}, #{f}, {cn}', f'enc_ccmp({neg}, {sf}, {i}, {c}, {f})', 0, n)
        for op, name in [(2, 'udiv'), (3, 'sdiv'), (8, 'lsl'), (9, 'lsr'), (10, 'asr'), (11, 'ror')]:
            d, n, m, _ = regs()
            add(f'{name} {x(d, sf)}, {x(n, sf)}, {x(m, sf)}', f'enc_two({op}, {sf})', d, n, m)
        for op, name in [(0, 'rbit'), (1, 'rev16'), (2 + sf, 'rev'), (4, 'clz'), (5, 'cls')]:
            d, n, _, _ = regs()
            add(f'{name} {x(d, sf)}, {x(n, sf)}', f'enc_one({op}, {sf})', d, n)
        for sub, name in enumerate(['madd', 'msub']):
            d, n, m, a = regs()
            add(f'{name} {x(d, sf)}, {x(n, sf)}, {x(m, sf)}, {x(a, sf)}', f'enc_madd({sub}, {sf})', d, n, m, a)
        for nz, name in enumerate(['cbz', 'cbnz']):
            add(f'{name} {x(9, sf)}, .', f'enc_cbz({nz}, {sf})', 9)
    for uns, u in enumerate('su'):
        for sub, name in enumerate(['maddl', 'msubl']):
            d, n, m, a = regs()
            add(f'{u}{name} x{d}, w{n}, w{m}, x{a}', f'enc_maddl({sub}, {uns})', d, n, m, a)
        d, n, m, _ = regs()
        add(f'{u}mulh x{d}, x{n}, x{m}', f'enc_mulh({uns})', d, n, m)
    d, n, _, _ = regs()
    add(f'rev32 x{d}, x{n}', 'enc_one(2, 1)', d, n)
    for bit in [0, 5, 31, 32, 63]:
        add(f'tbz {x(3, bit > 31)}, #{bit}, .', f'enc_tbz(0, {bit})', 3)
        add(f'tbnz {x(3, bit > 31)}, #{bit}, .', f'enc_tbz(1, {bit})', 3)
    for t, w in [('ret', 'W_RET()'), ('nop', 'W_NOP()'), ('dmb ish', 'W_DMB()'), ('br x3', 'W_BR() + 96'), ('blr x3', 'W_BLR() + 96'),
                 ('b .', 'W_B()'), ('bl .', 'W_BL()'), ('b.lt .', 'W_BCC() + CC_LT()'), ('brk #1', 'W_BRK() + 32'), ('adr x4, .', 'W_ADR() + 4'),
                 ('mrs x9, fpsr', 'W_MRS_FPSR() + 9'), ('msr fpsr, xzr', 'W_MSR_FPSR() + 31')]:
        cases.append((w, t))

MEM = [('b', 'ldrb w', 'ldrb w', 'strb w', 1), ('sb', 'ldrsb x', 'ldrsb w', 'strb w', 1), ('h', 'ldrh w', 'ldrh w', 'strh w', 2), ('sh', 'ldrsh x', 'ldrsh w', 'strh w', 2),
       ('w', 'ldr w', 'ldr w', 'str w', 4), ('sw', 'ldrsw x', 'ldr w', 'str w', 4), ('x', 'ldr x', 'ldr x', 'str x', 8), ('hf', 'ldr h', 'ldr h', 'str h', 2),
       ('bf', 'ldr h', 'ldr h', 'str h', 2), ('s', 'ldr s', 'ldr s', 'str s', 4), ('d', 'ldr d', 'ldr d', 'str d', 8), ('q', 'ldr q', 'ldr q', 'str q', 16)]

def memory():
    for f, (_, l64, l32, st, size) in enumerate(MEM):
        for word, t in [(f'enc_load({f}, 0)', l64), (f'enc_load({f}, 1)', l32), (f'enc_store({f})', st)]:
            log = size.bit_length() - 1
            for off in [0, size, 4095 * size, -1, -256, 255 if size > 1 else 3, size * random.randrange(4096)]:
                d, n, _, _ = regs()
                n = random.choice([n, 31])
                add(f'{t}{d}, [{xsp(n)}, #{off}]', f'mem_disp({word}, {off}, {log})', d, n)
            for off in [-256, 255, 16]:
                d, n, _, _ = regs()
                if d == n: n = (n + 1) % 31
                add(f'{t}{d}, [{xsp(n)}], #{off}', f'mem_post({word}, {off})', d, n)
                add(f'{t}{d}, [{xsp(n)}, #{off}]!', f'mem_pre({word}, {off})', d, n)
            for e, en in [(2, 'uxtw'), (3, 'lsl'), (6, 'sxtw')]:
                for s in (0, 1):
                    d, n, m, _ = regs()
                    if size == 1 and s: continue            # the same address, clang writes S = 0 for a missing amount
                    ext = '' if e == 3 and not s else f', {en}' + (f' #{log}' if s else '')
                    add(f'{t}{d}, [x{n}, {x(m, e == 3)}{ext}]', f'mem_index({word}, {e}, {s})', d, n, m)
    for kind, (r, size) in enumerate([('w', 4), ('x', 8), ('s', 4), ('d', 8), ('q', 16), ('x', 4)]):
        for load in ((1,) if kind == 5 else (0, 1)):
            name = 'ldpsw' if kind == 5 else ['stp', 'ldp'][load]
            for imm in [0, 1, 63, -64]:
                d, n, _, a = regs()
                if a == d: a = (a + 1) % 31
                w = f'enc_pair({kind}, {load}, {imm})'
                add(f'{name} {r}{d}, {r}{a}, [{xsp(n)}, #{imm * size}]', w, d, n, 0, a)
                n = 31
                add(f'{name} {r}{d}, {r}{a}, [sp, #{imm * size}]!', f'pair_pre({w})', d, n, 0, a)
                add(f'{name} {r}{d}, {r}{a}, [sp], #{imm * size}', f'pair_post({w})', d, n, 0, a)
    for kind, r in enumerate('wxsdq'):
        add(f'ldr {r}5, .', f'enc_literal({kind})', 5)
    add('prfm pldl1keep, [x7]', 'W_PRFM()', 0, 7)
    for sf in (0, 1):
        add(f'ldar {x(1, sf)}, [x2]', f'enc_ldar({sf})', 1, 2)
        add(f'stlr {x(1, sf)}, [x2]', f'enc_stlr({sf})', 1, 2)
        for op, name in [(0, 'ldaddal'), (1, 'ldclral'), (2, 'ldeoral'), (3, 'ldsetal'), (8, 'swpal')]:
            d, n, m, _ = regs()
            add(f'{name} {x(m, sf)}, {x(d, sf)}, [x{n}]', f'enc_atom({op}, {sf})', d, n, m)
        add(f'casal {x(1, sf)}, {x(2, sf)}, [x3]', f'enc_cas({sf})', 2, 3, 1)

def floats():
    for ty, r in enumerate('sd'):
        for op, name in [('F_MUL()', 'fmul'), ('F_DIV()', 'fdiv'), ('F_ADD()', 'fadd'), ('F_SUB()', 'fsub'), ('F_MAXNM()', 'fmaxnm'), ('F_MINNM()', 'fminnm'), ('F_NMUL()', 'fnmul')]:
            d, n, m, _ = regs()
            add(f'{name} {r}{d}, {r}{n}, {r}{m}', f'enc_ftwo({op}, {ty})', d, n, m)
        for op, name in [('F_MOV()', 'fmov'), ('F_ABS()', 'fabs'), ('F_NEG()', 'fneg'), ('F_SQRT()', 'fsqrt'), ('F_RINTN()', 'frintn'), ('F_RINTP()', 'frintp'), ('F_RINTM()', 'frintm'), ('F_RINTZ()', 'frintz')]:
            d, n, _, _ = regs()
            add(f'{name} {r}{d}, {r}{n}', f'enc_fone({op}, {ty})', d, n)
        for op, name in enumerate(['fmadd', 'fmsub', 'fnmadd', 'fnmsub']):
            d, n, m, a = regs()
            add(f'{name} {r}{d}, {r}{n}, {r}{m}, {r}{a}', f'enc_fmadd({op}, {ty})', d, n, m, a)
        add(f'fabd {r}1, {r}2, {r}3', f'enc_fabd({ty})', 1, 2, 3)
        add(f'fcmp {r}4, {r}5', f'enc_fcmp({ty}, 0)', 0, 4, 5)
        add(f'fcmp {r}4, #0.0', f'enc_fcmp({ty}, 1)', 0, 4)
        for c, cn in enumerate(CC):
            d, n, m, _ = regs()
            add(f'fcsel {r}{d}, {r}{n}, {r}{m}, {cn}', f'enc_fcsel({ty}, {c})', d, n, m)
            f = random.randrange(16)
            add(f'fccmp {r}{n}, {r}{m}, #{f}, {cn}', f'enc_fccmp({ty}, {c}, {f})', 0, n, m)
        for e in range(-3, 5):
            for frac in range(16):
                for sign in (1, -1):
                    v = sign * (16 + frac) / 16 * 2.0 ** e
                    bits = struct.unpack('<q' if ty else '<i', struct.pack('<d' if ty else '<f', v))[0]
                    d = regs()[0]
                    add(f'fmov {r}{d}, #{v!r}', f'enc_fmovi({ty}, fimm_code({bits}, {ty}))', d)
        for sf in (0, 1):
            for uns, u in enumerate('su'):
                d, n, _, _ = regs()
                add(f'{u}cvtf {r}{d}, {x(n, sf)}', f'enc_itof({uns}, {sf}, {ty})', d, n)
                for mode, mn in enumerate('npmz'):
                    d, n, _, _ = regs()
                    add(f'fcvt{mn}{u} {x(d, sf)}, {r}{n}', f'enc_ftoi({mode}, {uns}, {sf}, {ty})', d, n)
        for uns, u in enumerate('su'):
            add(f'{u}cvtf {r}3, {r}9', f'enc_itof_s({uns}, {ty})', 3, 9)
            add(f'fcvtz{u} {r}3, {r}9', f'enc_ftoi_s({uns}, {ty})', 3, 9)
        add(f'fmov {x(3, ty)}, {r}9', f'enc_fmov_out({ty})', 3, 9)
        add(f'fmov {r}3, {x(9, ty)}', f'enc_fmov_in({ty})', 3, 9)
    for t, w in [('fcvt d1, s2', 'W_FCVT_DS()'), ('fcvt s1, d2', 'W_FCVT_SD()'), ('fcvt s1, h2', 'W_FCVT_SH()'), ('fcvt h1, s2', 'W_FCVT_HS()'),
                 ('bfcvt h1, s2', 'W_BFCVT()'), ('shll v1.4s, v2.4h, #16', 'W_SHLL_H()')]:
        add(t, w, 1, 2)

V3 = 'VADD add VSUB sub VMUL mul VMLA mla VCMEQ cmeq VCMGT cmgt VCMGE cmge VCMHI cmhi VCMHS cmhs VSMIN smin VSMAX smax VUMIN umin VUMAX umax VSQADD sqadd VUQADD uqadd VSQSUB sqsub VUQSUB uqsub VADDP addp VZIP1 zip1 VZIP2 zip2 VUZP1 uzp1 VUZP2 uzp2'.split()
V2 = 'VNEG neg VABS abs'.split()
F3 = 'VFADD fadd VFSUB fsub VFMUL fmul VFDIV fdiv VFMA fmla VFNMA fmls VFMIN fminnm VFMAX fmaxnm VFCMEQ fcmeq VFCMGE fcmge VFCMGT fcmgt'.split()
F2 = 'VFNEG fneg VFABS fabs VFSQRT fsqrt VFFLOOR frintm VFCEIL frintp VFTRUNC frintz VFROUND frintn VSITOF scvtf VUITOF ucvtf VFTOSI fcvtzs VFTOUI fcvtzu'.split()

def vectors():
    for k, s in enumerate(SH):
        for op, name in zip(V3[::2], V3[1::2]):
            if k == 3 and op in ('VMUL', 'VMLA', 'VSMIN', 'VSMAX', 'VUMIN', 'VUMAX'): continue
            d, n, m, _ = regs()
            add(f'{name} v{d}.{s}, v{n}.{s}, v{m}.{s}', f't[O_{op}() * 4 + {k}]', d, n, m)
        for op, name in zip(V2[::2], V2[1::2]):
            d, n, _, _ = regs()
            add(f'{name} v{d}.{s}, v{n}.{s}', f't[O_{op}() * 4 + {k}]', d, n)
        for op, name in [('VAND', 'and'), ('VOR', 'orr'), ('VXOR', 'eor')]:
            d, n, m, _ = regs()
            add(f'{name} v{d}.16b, v{n}.16b, v{m}.16b', f't[O_{op}() * 4 + {k}]', d, n, m)
        if k >= 2:
            for op, name in zip(F3[::2], F3[1::2]):
                d, n, m, _ = regs()
                add(f'{name} v{d}.{s}, v{n}.{s}, v{m}.{s}', f't[O_{op}() * 4 + {k}]', d, n, m)
            for op, name in zip(F2[::2], F2[1::2]):
                d, n, _, _ = regs()
                add(f'{name} v{d}.{s}, v{n}.{s}', f't[O_{op}() * 4 + {k}]', d, n)
            for op, name in [(1, 'fmla'), (5, 'fmls'), (9, 'fmul')]:
                for lane in range(4 if k == 2 else 2):
                    d, n, m, _ = regs()
                    add(f'{name} v{d}.{s}, v{n}.{s}, v{m}.{EL[k]}[{lane}]', f'enc_vfelem({op}, {k - 2}, {lane})', d, n, m)
        lanes = 16 >> k
        for lane in {0, 1, lanes - 1}:
            d, n, _, _ = regs()
            e = EL[k]
            add(f'dup v{d}.{s}, v{n}.{e}[{lane}]', f'enc_dup_lane({k}, {lane})', d, n)
            add(f'mov v{d}.{e}[{lane}], {x(n, k == 3)}', f'enc_ins_reg({k}, {lane})', d, n)
            add(f'mov v{d}.{e}[{lane}], v{n}.{e}[{lanes - 1 - lane}]', f'enc_ins_lane({k}, {lane}, {lanes - 1 - lane})', d, n)
            add(f'umov {x(d, k == 3)}, v{n}.{e}[{lane}]', f'enc_umov({k}, {lane})', d, n)
            if k < 2: add(f'smov w{d}, v{n}.{e}[{lane}]', f'enc_smov({k}, {lane})', d, n)
            add(f'mov {e}{d}, v{n}.{e}[{lane}]', f'enc_scalar_lane({k}, {lane})', d, n)
        add(f'dup v5.{s}, {x(6, k == 3)}', f'enc_dup_reg({k})', 5, 6)
        size = 8 << k
        for c in {0, 1, size - 1}:
            add(f'shl v1.{s}, v2.{s}, #{c}', f'enc_vshift(1, 0, {size + c}, 10)', 1, 2)
        for c in {1, size // 2, size}:
            add(f'ushr v1.{s}, v2.{s}, #{c}', f'enc_vshift(1, 1, {2 * size - c}, 0)', 1, 2)
            add(f'sshr v1.{s}, v2.{s}, #{c}', f'enc_vshift(1, 0, {2 * size - c}, 0)', 1, 2)
        if k < 3:
            w, half = SH[k + 1], ['8b', '4h', '2s'][k]
            for q in (0, 1):
                two, ns = ('2', s) if q else ('', half)
                add(f'xtn{two} v1.{ns}, v2.{w}', f'enc_v2({q}, 0, {k}, 18)', 1, 2)
                add(f'sqxtn{two} v1.{ns}, v2.{w}', f'enc_v2({q}, 0, {k}, 20)', 1, 2)
                add(f'uqxtn{two} v1.{ns}, v2.{w}', f'enc_v2({q}, 1, {k}, 20)', 1, 2)
                add(f'sqxtun{two} v1.{ns}, v2.{w}', f'enc_v2({q}, 1, {k}, 18)', 1, 2)
                add(f'sshll{two} v1.{w}, v2.{ns}, #0', f'enc_vshift({q}, 0, {size}, 20)', 1, 2)
                add(f'ushll{two} v1.{w}, v2.{ns}, #0', f'enc_vshift({q}, 1, {size}, 20)', 1, 2)
                add(f'smull{two} v1.{w}, v2.{ns}, v3.{ns}', f'enc_v3wide({q}, 0, {k}, 12)', 1, 2, 3)
                add(f'umull{two} v1.{w}, v2.{ns}, v3.{ns}', f'enc_v3wide({q}, 1, {k}, 12)', 1, 2, 3)
            add(f'sadalp v1.{w}, v2.{s}', f'enc_v2(1, 0, {k}, 6)', 1, 2)
            add(f'uadalp v1.{w}, v2.{s}', f'enc_v2(1, 1, {k}, 6)', 1, 2)
            for c in {1, size}:
                add(f'shrn v1.{half}, v2.{w}, #{c}', f'enc_vshift(0, 0, {2 * size - c}, 16)', 1, 2)
            for u, op, name in [(0, 27, 'addv'), (0, 10, 'smaxv'), (0, 26, 'sminv'), (1, 10, 'umaxv'), (1, 26, 'uminv')]:
                add(f'{name} {EL[k]}1, v2.{s}', f'enc_vacross({u}, {k}, {op})', 1, 2)
            for op, name in [(0, 'rev64'), (1, 'rev32')]:
                if op == 1 and k == 2: continue
                add(f'{name} v1.{s}, v2.{s}', f'enc_v2(1, {op}, {k}, 0)', 1, 2)
    add('rev16 v1.16b, v2.16b', 'enc_v2(1, 0, 0, 1)', 1, 2)
    add('cnt v1.16b, v2.16b', 't[O_VCNT() * 4]', 1, 2)
    add('cnt v1.8b, v2.8b', 'enc_v2(0, 0, 0, 5)', 1, 2)
    add('addv b1, v2.8b', 'enc_vacross(0, 0, 27) - 0x40000000', 1, 2)
    add('mvn v1.16b, v2.16b', 't[O_VNOT() * 4]', 1, 2)
    add('bsl v1.16b, v2.16b, v3.16b', 'enc_v3(1, 1, 3)', 1, 2, 3)
    add('bit v1.16b, v2.16b, v3.16b', 'enc_v3(1, 2, 3)', 1, 2, 3)
    add('bif v1.16b, v2.16b, v3.16b', 'enc_v3(1, 3, 3)', 1, 2, 3)
    add('tbl v1.16b, {v2.16b}, v3.16b', 'W_TBL()', 1, 2, 3)
    add('sdot v1.4s, v2.16b, v3.16b', 't[O_VSDOT() * 4 + 2]', 1, 2, 3)
    add('udot v1.4s, v2.16b, v3.16b', 't[O_VUDOT() * 4 + 2]', 1, 2, 3)
    add('eor v1.16b, v2.16b, v3.16b', 'W_EORV()', 1, 2, 3)
    add('mov v1.16b, v2.16b', 'W_MOVV()', 1, 2, 2)
    add('movi v1.2d, #0', 'W_MOVI0()', 1)
    add('addp d1, v2.2d', 'W_ADDP_D()', 1, 2)
    for ty, (e, s) in enumerate([('s', '2s'), ('d', '2d')]):
        add(f'faddp {e}1, v2.{s}', f'enc_faddp_s({ty})', 1, 2)
        for mn, name in enumerate(['fmaxnm', 'fminnm']):
            add(f'{name}{"p" if ty else "v"} {e}1, v2.{"2d" if ty else "4s"}', f'enc_fextrv({mn}, {ty})', 1, 2)
    for n in range(16):
        add(f'ext v1.16b, v2.16b, v3.16b, #{n}', f'enc_vext({n})', 1, 2, 3)
    for q in (0, 1):
        add(f'fcvtl{"2" * q} v1.2d, v2.{"4s" if q else "2s"}', f'enc_v2({q}, 0, 1, 23)', 1, 2)
        add(f'fcvtn{"2" * q} v1.{"4s" if q else "2s"}, v2.2d', f'enc_v2({q}, 0, 1, 22)', 1, 2)
    for v in [0, 1, 0x5A, 255]:
        add(f'movi v3.16b, #{v}', f'enc_movi_16b({v})', 3)
        for b in range(4):
            add(f'movi v3.4s, #{v}, lsl #{8 * b}', f'enc_movi_4s(0, {b}, {v})', 3)
            add(f'mvni v3.4s, #{v}, lsl #{8 * b}', f'enc_movi_4s(1, {b}, {v})', 3)
        for b in range(2):
            add(f'movi v3.8h, #{v}, lsl #{8 * b}', f'enc_movi_8h(0, {b}, {v})', 3)
            add(f'mvni v3.8h, #{v}, lsl #{8 * b}', f'enc_movi_8h(1, {b}, {v})', 3)
    add('fmov v3.4s, #1.5', 'enc_vfmovi(0, 0x78)', 3)
    add('fmov v3.2d, #-2.0', 'enc_vfmovi(1, 0x80)', 3)

def text_words(path):
    out = subprocess.run(['otool', '-s', '__TEXT', '__text', '-X', path], capture_output=True, text=True).stdout
    words = []
    for line in out.splitlines():
        words += [int(w, 16) for w in line.split()[1:]]
    return words

def main():
    integers(); memory(); floats(); vectors()
    src = ['fn main() -> int {', '    mut o = bytes_new(65536)', '    let t = neon_table()']
    src += [f'    put_u32(o, {e})' for e, _ in cases] + ['    write_out(1, o)', '    return 0', '}']
    os.makedirs('build', exist_ok=True)
    open('build/enc_test.r', 'w').write('\n'.join(src) + '\n')
    asm = ['.arch armv8.6-a+bf16+fp16+dotprod', '.text'] + [t for _, t in cases]
    open('build/enc_test.s', 'w').write('\n'.join(asm) + '\n')
    subprocess.run(['clang', '-arch', 'arm64', '-c', 'build/enc_test.s', '-o', 'build/enc_test.o'], check=True)
    subprocess.run(['tools/build.sh', 'build/enc_test', 'compiler/base.r', 'compiler/rir.r', 'compiler/a64enc.r', 'build/enc_test.r'], check=True)
    want = text_words('build/enc_test.o')
    bad = 0
    for binary in ('build/enc_test', 'build/enc_test.dbg'):
        raw = subprocess.run([binary], capture_output=True, stdin=subprocess.DEVNULL).stdout
        have = list(struct.unpack(f'<{len(raw) // 4}I', raw))
        if len(want) != len(cases) or len(have) != len(cases): sys.exit(f'{binary}: {len(cases)} cases, {len(want)} words from clang, {len(have)} words of ours')
        for (e, t), w, h in zip(cases, want, have):
            if w != h:
                bad += 1
                if bad < 30: print(f'{t:45} clang {w:08x}  ours {h:08x}  {e}')
    print(f'{len(cases)} instructions, {bad} different')
    sys.exit(bad != 0)
main()
