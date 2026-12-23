"""Compares compiler/json.r with Python's json on hand-written, random and damaged texts, in both builds."""
import json, os, random, subprocess, sys

BUILD = sys.argv[1]
rnd = random.Random(7)

class Twice(Exception): pass

def pairs(p):
    d = {}
    for k, v in p:
        if k in d: raise Twice()
        d[k] = v
    return d

class Num(str): pass

def depth(v): return 1 + max([depth(x) for x in (v.values() if isinstance(v, dict) else v)] or [0]) if isinstance(v, (dict, list)) else 0

def reference(raw):
    """(ok, value): the same decision that json.r must take"""
    try: text = raw.decode('utf-8')
    except UnicodeDecodeError: return False, None
    def no(x): raise ValueError(x)
    try: v = json.loads(text, object_pairs_hook=pairs, parse_float=Num, parse_int=Num, parse_constant=no)
    except (ValueError, Twice, RecursionError): return False, None
    return depth(v) <= 128, v

def words(n): return ''.join(rnd.choice('ab z"\\/\n\t\x01é€😀0{}[],:') for _ in range(n))
def value(d):
    k = rnd.randrange(9 if d > 0 else 6)
    if k == 0: return rnd.choice([None, True, False])
    if k == 1: return rnd.choice([0, 1, -1, 2**53, 2**63 - 1, -2**63, 2**63, 10**30, rnd.randrange(-10**6, 10**6)])
    if k == 2: return rnd.choice([0.5, -1.25e-7, 1e300, 3.0])
    if k <= 5: return words(rnd.randrange(12))
    if k == 6: return [value(d - 1) for _ in range(rnd.randrange(5))]
    return {words(rnd.randrange(6)): value(d - 1) for _ in range(rnd.randrange(12))}

lines = []
for t in ['', ' ', '1', '01', '-', '-0', '-01', '1.', '.5', '1e', '1e+', '1e5', '1E-5', '1.5e3 ', '+1', '0x1', 'NaN', 'Infinity', 'tru', 'true', 'truee', 'nul', 'null', 'falsf', 'false',
          '"', '"a', '"\\"', '"\\x"', '"\\u12"', '"\\u12g4"', '"\\uD83D\\uDE00"', '"\\uD83D\\u0041"', '"\\uDE00"', '"\\ud83d"', '[', ']', '[]', '[1', '[1,', '[1,]', '[,1]', '[1 2]', '[[]]', '{', '}', '{}',
          '{"a"}', '{"a":}', '{"a":1,}', '{,}', '{"a" 1}', '{a:1}', "{'a':1}", '{"a":1 "b":2}', '{"a":1,"b":2}', '{"a":1,"a":1}', '[1]]', '{}{}', '1 2', '// c', '[1]// c', '"\t"', '"\x7f"',
          '[' * 128 + ']' * 128, '[' * 129 + ']' * 129, '[' * 100000, '{"a":' * 129 + '1' + '}' * 129, '{"a":' * 128 + '1' + '}' * 128,
          '9223372036854775807', '9223372036854775808', '-9223372036854775808', '-9223372036854775809', '18446744073709551615', '18446744073709551616', '99999999999999999999', '1' * 400]:
    lines.append(t.encode())
lines += [b'"\xff"', b'"\xc0\x80"', b'"\xc3"', b'"\xe0\x80\x80"', b'"\xed\xa0\x80"', b'"\xf4\x90\x80\x80"', b'"\xf0\x9f\x98\x80"', b'"\xf0\x9f\x98"', b'"\xe2\x82"', b'\xff', b'"\xf0\x80\x80\x80"', b'"\xc3\xa9\\n\xc3\xa9\\u00e9"', b'\xef\xbb\xbf1', b'"a\x00b"', b'\x00', b'"\\u0000"']
good = []
for _ in range(3000):
    v = value(4)
    t = json.dumps(v, ensure_ascii=rnd.random() < 0.5, indent=None, separators=rnd.choice([(',', ':'), (', ', ': '), (' ,\t', ' : ')])).encode()
    good.append(t); lines.append(t)
for _ in range(6000):                                              # damage
    t = bytearray(rnd.choice(good))
    for _ in range(rnd.randrange(1, 4)):
        if not t: break
        i = rnd.randrange(len(t)); k = rnd.randrange(4)
        if k == 0: del t[i]
        elif k == 1: t[i] = rnd.randrange(256)
        elif k == 2: t.insert(i, rnd.choice(b'"\\{}[],:0-eE.u'))
        else: j = rnd.randrange(len(t)); t[i], t[j] = t[j], t[i]
    lines.append(bytes(t))
lines = [l for l in lines if b'\n' not in l and b'\r' not in l]
path = os.path.join(BUILD, 'json_lines.txt')
open(path, 'wb').write(b'\n'.join(lines) + b'\n')
bad = 0
for exe in ('jsontest', 'jsontest.dbg'):
    out = subprocess.run([os.path.join(BUILD, exe), path], stdin=subprocess.DEVNULL, capture_output=True)
    if out.returncode or out.stderr: sys.exit(f'{exe}: status {out.returncode} {out.stderr[-600:]!r}')
    got = out.stdout.split(b'\n')[:-1]
    if len(got) != len(lines): sys.exit(f'{exe}: {len(got)} answers for {len(lines)} lines')
    accepted = 0
    for raw, line in zip(lines, got):
        ok, v = reference(raw)
        mine = not line.startswith(b'bad: ')
        half = line.endswith(b' half')
        if mine and not half: accepted += 1
        if half:
            if not ok or b'\\u' not in raw: bad += 1; print(exe, 'half', raw[:200], line[:200])
            continue
        if ok != mine: bad += 1; print(exe, 'accepts' if mine else 'refuses', raw[:200], line[:200]); continue
        if ok:
            back = json.loads(line, object_pairs_hook=pairs, parse_float=Num, parse_int=Num)
            if back != v or b' ' in line.replace(b' ', b'', 0)[:0]: bad += 1; print(exe, 'differs', raw[:200], line[:200])
print(f'json: {len(lines)} texts, {accepted} accepted, {bad} differences')
sys.exit(1 if bad else 0)
