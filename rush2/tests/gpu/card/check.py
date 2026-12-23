"""check.py [cases.xz] [--library PATH] [--only WORD]

Checks the kernels of the compiler on a real card of NVIDIA. Needs Python 3.8 and the driver (525 or later), nothing of the toolkit;
Linux or Windows. Copies of this file and of cases.xz are enough.

Every case has a text in PTX, the memory before, and the memory and the failed check afterwards as the reference interpreter computes them.
The driver compiles each text with its own assembler; every byte has to be the same. Then follow: the same launch in two parts, and floating
point at the limit of the smallest normal number, where the manual does not say what a card does (a report, no mistake).
Prints a line for everything that differs, one with the counts and a block to send back. Exit status 1 when something differs."""
import ctypes as C, lzma, os, platform, struct, subprocess, sys

ERRORS = {218: 'the assembler refuses the text', 700: 'illegal address', 716: 'misaligned address', 715: 'illegal instruction', 719: 'launch failed', 714: 'hardware stack error', 702: 'timeout', 2: 'out of memory'}


def read_cases(path):
    data = lzma.open(path, 'rb').read()
    p, case, out = 0, None, []
    while p < len(data):
        q = data.index(b'\n', p); w = data[p:q].decode().split(' '); p = q + 1
        blank = lambda h: b'' if h == '-' else bytes.fromhex(h)
        if w[0] == 'case': case = dict(name=w[1], level=int(w[2]), grid=tuple(map(int, w[3:6])), address=[], memory=[]); out.append(case)
        elif w[0] == 'env': case['env'] = blank(w[1])
        elif w[0] == 'address': case['address'].append(tuple(map(int, w[1:])))
        elif w[0] == 'memory': case['memory'].append((int(w[1]), blank(w[2]), blank(w[3])))
        elif w[0] in ('sites', 'failed'): case[w[0]] = [int(x) for x in w[1:] if x]
        elif w[0] == 'text': n = int(w[1]); case['text'] = data[p:p + n]; p += n + 1
    return out


class Failed(Exception):
    pass


class Card:
    def __init__(s, path):
        names = [path] if path else ['nvcuda.dll'] if os.name == 'nt' else ['libcuda.so.1', 'libcuda.so']
        for n in names:
            try: s.lib = C.CDLL(n); break
            except OSError as e: why = e
        else: sys.exit(f'no driver of NVIDIA here: {why}')
        # The imitation in tests/gpu/fakecuda gives its functions only through cuGetProcAddress_v2
        s.f = {}
        s.call('cuInit', 0)
        v = C.c_int(); s.call('cuDriverGetVersion', C.byref(v)); s.version = v.value
        n = C.c_int()
        try: s.call('cuDeviceGetCount', C.byref(n)); count = n.value
        except AttributeError: count = 1
        if count == 0: sys.exit('the driver finds no card')
        s.dev = C.c_int(); s.call('cuDeviceGet', C.byref(s.dev), 0)
        b = C.create_string_buffer(200); s.call('cuDeviceGetName', b, 200, s.dev); s.name = b.value.decode()
        a = C.c_int(); s.call('cuDeviceGetAttribute', C.byref(a), 75, s.dev); s.sm = a.value * 10
        s.call('cuDeviceGetAttribute', C.byref(a), 76, s.dev); s.sm += a.value
        s.ctx = C.c_void_p(); s.fresh()

    def fresh(s):
        s.call('cuDevicePrimaryCtxRetain', C.byref(s.ctx), s.dev); s.call('cuCtxSetCurrent', s.ctx)
        s.stream = C.c_void_p(); s.call('cuStreamCreate', C.byref(s.stream), 0)

    def find(s, name):
        if name not in s.f:
            p = C.c_void_p(); st = C.c_int()
            get = s.lib.cuGetProcAddress_v2
            if get(name.encode(), C.byref(p), 12000, C.c_uint64(0), C.byref(st)) or not p.value: raise AttributeError(name)
            s.f[name] = C.CFUNCTYPE(C.c_int)(p.value)
        return s.f[name]

    def call(s, name, *a):
        e = s.find(name)(*a)
        if e: raise Failed(f'{name}: {ERRORS.get(e, "error")} ({e})')

    def module(s, text):
        m = C.c_void_p(); log = C.create_string_buffer(16384)
        opt = (C.c_int * 2)(5, 6); val = (C.c_void_p * 2)(C.cast(log, C.c_void_p).value, 16384)           # error log and its size
        t = C.create_string_buffer(text)
        try: s.call('cuModuleLoadDataEx', C.byref(m), t, 2, opt, val)
        except Failed as e: raise Failed(f'{e}\n      ' + log.value.decode(errors='replace').strip().replace('\n', '\n      '))
        return m

    def put(s, data):
        """New memory with these bytes"""
        p = C.c_uint64(); s.call('cuMemAlloc', C.byref(p), C.c_size_t(max(len(data), 16)))
        if data: b = C.create_string_buffer(data, len(data)); s.call('cuMemcpyHtoDAsync', p, b, C.c_size_t(len(data)), s.stream); s.call('cuStreamSynchronize', s.stream)
        return p

    def get(s, p, n):
        b = C.create_string_buffer(max(n, 1))
        if n: s.call('cuMemcpyDtoHAsync', b, p, C.c_size_t(n), s.stream); s.call('cuStreamSynchronize', s.stream)
        return b.raw[:n]


def launch(card, fun, head, record, grid, first, last, env):
    """Rounds first..last - 1 of the last axis that the launch uses; blocks of 32 x 4 threads"""
    axis = 2 if grid[2] > 1 else 1 if grid[1] > 1 else 0
    at = [0, 0, 0]; at[axis] = first
    size = list(grid); size[axis] = last - first
    block = [min(size[0], 32), min(size[1], 4), 1]
    blocks = [(a + b - 1) // b for a, b in zip(size, block)]
    vals = [C.c_uint64(record.value)] + [C.c_uint32(x) for x in (*grid, *at)] + [env]
    ptrs = (C.c_void_p * 8)(*[C.addressof(v) for v in vals])
    # Threads beyond the end of the axis would run rounds of the next part: only whole blocks are cut
    cfg = struct.pack('<6I2I2QQ', *blocks, *block, 0, 0, card.stream.value or 0, 0, 0)[:56]
    c = C.create_string_buffer(cfg, 64)
    card.call('cuLaunchKernelEx', c, fun, ptrs, None)
    card.call('cuStreamSynchronize', card.stream)


def run(card, case, parts):
    head = dict(zip(*[iter(case['text'].split(b'\n', 1)[0].decode().split()[3:])] * 2))
    entry = case['text'].split(b'\n', 1)[0].split(b' entry ')[1]
    m = card.module(case['text'])
    fun = C.c_void_p(); card.call('cuModuleGetFunction', C.byref(fun), m, entry)
    mem = [card.put(before) for _, before, _ in case['memory']]
    env = bytearray(case['env'].ljust(int(head['env']), b'\0'))
    for off, buf, add in case['address']: env[off:off + 8] = struct.pack('<Q', mem[buf].value + add)
    far = None
    if head['byref'] == '1': far = card.put(bytes(env)); arg = C.c_uint64(far.value)
    else: arg = C.create_string_buffer(bytes(env), len(env))
    g = case['grid']; axis = 2 if g[2] > 1 else 1 if g[1] > 1 else 0; n = g[axis]
    thick = (32, 4, 1)[axis]; mid = (n // 2) // thick * thick if parts == 2 else 0
    pieces = [(0, mid), (mid, n)] if mid else [(0, n)]
    failed = []
    for a, b in pieces:
        record = card.put(b'\xff' * 40)
        launch(card, fun, head, record, g, a, b, arg)
        r = struct.unpack('<5Q', card.get(record, 40)); card.call('cuMemFree', record)
        if r[0] != 2 ** 64 - 1:
            rounds = {x >> 32 for x in r}; at = [0, 0, 0]; at[axis] = a
            if len(rounds) != 1: raise Failed('the words of the record belong to different rounds')
            i = rounds.pop(); low = [x & 0xffffffff for x in r]
            wide = lambda l, h: struct.unpack('<q', struct.pack('<II', l, h))[0]
            failed = [case['sites'][low[0]], i % g[0] + at[0], i // g[0] % g[1] + at[1], i // g[0] // g[1] + at[2], wide(low[1], low[2]), wide(low[3], low[4])]
            break
    if failed != case['failed']: raise Failed(f'failed check (site, x, y, z, left, right): expected {case["failed"] or "none"}, got {failed or "none"}')
    # Parts behind a failed one did not run
    if not (failed and mid):
        for k, ((fmt, _, want), p) in enumerate(zip(case['memory'], mem)):
            got = card.get(p, len(want))
            if got != want: raise Failed(difference(k, fmt, want, got))
    for p in mem + ([far] if far else []): card.call('cuMemFree', p)
    card.call('cuModuleUnload', m)


def difference(k, fmt, want, got):
    size = (1, 1, 2, 2, 4, 4, 8, 2, 2, 4, 8)[fmt]
    bad = [i for i in range(0, len(want), size) if want[i:i + size] != got[i:i + size]]
    top = {7: 0x7c00, 8: 0x7f80, 9: 0x7f800000, 10: 0x7ff0000000000000}.get(fmt)
    nan = lambda b: top is not None and int.from_bytes(b, 'little') & ((1 << 8 * size - 1) - 1) > top
    if all(nan(want[i:i + size]) and nan(got[i:i + size]) for i in bad): return f'memory {k}: only other bits of NaN in {len(bad)} numbers (allowed by the language)'
    i = bad[0]
    return f'memory {k}: {len(bad)} of {len(want) // size} elements differ, first [{i // size}]: expected {want[i:i + size][::-1].hex()}, got {got[i:i + size][::-1].hex()}'


EDGE = b"""// rush-ptx 1 env 0 byref 0 dims 1 checks 0 entry edge
.version 7.0
.target sm_80
.address_size 64
.visible .entry edge(.param .u64 mem) {
	.reg .b64 %rd<2>;
	.reg .f32 %f<8>;
	ld.param.u64 %rd0, [mem];
	ld.global.f32 %f0, [%rd0];
	ld.global.f32 %f1, [%rd0+4];
	ld.global.f32 %f2, [%rd0+8];
	mul.rn.ftz.f32 %f3, %f0, %f1;
	st.global.f32 [%rd0+12], %f3;
	mov.f32 %f5, 0f00000000;
	fma.rn.ftz.f32 %f4, %f0, %f1, %f5;
	st.global.f32 [%rd0+16], %f4;
	div.rn.ftz.f32 %f6, %f0, %f2;
	st.global.f32 [%rd0+20], %f6;
	min.ftz.f32 %f7, %f0, %f2;
	st.global.f32 [%rd0+24], %f7;
	ret;
}
"""


def edge(card):
    """A product a hair below 2^-126 that rounding lifts to it: zero, or the smallest normal number?"""
    m = card.module(EDGE); fun = C.c_void_p(); card.call('cuModuleGetFunction', C.byref(fun), m, b'edge')
    p = card.put(struct.pack('<7I', 0x00ffffff, 0x3f000001, 0x40000000, 0, 0, 0, 0))
    v = C.c_uint64(p.value); ptrs = (C.c_void_p * 1)(C.addressof(v))
    c = C.create_string_buffer(struct.pack('<8I3Q', 1, 1, 1, 1, 1, 1, 0, 0, card.stream.value or 0, 0, 0)[:56], 64)
    card.call('cuLaunchKernelEx', c, fun, ptrs, None); card.call('cuStreamSynchronize', card.stream)
    return ' '.join(f'{x:08x}' for x in struct.unpack('<7I', card.get(p, 28))[3:])


def child(cases, lib, first):
    """Launches from number `first` on. After an error that breaks the card for this process it ends with status 3"""
    card = Card(lib); good = nans = bad = 0
    if first == 0: print(f'{card.name}, sm_{card.sm}, driver {card.version}, {platform.system()} {platform.machine()}; {len(cases) // 2} launches, each whole and in two parts')
    for i in range(first, len(cases)):
        c, parts = cases[i]
        try: run(card, c, parts); good += 1
        except Failed as e:
            if 'only other bits of NaN' in str(e): nans += 1; continue
            bad += 1
            print(f'  DIFFERENT {c["name"]} level {c["level"]}, {parts} part(s): {e}')
            # A driver call failed, not a comparison: the context may be broken
            if str(e).startswith('cu') and 'refuses' not in str(e): print('#', i + 1, good, nans, bad); sys.exit(3)
    print('#', len(cases), good, nans, bad)
    try: print('at the limit 2^-126 (product, fma, quotient, minimum):', edge(card))
    except Failed as e: print('at the limit 2^-126:', e)


def main():
    a = sys.argv[1:]; opt = {'--library': None, '--only': '', '--from': None}
    for k in opt:
        if k in a: i = a.index(k); opt[k] = a[i + 1]; del a[i:i + 2]
    path = a[0] if a else os.path.join(os.path.dirname(os.path.abspath(__file__)), 'cases.xz')
    cases = [(c, parts) for c in read_cases(path) if opt['--only'] in c['name'] for parts in (1, 2)]
    if opt['--from'] is not None: return child(cases, opt['--library'], int(opt['--from']))
    at = 0; sums = [0, 0, 0]; status = 3
    while status == 3 and at < len(cases):
        cmd = [sys.executable, os.path.abspath(__file__), path, '--only', opt['--only'], '--from', str(at)] + (['--library', opt['--library']] if opt['--library'] else [])
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        status, before = r.returncode, at
        for l in r.stdout.decode(errors='replace').splitlines():
            if l.startswith('# '): n = list(map(int, l.split()[1:])); at = n[0]; sums = [x + y for x, y in zip(sums, n[1:])]
            else: print(l, flush=True)
        if at == before: print(f'the process ended with status {status} at launch {at}'); sums[2] += 1; break
    good, nans, bad = sums
    print(f'result: {good} launches as expected, {nans} with other NaN, {bad} different, {len(cases) - at} not reached')
    if at < len(cases): bad += 1
    print('Please send all of this output back.' if bad else 'Everything agrees. Please send these lines back.')
    sys.exit(bool(bad) or good == 0)


main()
