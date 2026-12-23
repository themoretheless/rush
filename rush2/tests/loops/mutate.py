#!/usr/bin/env python3
"""Builds the loop passes with changed lines and runs random programs through them.

usage: mutate.py variants FIRST COUNT                 other settings, which must not change what programs do
       mutate.py mistakes FIRST COUNT [NUMBER...]     mistakes, one at a time, which the programs should find
Programs FIRST.. come from tools/loopgen.py."""
import glob, os, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.abspath(os.path.dirname(__file__) + '/../..')
FILES = 'base rir rirtext cfg loops loop_facts opt_loop opt_vec vec_code vec_loop opt_unroll opt_forms tool_loops'.split()
# Settings that take the vectoriser everywhere it may go: every loop, short parts, sums that go too far
ALL = [
    ('opt_vec', 'if ops == 0 || time * 10 > vec_scalar_time(m, g, r) * g.w.x.now.rounds * 9 { return 0 }', 'if ops == 0 { return 0 }'),
]
SHORT = [
    ('opt_vec', 'g.w.x.now.limit = min2(g.w.x.now.limit, (1 << 31) / most)', 'g.w.x.now.limit = min2(g.w.x.now.limit, 48)'),
    ('opt_vec', 'g.w.x.now.limit = min2(g.w.x.now.limit, (1 << 61) / most)', 'g.w.x.now.limit = min2(g.w.x.now.limit, 32)'),
    ('opt_vec', 'g.w.x.now.limit = min2(g.w.x.now.limit, 4096)', 'g.w.x.now.limit = min2(g.w.x.now.limit, 32)'),
]
FAR = [
    ('vec_loop', 'fn VC_WATCH() -> int { return 1 << 55 }', 'fn VC_WATCH() -> int { return 1 << 9 }'),
    ('vec_loop', 'seen, lp_int(m, g, T_I64(), 56)', 'seen, lp_int(m, g, T_I64(), 10)'),
]
def copies(n):
    return [('opt_vec', """    mut copies = 1
    while copies < 8 {""", f"""    mut copies = {n}
    while g.w.v.most < copies * g.w.x.now.rounds || copies * g.w.x.now.rounds > min2(g.w.x.now.apart, g.w.x.now.limit) {{ copies = copies / 2 }}
    while copies < 1 {{""")]
# The scalar loops everywhere, without the vectoriser in front of them, with a given number of rounds in a turn
SCALAR = [
    ('opt_vec', 'done = vec_loop(m, g, r)', 'done = false'),
    ('opt_unroll', 'if !un_measure(m, g, r) { return false }', 'if !un_measure(m, g, r) && lp_calls_read(m, g, r) { return false }'),
]
NEAR = [('opt_unroll', 'fn UN_SMALL() -> int { return 1 << 55 }', 'fn UN_SMALL() -> int { return 1 << 9 }')]
def turns(n):
    return SCALAR + [('opt_unroll', 'if least * 12 > now * 11 { return 0 }\n    return best', f'return {n}')]
# Nothing but the forms of addresses and counters
PLAIN = [SCALAR[0], ('opt_vec', 'done = un_loop(m, g, r)', 'done = false')]
# Pointers and shared counters wherever they are possible
FORMS = [
    ('opt_forms', 'if new < old || end >= 0 { return end }', 'if g.w.x.grp.n > 0 { return end }'),
    ('opt_forms', 'if fm_extra(m, v) != 0 { return false }', 'if at >= 0 { return false }'),
]
VARIANTS = [ALL, ALL + SHORT, ALL + SHORT + FAR, ALL + copies(1), ALL + SHORT + copies(2), ALL + FAR + copies(4), ALL + SHORT + copies(8),
            turns(1), turns(2) + FORMS, turns(4) + NEAR, turns(8) + NEAR + FORMS, ALL + SHORT + copies(2) + FORMS]

MUTATIONS = [
    ('vec_code', 'let op = if signed { O_VSXTL() } else { O_VUXTL() }', 'let op = O_VUXTL()'),
    ('vec_code', 'let op = if signed { O_VSXTL() } else { O_VUXTL() }', 'let op = O_VSXTL()'),
    ('vec_code', 'if step < 0 { return first - 16 * (j + 1) + size }', 'if step < 0 { return first - 16 * j }'),
    ('vec_code', 'if by_sign { y = vc_op(m, g, O_VSAR(),', 'if count > 0 { y = vc_op(m, g, O_VSAR(),'),
    ('vec_code', 'to = vc_halve(m, g, to, lane, O_VUZP2())', 'to = vc_halve(m, g, to, lane, O_VUZP1())'),
    ('vec_code', 'x = if g.w.x.gd.d[e + 3] == 1 {', 'x = if g.w.x.gd.d[e + 3] == 0 {'),
    ('vec_code', 'if g.w.x.gd.d[e + 3] == 0 { x = vc_op1(m, g, O_VNOT(), VC_16B(), x) }', ''),
    ('vec_code', 'if step < 0 { mask = vc_turned(m, g, mask, w) }', ''),
    ('vec_code', 'if e >= 0 { b = vc_op2(m, g, O_VAND(), VC_16B(), b, vc_guard(m, g, e, w, j)) }', ''),
    ('vec_code', 'if ve_half(g, i) == 0 { O_VUZP1() } else { O_VUZP2() }', 'O_VUZP1()'),
    ('vec_code', 'let by_sign = op <= O_SMAX() && signed', 'let by_sign = op <= O_SMAX()'),
    ('vec_loop', 'if op == O_UMAX() || !signed { return vc_same(m, g, 0, w) }', 'if op == O_UMAX() { return vc_same(m, g, 0, w) }'),
    ('vec_loop', '    vc_unless(m, g, bad)\n', ''),
    ('vec_loop', 'if check >= 0 && g.w.x.red.d[at + RD_MODE()] == RM_LIMIT()', 'if check < 0 && g.w.x.red.d[at + RD_MODE()] == RM_LIMIT()'),
    ('vec_loop', '    vc_calm(m, g)\n', ''),
    ('vec_loop', "g.w.x.now.place = lp_addi(m, g, total, 0 - g.w.x.now.rounds)", "g.w.x.now.place = lp_addi(m, g, total, 1 - g.w.x.now.rounds)"),
    ('vec_loop', 'if g.w.x.now.round >= 0 { g.w.x.now.done = g.w.x.now.round }', ''),
    ('vec_loop', 'vc_sums(m, g, copies, 1)', 'vc_sums(m, g, copies, 0)'),
    ('vec_loop', "if kind == BK_TRUE() { ok = vc_op1(m, g, O_VNOT(), VC_16B(), ok) }", "if kind == BK_FALSE() { ok = vc_op1(m, g, O_VNOT(), VC_16B(), ok) }"),
    ('vec_loop', 'if g.w.x.now.ok >= 0 { vc_judge(m, g, copies) }', ''),
    ('opt_vec', 'if d < g.w.x.mem.d[i + MM_SIZE()] && 0 - d < g.w.x.mem.d[j + MM_SIZE()] { g.w.x.now.apart = t }', ''),
    ('opt_vec', 'let ahead = m.ins.op[v] == O_LOAD() && g.w.x.bad.n > 0', 'let ahead = false'),
    ('opt_vec', 'if g.w.x.now.sticky && ve_leaves(g) { return ve_no(g, NO_EXITS()) }', ''),
    ('vec_loop', 'let signed = if product { ve_signed(m, g, a, 8) && ve_signed(m, g, b, 8) } else { ve_signed(m, g, a, 8) }', 'let signed = true'),
    ('vec_loop', 'let one = if back { 1 } else if w == 8 { 0 - 1 } else { 255 }', 'let one = if back { 1 } else { 0 - 1 }'),
    ('vec_loop', 'else { y = vc_op(m, g, O_VBSL(), VC_16B(), mask, y, old, 0) }', ''),
    ('opt_vec', 'if step * t > low && step * t < high { g.w.x.now.most = t }', 'if step * t > low && step * t < high { g.w.x.now.most = t + 1 }'),
    ('opt_vec', 'g.w.x.near.d[k] == a && g.w.x.near.d[k + 1] == b) { k += 2 }', 'g.w.x.near.d[k] == a) { k += 2 }'),
    ('opt_vec', 'if other < 0 { g.w.x.now.keep = true }', ''),
    ('opt_vec', 'if op == O_ADD() || op == O_XOR() { return false }', 'if op == O_ADD() { return false }'),
    ('opt_vec', 'if !fine { g.w.x.now.keep = true }', ''),
    ('opt_vec', 'if !g.w.v.exact { g.w.x.now.keep = true }', ''),
    ('opt_vec', 'if step == 0 || (step > 0) != end { return lp_addi(m, g, base, edge) }', 'if step == 0 || !end { return lp_addi(m, g, base, edge) }'),
    ('opt_vec', 'g.w.x.now.total = lp_bin(m, g, O_UMIN(), T_I64(), g.w.x.now.total, most)', ''),
    ('opt_vec', 'if masked && op >= O_SMIN() {', 'if false {'),
    ('opt_vec', 'mut plain = !(masked && op == O_AND())', 'mut plain = true'),
    ('opt_vec', 'let by_bits = if count + keep > bits { bits } else { ve_lane(count + keep) }', 'let by_bits = ve_lane(max2(count, keep))'),
    ('opt_vec', 'while !ve_signed(m, g, a, w) { w = w * 2 }', ''),
    ('opt_vec', 'if ve_kind(g, x) == VK_RED() { fine =', 'if ve_kind(g, x) == VK_RED() { fine = true || '),
    ('opt_vec', 'if (op == O_SUB() || op == O_SSUBT()) && !ve_member(g, m.ins.a[v], at) { return false }', ''),
    ('loop_facts', 'let extra = if closed { size } else { size - 1 }', 'let extra = size'),
    ('opt_loop', 'if lp_row_varies(m, g, r, lp_address(m, g, s)) { if lp_may_meet(m, g, s, v) { return false } }', 'if lp_row_varies(m, g, r, lp_address(m, g, s)) { }'),
    ('opt_loop', 'else if lp_cells_meet(m, g, s, v) { return false }', ''),
    ('opt_loop', 'moves = sure && clean\n', 'moves = clean\n'),
    ('opt_loop', 'if first != last { lp_front_index(m, g, r, last, n, site) }', ''),
    ('opt_loop', 'if up >= 1 { return 1 }\n        if down >= 0 { return 0 }', 'if up >= 0 { return 1 }\n        if down >= 0 { return 0 }'),
    ('opt_loop', 'if cc <= C_NE() && d != 0 { return 0 - 1 }', ''),
    ('opt_loop', '(op == O_MUL() || op == O_SMULT() || op == O_SHL()) && x + y > 3', 'op == O_SHL() && x + y > 3'),
    ('opt_unroll', 'let rounds = if copies == 1 { g.w.x.now.total } else { lp_bin(m, g, O_AND(), T_I64(), g.w.x.now.total,', 'let rounds = if copies == 1 { g.w.x.now.trip } else { lp_bin(m, g, O_AND(), T_I64(), g.w.x.now.trip,'),
    ('opt_unroll', 'if copies > 1 { ok = lp_both(m, g, ok, un_calm(m, g, g.w.s)) }', ''),
    ('opt_unroll', '        calm = un_calm(m, g, g.w.s)\n', ''),
    ('opt_unroll', 'if seen >= 0 { end = un_unless(m, g, end, rest, seen) }', ''),
    ('opt_unroll', 'un_rest(m, g, back, rest, g.w.b)', 'un_rest(m, g, back, rest, g.w.s)'),
    ('opt_unroll', 'let left = ir_cmp(m, C_NE(), T_I64(), x, all)', 'let left = ir_cmp(m, C_EQ(), T_I64(), x, all)'),
    ('opt_unroll', 'if a == b || g.w.x.uses.d[p] != 1 { break }', ''),
    ('opt_unroll', 'if !lp_within(g, x, 0 - UN_SMALL(), UN_SMALL()) { return US_WATCH() }', ''),
    ('opt_unroll', 'if g.w.x.red.d[row + UR_MODE()] == US_WATCH() && !alone { break }', ''),
    ('opt_unroll', '(n == 0 && g.w.x.uses.d[v] != 1 + un_far_uses(m, g, r, v))', '(n == 0 && g.w.x.uses.d[v] < 1)'),
    ('opt_unroll', 'seen = if seen < 0 { sum } else { lp_bin(m, g, O_OR(), T_I64(), seen, sum) }', 'seen = sum'),
    ('opt_unroll', 'if (m.ins.k[v] & MF_NT()) == 0 && !lp_valid(m, g, r, v) && !ve_checked(m, g, v) { return false }', ''),
    ('opt_unroll', 'if m.ins.op[s] == O_STORE() { if lp_may_meet(m, g, s, v) { return false } }', ''),
    ('opt_unroll', 'lp_cmp(m, g, C_ULT(), x, g.w.x.near.d[i + 2])', 'lp_cmp(m, g, C_ULE(), x, g.w.x.near.d[i + 2])'),
    ('opt_unroll', 'lp_cmp(m, g, C_NE(), x, lp_int(m, g, T_I32(), 0))', 'lp_int(m, g, T_I32(), 1)'),
    ('loops', "if (m.ins.k[v] & MF_NT()) != 0 && (lp_comes_early(", "if false && (lp_comes_early("),
    ('opt_forms', 'm.ins.x[v] = g.w.x.mem.d[i + 2] - low', 'm.ins.x[v] = g.w.x.mem.d[i + 2]'),
    ('opt_forms', 'if !g.w.v.exact || m.ins.op[g.w.v.trip] == O_SELECT() || !fm_goes_on(m, g, r, end) { return 0 - 1 }', ''),
    ('opt_forms', '    if size > (1 << 20) { return false }\n', '    if size > 0 { return true }\n'),
    ('opt_forms', 'if k == 1 || k == g.w.x.grp.d[at + FM_SIZE()] { return FW_INDEX() }', 'if k >= 1 { return FW_INDEX() }'),
    ('opt_forms', 'base = lp_row_mix(g, base, 1, start, 0 - by / step)', 'base = lp_row_mix(g, base, 1, start, 0)'),
    ('opt_forms', 'if same { same = lp_row_apart(', 'if same { lp_row_apart('),
    ('loops', 'lp_wrap(ty, m.ins.x[b] + m.ins.x[m.ins.b[a]])', 'lp_wrap(ty, m.ins.x[b])'),
    ('loop_facts', 'if lp_least(m, g, pre, low) < 0 || lp_least(m, g, pre, high) < 0 { return false }', ''),
    ('loop_facts', 'let edge = size - b2i(cc == C_LT() || cc == C_GT())', 'let edge = 0 - 1'),
    ('loop_facts', '    return lp_least(m, g, pre, last) >= 0\n', '    return true\n'),
    ('loop_facts', 'best = max2(best, 1 + g.w.v.far)', 'best = max2(best, 2 + g.w.v.far)'),
    ('loop_facts', ' || (at == b && b == g.w.v.skip)', ''),
    ('loop_facts', 'if least == LP_MIN() || lp_mul_wraps(least, d) { return LP_MIN() }', 'if least == LP_MIN() || lp_mul_wraps(least, d) { return 0 }'),
    ('opt_loop', 'if lp_is_guard(m, v) { guarded = true }', ''),
    ('opt_loop', 'return written && (valid || lp_cell_first(m, g, r))', 'return written'),
    ('opt_vec', 'if g.w.v.far >= 0 && g.w.v.far + size <= wide {', 'if size <= wide {'),
    ('opt_vec', 'if m.ins.b[c] == m.ins.b[e] || lp_order(m, g, pre, m.ins.b[c], m.ins.b[e]) >= 0 { return true }', 'return true'),
]


def edit(text, old, new):
    return text.replace(old, new, 1) if old in text else None


def build(where, edits):
    """The tool with some lines changed; an error message or None"""
    os.makedirs(where, exist_ok=True)
    texts = {f: open(f'{ROOT}/compiler/{f}.r').read() for f in FILES}
    for name, old, new in edits:
        texts[name] = edit(texts[name], old, new)
        if texts[name] is None: return f'STALE {name}: {old.strip()[:90]}'
    files = []
    for f in FILES:
        open(f'{where}/{f}.r', 'w').write(texts[f])
        files.append(f'{where}/{f}.r')
    env = dict(os.environ, NODBG='1', RUSH1=os.environ.get('RUSH1', f'{ROOT}/../../seed'))
    b = subprocess.run([f'{ROOT}/tools/build.sh', f'{where}/tool', *files], env=env, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    return f'BROKEN {b.stdout[-200:]}{b.stderr[-200:]}' if b.returncode else None


def run(where, edits, first, count):
    """What the evaluator says about the programs, the number of different outcomes"""
    bad = build(where, edits)
    if bad: return bad, -1
    pairs = []
    for k in range(first, first + count): pairs += [f'{ROOT}/build/fuzz/mut/{k}.rir', f'{where}/{k}.opt']
    t = subprocess.run([f'{where}/tool', 'lv', *pairs], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    e = subprocess.run([f'{ROOT}/build/eval', '-l3000000', '-d', '-q', *pairs], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    last = (e.stdout.strip().split('\n') or [''])[-1]
    n = re.search(r'(\d+) differ', last)
    if not n: last = f'tool {t.returncode} {t.stderr.strip()[-90:]} evaluator {e.returncode} {e.stderr.strip()[-90:]}'.replace('\n', ' ')
    if not n or int(n.group(1)) == 0:
        for k in range(first, first + count):
            if os.path.exists(f'{where}/{k}.opt'): os.remove(f'{where}/{k}.opt')
    first_bad = next((l for l in e.stdout.split('\n') if 'tasks,' not in l and l), '')
    return last + ('   ' + first_bad[:200] if n and int(n.group(1)) else ''), int(n.group(1)) if n else -1


if __name__ == '__main__':
    what, first, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    os.makedirs(f'{ROOT}/build/fuzz/mut', exist_ok=True)
    subprocess.run([sys.executable, f'{ROOT}/tools/loopgen.py', f'{ROOT}/build/fuzz/mut', str(first), str(count)], check=True)
    for i, f in enumerate(sorted(glob.glob(f'{ROOT}/tests/loops/rir/*.rir'))): shutil.copy(f, f'{ROOT}/build/fuzz/mut/{first - 1 - i}.rir')
    first, count = first - i - 1, count + i + 1
    with ThreadPoolExecutor(4) as pool:
        if what == 'variants':
            chosen = [int(x) for x in sys.argv[4:]] or range(len(VARIANTS))
            jobs = [(i, pool.submit(run, f'{ROOT}/build/var.{i}', VARIANTS[i], first, count)) for i in chosen]
            for i, j in jobs: print(f'{i:3} {j.result()[0]}', flush=True)
        else:
            chosen = [int(x) for x in sys.argv[4:]] or range(len(MUTATIONS))
            def base(i): return {'opt_unroll': turns(4), 'opt_forms': PLAIN}.get(MUTATIONS[i][0], ALL + SHORT)
            jobs = [(i, pool.submit(run, f'{ROOT}/build/mut.{i}', base(i) + [MUTATIONS[i]], first, count)) for i in chosen]
            for i, j in jobs:
                text, n = j.result()
                name, old, new = MUTATIONS[i]
                print(f'{i:3} {"found " if n > 0 else "MISSED" if n == 0 else text} {n:5}   {name}: {old.strip()[:90]}', flush=True)
