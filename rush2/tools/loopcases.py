#!/usr/bin/env python3
"""Development aid: writes tests/loops/rir, small programs with loops at the edges of what the passes may do.

usage: loopcases.py DIR

Every case is the body of @k and the calls that try it. A call gives numbers of rounds and the data; the
functions of tools/loopgen.py fill the memory and make one number of it afterwards."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from loopgen import HELPERS, SIZE

MAX = (1 << 63) - 1
CASES = {}


def case(name, about, arrays, body, calls):
    """arrays: formats; @k gets (address of each, n, c); a call is (n, c, rooms, pokes): elements of each array and
    (array, place, value) written behind the random filling"""
    CASES[name] = (about, arrays, body, calls)


def loop(body, phis='', start='0', bound='%n', cc='lt', step=1, op='add', tail=''):
    """for i in start..bound; phis: lines of the header, the body gives %next and jumps to b9"""
    site = ', site 90' if op == 'saddt' else ''
    return f'''  jmp b1
b1:
  %i = phi.i64 [b0 {start}] [b9 %in]
{phis}  %go = icmp.{cc}.i64 %i, {bound}
  br %go, b2, b3
b2:
{body}  jmp b9
b9:
  %in = {op}.i64 %i, {step}{site}
  jmp b1
b3:
{tail}'''


rounds = [0, 1, 2, 3, 7, 8, 15, 16, 17, 31, 33, 64, 100]

case('masked_least', 'A minimum that few rounds take part in, with a first value that fits no lane of the bytes',
     ['u8'], loop('''  %x = load.u8 %a0[%i]
  %q = icmp.ult.i64 %x, 40
  br %q, b4, b9b
b4:
  %m1 = smin.i64 %m, %x
  jmp b9b
b9b:
  %m2 = phi.i64 [b2 %m] [b4 %m1]
''', '  %m = phi.i64 [b0 %c] [b9 %m2]\n', tail='  ret %m\n'), [(n, c, [n], []) for n in rounds for c in (1 << 40, -5, 300, 20)])

case('masked_and', 'Bits that stay when few rounds take part',
     ['u8'], loop('''  %x = load.u8 %a0[%i]
  %q = icmp.ult.i64 %x, 40
  br %q, b4, b9b
b4:
  %m1 = and.i64 %m, %x
  jmp b9b
b9b:
  %m2 = phi.i64 [b2 %m] [b4 %m1]
''', '  %m = phi.i64 [b0 %c] [b9 %m2]\n', tail='  ret %m\n'), [(n, c, [n], []) for n in rounds for c in (-1, 0x7f00ff, 1 << 50)] + [(32, c, [32], [(0, k, 200) for k in range(32)]) for c in (-1, 1 << 50, 0x12345)])

case('sum_before', 'The sum without the last element is asked for as well',
     ['i32'], '''  jmp b2
b2:
  %i = phi.i64 [b0 0] [b2 %in]
  %s = phi.i64 [b0 %c] [b2 %s1]
  %x = load.i32 %a0[%i*4]
  %s1 = saddt.i64 %s, %x, site 1
  %in = add.i64 %i, 1
  %go = icmp.lt.i64 %in, %n
  br %go, b2, b3
b3:
  %r = mul.i64 %s, 31
  %r2 = add.i64 %r, %s1
  ret %r2
''', [(n, c, [max(n, 1)], []) for n in rounds for c in (0, 7)])

case('swinging', 's = x - s changes its sign every round and is no sum',
     ['i16'], loop('''  %x = load.i16 %a0[%i*2]
  %s1 = sub.i64 %x, %s
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'), [(n, 3, [n], []) for n in rounds])

case('ends_at_the_top', 'The last value of the counter is the last number there is',
     ['u8'], loop('''  %s1 = xor.i64 %s, %i
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', start='%c', bound=str(MAX), step=1, tail='  ret %s\n'), [(0, MAX - n, [1], []) for n in rounds + [40]])

case('over_the_top', 'The checked step of the counter fails in the last round',
     ['u8'], loop('''  %s1 = add.i64 %s, %i
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', start='%c', bound=str(MAX), step=3, op='saddt', tail='  ret %s\n'), [(0, MAX - n, [1], []) for n in rounds + [40, 41, 42]])

case('steps_of_three', 'Bounds that the counter jumps over',
     ['i64'], loop('''  %x = load.i64 %a0[%i*8]
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', step=3, tail='  ret %s\n'), [(n, 0, [n], []) for n in rounds] + [(100, 0, [100], [(0, 99, MAX)]), (100, 0, [100], [(0, 98, MAX), (0, 99, 5)])])

for name, places in (('sum_traps', [(0, 0), (0, 49), (0, 98), (0, 99)]),):
    case(name, 'A sum of i64 leaves its type in the first, a middle and the last round',
         ['i64'], loop('''  %x = load.i64 %a0[%i*8]
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
         [(100, 1 << 40, [100], [(a, p, MAX)]) for a, p in places] + [(100, -1, [100], [(0, 0, MAX), (0, 1, -MAX)]), (100, 5, [100], [(0, 98, MAX), (0, 99, -100)]), (100, 0, [100], [(0, 99, MAX - (1 << 41))])])

case('narrow_sum_traps', 'A sum of u32 above a start near the end of i64',
     ['u32'], loop('''  %x = load.u32 %a0[%i*4]
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [n], []) for n in rounds for c in (MAX - 5, MAX - (1 << 33), MAX - (1 << 40), -MAX)])

case('store_after_check', 'Nothing behind the failing check is stored for good, everything in front of it may be',
     ['i64', 'u8'], loop('''  %x = load.i64 %a0[%i*8] tag 1
  chkidx %x, 256, site 1
  store.u8 %x, %a1[%i] tag 2
''', tail='  ret 0\n'), [(n, 0, [n, n], [(0, p, 256)] if p < n else []) for n in (1, 16, 17, 40, 100) for p in (0, 15, 16, 39, 99, 1000)][:0] +
     [(n, 0, [n, n], [(0, k, 200) for k in range(n)]) for n in rounds] + [(40, 0, [40, 40], [(0, k, 3) for k in range(40)] + [(0, p, 256)]) for p in (0, 1, 15, 16, 31, 39)])

case('checked_map', 'Sums of i64 under a condition: what does not count must not trap',
     ['i64', 'i64'], loop('''  %x = load.i64 %a0[%i*8] tag 1
  %q = icmp.lt.i64 %x, 1000
  br %q, b4, b9b
b4:
  %y = saddt.i64 %x, %c, site 1
  jmp b9b
b9b:
  %z = phi.i64 [b2 %x] [b4 %y]
  store.i64 %z, %a1[%i*8] tag 2
''', tail='  ret 0\n'), [(n, MAX - 2000, [n, n], [(0, k, 3 * k) for k in range(n)] + [(0, p, v)]) for n in (16, 33) for p in (0, 7, 15) for v in (1 << 62, 999, -5, 1000)])

case('turned_store', 'Every second element from the end, only where the condition holds',
     ['i16', 'i16'], loop('''  %x = load.i16 %a0[%i*2] tag 1
  %last = add.i64 %n, -1
  %j = sub.i64 %last, %i
  %old = load.i16 %a1[%j*2] tag 2
  %q = icmp.gt.i64 %x, %old
  br %q, b4, b9b
b4:
  store.i16 %x, %a1[%j*2] tag 2
  jmp b9b
b9b:
''', tail='  ret 0\n'), [(n, 0, [n, n], []) for n in rounds])

case('turned_check_store', 'The place of a store under a condition is checked there',
     ['u8', 'u8'], loop('''  %x = load.u8 %a0[%i] tag 1
  %last = add.i64 %n, -1
  %j = sub.i64 %last, %i
  %q = icmp.gt.i64 %x, 100
  br %q, b4, b9b
b4:
  chkidx %j, %c, site 1
  store.u8 %x, %a1[%j] tag 2
  jmp b9b
b9b:
''', tail='  ret 0\n'), [(n, c, [n, max(n, c)], []) for n in rounds for c in {n, max(n - 1, 0), n // 2}])

case('find', 'The place of the first element that is equal',
     ['u8'], loop('''  %x = load.u8 %a0[%i]
  %q = icmp.eq.i64 %x, %c
  br %q, b4, b9b
b4:
  ret %i
b9b:
''', tail='  ret -1\n'), [(n, 7, [n], [(0, k, 9) for k in range(n)] + ([(0, p, 7)] if p < n else [])) for n in (0, 1, 16, 17, 100, 130) for p in (0, 1, 15, 16, 63, 64, 99, 129, 500)])

case('sum_until', 'A sum of what stands in front of the first zero, and how many there are',
     ['i32'], loop('''  %x = load.i32 %a0[%i*4]
  %q = icmp.eq.i64 %x, 0
  br %q, b3, b9b
b9b:
  %s1 = add.i64 %s, %x
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='''  %r = phi.i64 [b1 %s] [b2 %s]
  %k = phi.i64 [b1 %i] [b2 %i]
  %t = mul.i64 %r, 1000
  %u = add.i64 %t, %k
  ret %u
'''), [(n, 0, [n], [(0, k, 5 * k + 1) for k in range(n)] + ([(0, p, 0)] if p < n else [])) for n in (0, 1, 8, 33, 100) for p in (0, 3, 8, 16, 32, 99, 500)])

case('copy_until', 'Copies up to a zero; nothing behind it may change',
     ['u8', 'u8'], loop('''  %x = load.u8 %a0[%i] tag 1
  %q = icmp.eq.i64 %x, 0
  br %q, b4, b9b
b4:
  ret %i
b9b:
  store.u8 %x, %a1[%i] tag 2
''', tail='  ret %n\n'), [(n, 0, [n, n], [(0, k, k % 200 + 1) for k in range(n)] + ([(0, p, 0)] if p < n else [])) for n in (0, 1, 16, 50, 130) for p in (0, 15, 16, 47, 49, 129, 500)])

case('halves', 'Only the first of every two elements; the last one stands at the end of the object',
     ['i16'], loop('''  %j = mul.i64 %i, 2
  %x = load.i16 %a0[%j*2]
  %s1 = add.i64 %s, %x
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, 0, [max(2 * n - 1, 0)], []) for n in rounds])

case('neighbours', 'Every element gets a value made from the one two places in front of it',
     ['i32'], loop('''  %x = load.i32 %a0[%i*4]
  %y = add.i64 %x, 3
  %j = add.i64 %i, 2
  store.i32 %y, %a0[%j*4]
''', tail='  ret 0\n'), [(n, 0, [n + 2], []) for n in rounds])

case('shift_away', 'Bytes shifted by 8 or more, bits that come from the next byte',
     ['u16', 'u8', 'u8'], loop('''  %x = load.u16 %a0[%i*2] tag 1
  %h = shr.i64 %x, 8
  store.u8 %h, %a1[%i] tag 2
  %y = load.u8 %a1[%i] tag 2
  %g = shr.i64 %y, 8
  %w = shr.i64 %x, 5
  %v = add.i64 %w, %g
  store.u8 %v, %a2[%i] tag 3
''', tail='  ret 0\n'), [(n, 0, [n, n, n], []) for n in rounds])

case('count_halves', 'Counting in u16 lanes, up and down',
     ['u16', 'u16'], loop('''  %x = load.u16 %a0[%i*2]
  %y = load.u16 %a1[%i*2]
  %q = icmp.lt.i64 %x, %y
  %z = zext.i64 %q
  %s1 = add.i64 %s, %z
  %e = icmp.eq.i64 %x, %y
  %w = zext.i64 %e
  %t1 = sub.i64 %t, %w
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n  %t = phi.i64 [b0 0] [b9 %t1]\n', tail='  %r = mul.i64 %s, 1000\n  %r2 = add.i64 %r, %t\n  ret %r2\n'), [(n, 0, [n, n], [(1, 0, 1)] if n else []) for n in rounds])


case('find_at_the_end', 'The object ends with the element that is found: nothing behind it may be read',
     ['u8'], loop('''  %x = load.u8 %a0[%i]
  %q = icmp.eq.i64 %x, 7
  br %q, b4, b9b
b4:
  ret %i
b9b:
''', tail='  ret -1\n'), [(1000, 0, [p + 1], [(0, k, 9) for k in range(p)] + [(0, p, 7)]) for p in (0, 1, 15, 16, 40, 63, 64, 100)])

case('sums_until', 'Sums behind the exit leave their type, which must not trap',
     ['i64', 'i64'], loop('''  %x = load.i64 %a0[%i*8] tag 1
  %q = icmp.eq.i64 %x, 0
  br %q, b4, b9b
b4:
  ret %i
b9b:
  %y = saddt.i64 %x, %c, site 1
  store.i64 %y, %a1[%i*8] tag 2
''', tail='  ret -1\n'), [(n, MAX - 100, [n, n], [(0, k, 1 + k % 90) for k in range(n)] + [(0, p, 0), (0, p + 1, MAX), (0, n - 1, MAX)]) for n in (16, 33, 64) for p in (0, 1, 7, 8, 14)])

case('distance', 'The distance of two bytes needs one more bit on the way',
     ['u8', 'u8'], loop('''  %x = load.u8 %a0[%i] tag 1
  %y = load.u8 %a1[%i] tag 2
  %d = sub.i64 %x, %y
  %e = abs.i64 %d
  store.u8 %e, %a1[%i] tag 2
''', tail='  ret 0\n'), [(n, 0, [n, n], []) for n in rounds])

case('fixed_cell', 'One of the stores hits the element that every round reads',
     ['i32'], loop('''  %x = load.i32 %a0[%c*4]
  %y = add.i64 %x, %i
  store.i32 %y, %a0[%i*4]
''', tail='  ret 0\n'), [(n, c, [max(n, c + 1)], []) for n in rounds for c in (0, 5, 40)])

case('second_round', 'The second round and the last one are special',
     ['i32'], loop('''  %x = load.i32 %a0[%i*4]
  %q = icmp.eq.i64 %i, 1
  br %q, b4, b9b
b4:
  jmp b9b
b9b:
  %y = phi.i64 [b2 %x] [b4 1000]
  %s1 = add.i64 %s, %y
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, 0, [n], []) for n in rounds])

case('hill', 'An index that is largest in the middle',
     ['u8'], loop('''  %l = sub.i64 %n, %i
  %j = mul.i64 %i, %l
  chkidx %j, %c, site 1
  %s1 = add.i64 %s, %j
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [1], []) for n in (0, 1, 2, 10, 17) for c in (1, 24, 25, 26, 72, 73)])

case('hill_of_ten', 'The same with numbers that are known to fit',
     ['u8'], loop('''  %l = sub.i64 10, %i
  %j = mul.i64 %i, %l
  chkidx %j, %c, site 1
  %s1 = add.i64 %s, %j
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', bound='10', tail='  ret %s\n'), [(10, c, [1], []) for c in (1, 24, 25, 26)])

case('crossing', 'Two counters that move towards each other: the check fails in the middle only for some lengths',
     ['u8'], loop('''  %j = sub.i64 %n, %i
  %k = add.i64 %i, %c
  %q = icmp.lt.i64 %i, %k
  chk %q, site 1
  %p = icmp.ge.i64 %j, %i
  chk %p, site 2
  %s1 = add.i64 %s, %j
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [1], []) for n in (0, 1, 2, 3, 10) for c in (1, 0, -1, 5)])

case('later_load', 'With a check in the loop a store waits; the next rounds read what it stores',
     ['i32'], loop('''  %x = load.i32 %a0[%i*4]
  %q = icmp.lt.i64 %x, %c
  chk %q, site 1
  %y = add.i64 %x, 3
  %j = add.i64 %i, 9
  store.i32 %y, %a0[%j*4]
''', tail='  ret 0\n'), [(n, c, [n + 9], []) for n in rounds for c in (1 << 30, 500)])

case('read_back', 'With a check in the loop a store waits; the same round reads what it stores',
     ['i32'], loop('''  %x = load.i32 %a0[%i*4]
  %q = icmp.lt.i64 %x, %c
  chk %q, site 1
  store.i32 %i, %a0[%i*4]
  %z = load.i32 %a0[%i*4]
  %s1 = add.i64 %s, %z
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [n], []) for n in rounds for c in (1 << 30, 500)])


# ---- loops that stay scalar -------------------------------------------------------------------------------------
far = [(1 << 62) - 1, 1 << 62, (1 << 63) - 1, -(1 << 63), -(1 << 62), 1 << 55, -(1 << 55) - 1]

case('field_sum', 'The checked sum of a field: one large number at the start, in the middle or at the end',
     ['i64'], loop('''  %o = mul.i64 %i, 24
  %p = add.i64 %a0, %o
  %x = load.i64 %p[+8] ro
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
     [(n, c, [3 * n], [(0, 3 * k + 1, x)] if n else []) for n in (0, 1, 2, 7, 8, 9, 33) for k in sorted({0, n // 2, max(n - 1, 0)}) for c, x in [(0, far[0]), (far[0], far[1]), (5, far[2]), (-5, far[3]), (far[5], far[6])]])

case('there_and_back', 'A sum that leaves its type and comes back in the same turn',
     ['i64'], loop('''  %o = mul.i64 %i, 24
  %p = add.i64 %a0, %o
  %x = load.i64 %p[+8] ro
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
     [(n, c, [3 * n], [(0, 3 * k + 1, 1 << 62), (0, 3 * k + 4, x)]) for n in (2, 8, 9, 24) for k in sorted({0, 3, n - 2}) if k + 1 < n for c, x in [(1 << 62, -(1 << 62)), ((1 << 62) - 600, -(1 << 62)), (-(1 << 62), 1 << 62)]])

case('small_field_sum', 'The checked sum of a narrow field from a start near the end of the type',
     ['i32'], loop('''  %o = mul.i64 %i, 12
  %p = add.i64 %a0, %o
  %x = load.i32 %p[+4] ro
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
     [(n, c, [3 * n], [(0, 3 * k + 1, 1000 * k) for k in range(n)]) for n in (0, 1, 7, 8, 9, 40) for c in (0, (1 << 62) - 1, (1 << 62) - 30000, (1 << 63) - 30000, -(1 << 62) - 1, -(1 << 63))])

case('small_field_store', 'The same with a store in every round, so that no turn may be done twice',
     ['i32'], loop('''  %o = mul.i64 %i, 12
  %p = add.i64 %a0, %o
  %x = load.i32 %p[+4]
  %y = add.i64 %x, 1
  store.i32 %y, %p[+4]
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
     [(n, c, [3 * n], [(0, 3 * k + 1, 1000 * k) for k in range(n)]) for n in (0, 1, 7, 8, 9, 40) for c in (0, (1 << 62) - 1, (1 << 62) - 30000, (1 << 63) - 30000)])

case('seen_sum', 'Every round stores the sum so far: its order matters',
     ['i32', 'i64'], loop('''  %x = load.i32 %a0[%i*4] tag 1
  %s1 = saddt.i64 %s, %x, site 1
  store.i64 %s, %a1[%i*8] tag 2
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [n, n], [(0, k, 1000 * k) for k in range(n)]) for n in rounds for c in (0, (1 << 63) - 30000)])

case('seen_after', 'Every round stores the sum with its own number',
     ['i32', 'i64'], loop('''  %x = load.i32 %a0[%i*4] tag 1
  %s1 = saddt.i64 %s, %x, site 1
  store.i64 %s1, %a1[%i*8] tag 2
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [n, n], [(0, k, 1000 * k) for k in range(n)]) for n in rounds for c in (0, (1 << 63) - 30000)])

case('slow_climb', 'Numbers that are small in every turn carry the sum over the end of its type after hundreds of turns',
     ['u16'], loop('''  %o = mul.i64 %i, 6
  %p = add.i64 %a0, %o
  %x = load.u16 %p[+2] ro
  %y = shl.i64 %x, 42
  %s1 = saddt.i64 %s, %y, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [3 * n], []) for n in (900, 2300, 5000) for c in ((1 << 62) - 1, 0)])

case('over_and_back', 'Within one turn a sum passes the end of its type and comes back',
     ['i64'], loop('''  %o = mul.i64 %i, 24
  %p = add.i64 %a0, %o
  %x = load.i64 %p[+8] ro
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
     [(n, c, [3 * n], [(0, 3 * j + 1, 0) for j in range(n)] + [(0, 3 * k + 1, x), (0, 3 * k + 4, y), (0, 3 * k + 7, -x)]) for n in (8, 9, 24) for k in (0, 1, 4) for c, x, y in [((1 << 62) - 600, 1 << 62, 700), ((1 << 62) - 600, 1 << 62, 500), (-(1 << 62), -(1 << 62), -1)]])

case('wraps_on', 'The test of a counter that wraps never fails; the loop ends for another reason',
     ['i32'], loop('''  %k1 = add.i64 %k, 1
  %q = icmp.gt.i64 %k1, 20
  br %q, b3, b9b
b9b:
  %h = and.i64 %i, 7
  %x = load.i32 %a0[%h*4] ro
  %s1 = xor.i64 %s, %x
  %s2 = add.i64 %s1, %k
''', '  %s = phi.i64 [b0 0] [b9 %s2]\n  %k = phi.i64 [b0 0] [b9 %k1]\n', start='%c', bound='%n', cc='le', tail='''  %r = phi.i64 [b1 %s] [b2 %s]
  ret %r
'''), [(MAX - e, MAX - d, [8], []) for e in (0, 1) for d in (0, 1, 2, 3, 4, 7, 8, 9, 40)])

case('place_of_sum', 'The sum so far is an index: behind an overflow there is no such place',
     ['i64', 'u8'], loop('''  %x = load.i64 %a0[%i*8] ro
  %y = load.u8 %a1[%s] ro
  %s1 = saddt.i64 %s, %x, site 1
  %t1 = xor.i64 %t, %y
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n  %t = phi.i64 [b0 0] [b9 %t1]\n', tail='  ret %t\n'), [(n, 0, [n, n + 1], [(0, k, 1) for k in range(n)] + ([(0, p, MAX)] if p else [])) for n in (1, 7, 8, 9, 20) for p in sorted({0, 1, n // 2, n - 1}) if p < n])

case('place_of_new_sum', 'The new sum is an index at once',
     ['i64', 'u8'], loop('''  %x = load.i64 %a0[%i*8] ro
  %s1 = saddt.i64 %s, %x, site 1
  %y = load.u8 %a1[%s1] ro
  %t1 = xor.i64 %t, %y
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n  %t = phi.i64 [b0 0] [b9 %t1]\n', tail='  ret %t\n'), [(n, 0, [n, n + 1], [(0, k, 1) for k in range(n)] + ([(0, p, MAX)] if p else [])) for n in (1, 7, 8, 9, 20) for p in sorted({0, 1, n // 2, n - 1}) if p < n])

case('wide_field_store', 'A store in every round and a sum with one large number: no turn may be done twice',
     ['i64'], loop('''  %o = mul.i64 %i, 24
  %p = add.i64 %a0, %o
  %x = load.i64 %p[+8]
  %y = add.i64 %x, 1
  store.i64 %y, %p[+8]
  %s1 = saddt.i64 %s, %x, site 1
''', '  %s = phi.i64 [b0 %c] [b9 %s1]\n', tail='  ret %s\n'),
     [(n, c, [3 * n], [(0, 3 * k + 1, x)] if n else []) for n in (0, 1, 7, 8, 9, 33) for k in sorted({0, n // 2, max(n - 1, 0)}) for c, x in [(0, far[0]), (5, far[1]), (far[0], far[1])]])

case('table_map', 'Bytes through a table: the check of one byte fails',
     ['u8', 'u8'], loop('''  %x = load.u8 %a0[%i] tag 1
  chkidx %x, %c, site 1
  %y = load.u8 %a1[%x] tag 2
  %s1 = xor.i64 %s, %y
  %t1 = add.i64 %t, %s1
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n  %t = phi.i64 [b0 0] [b9 %t1]\n', tail='  %r = add.i64 %s, %t\n  ret %r\n'),
     [(n, c, [n, 256], [(0, k, k * 7 % 200) for k in range(n)] + ([(0, p, 250)] if p < n else [])) for n in rounds for p in (0, 1, n // 2, n - 1, 900) if p >= 0 for c in (256, 251, 250)])

case('table_put', 'The same with a store of the result: what was stored in front of the failing check stays',
     ['u8', 'u8'], loop('''  %x = load.u8 %a0[%i]
  chkidx %x, %c, site 1
  %y = load.u8 %a1[%x]
  store.u8 %y, %a0[%i]
''', tail='  ret 0\n'), [(n, c, [n, 256], [(0, k, k * 7 % 200) for k in range(n)] + ([(0, p, 250)] if p < n else [])) for n in rounds for p in (0, 1, n // 2, n - 1, 900) if p >= 0 for c in (256, 250)])

case('exit_or_limit', 'The index leaves its bounds or the loop ends before it does',
     ['i32', 'i32'], loop('''  %x = load.i32 %a0[%i*4]
  %y = and.i64 %x, 63
  %q = icmp.eq.i64 %y, 63
  br %q, b3, b9b
b9b:
  %j = add.i64 %i, 2
  chkidx %j, %c, site 1
  store.i32 %s, %a1[%j*4]
  %s1 = xor.i64 %s, %x
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='''  %r = phi.i64 [b1 %s] [b2 %s]
  ret %r
'''), [(n, c, [n, max(c, n + 2)], [(0, k, 64 * k) for k in range(n)] + ([(0, p, 63)] if p < n else [])) for n in rounds for p in (0, 5, n - 1, 900) if p >= 0 for c in sorted({n + 2, n + 1, n // 2, 3})])

case('in_step', 'Two counters that take the same steps, one of them two places ahead',
     ['i16', 'i32'], loop('''  %x = load.i16 %a0[%k*2] ro
  %y = mul.i64 %x, %x
  %j = and.i64 %y, 15
  %z = load.i32 %a1[%j*4] ro
  %s1 = add.i64 %s, %z
  %t1 = xor.i64 %t, %k
  %k1 = add.i64 %k, 1
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n  %t = phi.i64 [b0 0] [b9 %t1]\n  %k = phi.i64 [b0 2] [b9 %k1]\n', tail='''  %r = mul.i64 %s, 1000003
  %u = xor.i64 %r, %t
  %v = add.i64 %u, %k
  ret %v
'''), [(n, 0, [n + 2, 16], []) for n in rounds])

case('comes_round', 'With these numbers of rounds a pointer comes back to its first places long before the end',
     ['i64'], loop('''  %o = shl.i64 %i, 4
  %p = add.i64 %a0, %o
  %x = load.i64 %p[+0]
  %y = load.i64 %p[+8]
  %q = icmp.eq.i64 %x, %y
  br %q, b3, b9b
b9b:
  %z = sub.i64 %x, %y
  %s1 = xor.i64 %s, %z
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='''  %r = phi.i64 [b1 %s] [b2 %s]
  ret %r
'''), [(n, 0, [80], [(0, k, 3 * k * k) for k in range(80)] + [(0, 70, 1), (0, 71, 1)]) for n in ((1 << 60) + 5, (1 << 60) + 8, (1 << 60) + 34, (1 << 61) + 16, 35, 36, 30)])

case('downwards', 'A counter that falls, with a field and a table',
     ['i32', 'u8'], loop('''  %j = sub.i64 %n, %i
  %k = mul.i64 %j, 12
  %p = add.i64 %a0, %k
  %x = load.i32 %p[-8] ro
  %h = and.i64 %x, 31
  %y = load.u8 %a1[%h] ro
  %s1 = mul.i64 %s, 31
  %s2 = add.i64 %s1, %y
''', '  %s = phi.i64 [b0 0] [b9 %s2]\n', tail='  ret %s\n'), [(n, 0, [3 * n, 32], []) for n in rounds])

case('last_but_one', 'The checked step of a counter fails in the last round, behind a loop that stays scalar',
     ['i32'], loop('''  %k = and.i64 %i, 7
  %x = load.i32 %a0[%k*4] ro
  %h = and.i64 %x, 7
  %y = load.i32 %a0[%h*4] ro
  %s1 = xor.i64 %s, %y
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', start='%c', bound='%n', cc='le', step=1, op='saddt', tail='  ret %s\n'), [(MAX - e, MAX - d, [8], []) for e in (0, 1, 2) for d in (0, 1, 2, 7, 8, 9, 40)])


case('lookup_store', 'Results of lookups are stored: those of the rounds in front of a failing check stay',
     ['u8', 'i32', 'i32'], '  extent %a0, %n, 1\n' + loop('''  %x = load.u8 %a0[%i] tag 1
  chkidx %x, %c, site 1
  %y = load.i32 %a1[%x*4] tag 2
  %z = add.i64 %y, %i
  store.i32 %z, %a2[%i*4] tag 3
''', tail='  ret 0\n'), [(n, c, [n, 256, n], [(0, k, k * 7 % 200) for k in range(n)] + ([(0, p, 250)] if p < n else [])) for n in rounds for p in (0, 1, n // 2, n - 1, 900) if p >= 0 for c in (256, 250)])

case('lookup_moves', 'A round changes the index that a later round of the same turn reads',
     ['u8', 'u8'], '  %m = add.i64 %n, 3\n  extent %a0, %m, 1\n' + loop('''  %x = load.u8 %a0[%i]
  chkidx %x, %c, site 1
  %y = load.u8 %a1[%x]
  %j = add.i64 %i, 3
  store.u8 %y, %a0[%j]
''', tail='  ret 0\n'), [(n, c, [n + 3, 256], [(1, k, (k * 5 + 1) % 256) for k in range(256)] + [(0, k, k) for k in range(n + 3)]) for n in rounds for c in (256, 200, 60)])

case('lookup_until', 'The indices end where a zero stands, and a round reads two of them; behind the zero nothing may be read',
     ['u8', 'i32'], '  extent %a0, %c, 1\n' + loop('''  %x = load.u8 %a0[%i] ro
  %q = icmp.eq.i64 %x, 0
  br %q, b3, b9b
b9b:
  %y = mul.i64 %x, 3
  chkidx %y, 300, site 1
  %z = load.i32 %a1[%y*4] ro
  %s1 = add.i64 %z, %i
  %s2 = xor.i64 %s, %s1
''', '  %s = phi.i64 [b0 0] [b9 %s2]\n', tail='''  %r = phi.i64 [b1 %s] [b2 %s]
  ret %r
'''), [(n, c, [c, 300], [(0, k, 1 + k % 99) for k in range(c)] + [(0, c - 1, 0)] + ([(0, p, 120)] if p < c - 1 else [])) for c in (1, 2, 7, 8, 9, 40) for n in (c, 1000) for p in (0, 3, 6, 900)])

case('lookup_in_table', 'Data have to pass a test in every round, for all rounds of a turn at once',
     ['i32', 'i32'], '  extent %a0, %n, 4\n' + loop('''  %x = load.i32 %a0[%i*4] ro
  %q = icmp.ne.i64 %x, %c
  chk %q, site 1
  %h = and.i64 %x, 15
  %y = load.i32 %a1[%h*4] ro
  %s1 = mul.i64 %y, %i
  %s2 = xor.i64 %s, %s1
''', '  %s = phi.i64 [b0 1] [b9 %s2]\n', tail='  ret %s\n'), [(n, 7, [n, 16], [(0, k, 9) for k in range(n)] + ([(0, p, 7)] if p < n else [])) for n in rounds for p in (0, 1, n // 2, n - 1, 900) if p >= 0])

# ---- what is known about memory -----------------------------------------------------------------------------------
def zeros_at(n, p): return [(0, k, k % 200 + 1) for k in range(n)] + [(0, p, 0)]


def until_zero(bound='%n', front='', place='%i', base='%a0'):
    """Looks for a zero that is always there; only the statement in front tells how far one may read"""
    return front + loop(f'''  %j = add.i64 {place}, 0
  %x = load.u8 {base}[%j]
  %q = icmp.eq.i64 %x, 0
  br %q, b4, b9b
b4:
  ret %i
b9b:
''', bound=bound, tail='  ret -1\n')


case('find_in_less', 'The array is shorter than the loop is long, its last element ends the loop',
     ['u8'], until_zero(front='  extent %a0, %c, 1\n'), [(n, c, [c], zeros_at(c, c - 1)) for c in (1, 15, 16, 17, 40, 100) for n in (c, c + 1, c + 64, 1000)])

case('find_one_less', 'One element is missing at the end; that there is a first one is known',
     ['u8'], """  %m = add.i64 %n, -1
  extent %a0, %m, 1
  %two = icmp.lt.i64 %n, 2
  br %two, b20, b21
b20:
  ret -2
b21:
""" + until_zero().replace('[b0 ', '[b21 '), [(n, 0, [n - 1], zeros_at(n - 1, n - 2)) for n in (2, 16, 17, 18, 64, 65, 100, 130)])

case('find_backwards', 'From the end to the start; the place in front of the first element is not there',
     ['u8'], until_zero(bound='%m', front='  %m = add.i64 %n, 1\n  %b = add.i64 %a0, -1\n  extent %a0, %n, 1\n', base='%b', place='%back').replace('  %j = add', '  %back = sub.i64 %n, %i\n  %j = add'),
     [(n, 0, [n], zeros_at(n, 0)) for n in (1, 15, 16, 17, 33, 64, 100)])

case('first_is_not_there', 'The element of the first round is not there and not read, because its condition is false',
     ['u8', 'u8'], '  %b = add.i64 %a0, -1\n  extent %a0, %n, 1\n  extent %a1, %n, 1\n' + loop('''  %w = load.u8 %a1[%i] tag 2
  %q = icmp.ne.i64 %w, 0
  br %q, b4, b9b
b4:
  %x = load.u8 %b[%i] tag 1
  %s2 = xor.i64 %s, %x
  jmp b9b
b9b:
  %s1 = phi.i64 [b2 %s] [b4 %s2]
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, 0, [n, n], [(1, k, k * 7 % 3) for k in range(n)]) for n in (1, 16, 33, 64)])

case('check_in_front', 'A check in front of the loop shows one element less than the last round needs, which not every round looks at',
     ['u8'], '  %m = add.i64 %n, -1\n  chkidx %m, %c, site 5\n  %l = add.i64 %n, 1\n' + loop('''  %x = load.u8 %a0[%i]
  %q = icmp.ult.i64 %x, 100
  br %q, b4, b9b
b4:
  chkidx %i, %c, site 1
  %s2 = add.i64 %s, %i
  jmp b9b
b9b:
  %s1 = phi.i64 [b2 %s] [b4 %s2]
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', bound='%l', tail='  ret %s\n'), [(n, c, [n + 1], [(0, n, 5)]) for n in (1, 2, 15, 16, 31, 33, 47) for c in (n, n + 1, n + 2)])

case('checked_run', 'Checks in front show sixteen elements, one less than the rounds of the loop could read',
     ['u8'], """  chkidx %c, %n, site 5
  %e = saddt.i64 %c, 15, site 7
  chkidx %e, %n, site 6
  extent %a0, %n, 1
""" + until_zero(bound='16', place='%k').replace('  %j = add.i64 %k, 0', '  %k = add.i64 %i, %c\n  %j = add.i64 %k, 1'),
     [(n, c, [n], [(0, k, 9) for k in range(n)] + [(0, z, 0)]) for n, c, z in ((16, 0, 15), (17, 0, 16), (17, 1, 16), (40, 24, 39), (40, 23, 39), (40, 23, 30), (40, 25, 39))])

case('load_behind_check', 'A place that is only there when the first element passes its check',
     ['u8'], loop('''  %x = load.u8 %a0[%i] ro
  chkidx %x, 200, site 1
  %y = load.u8 %a0[%c] ro
  %z = add.i64 %x, %y
  %s1 = add.i64 %s, %z
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [max(n, 1)], [(0, 0, 250 if c else 5)]) for n in (0, 1, 16, 40) for c in (0, 1 << 40, -5000)])

case('known_when_counted', 'The places are there as soon as the counter of the inner loop is, which only runs behind a condition',
     ['u8', 'u8'], loop('''  %x = load.u8 %a0[%i] ro tag 1
  %q = icmp.ugt.i64 %x, 100
  br %q, b4, b9b
b4:
  jmp b5
b5:
  %k = phi.i64 [b4 0] [b6 %k1]
  %t = phi.i64 [b4 %s] [b6 %t1]
  %more = icmp.lt.i64 %k, 2
  br %more, b6, b7
b6:
  %y = load.u8 %b[%k] ro nt tag 2
  %t1 = add.i64 %t, %y
  %k1 = add.i64 %k, 1
  jmp b5
b7:
  jmp b9b
b9b:
  %s1 = phi.i64 [b2 %s] [b7 %t]
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n').replace('  jmp b1\nb1:', '  %b = add.i64 %a1, %c\n  jmp b1\nb1:', 1),
     [(n, c, [n, 40], [(0, k, 5 if c > 100 else k * 9 % 250) for k in range(n)]) for n in (0, 1, 2, 17, 40) for c in (0, 37, 1 << 40)])

case('cell_behind_check', 'The same for a cell that every round adds to',
     ['u8'], loop('''  %x = load.u8 %a0[%i] ro tag 1
  chkidx %x, 200, site 1
  %y = load.i64 %b[+0] tag 2
  %z = add.i64 %y, %x
  store.i64 %z, %b[+0] tag 2
''', tail='  ret 0\n').replace('  jmp b1\nb1:', '  %b = add.i64 %a0, %c\n  jmp b1\nb1:', 1), [(n, c, [n + 24], [(0, 0, 5 if 0 < c < 4096 else 250)] + [(0, k, k % 100) for k in range(1, n)]) for n in (1, 16, 40) for c in (n + 8 & -8, 1 << 40, -5000)])

case('next_of_checked', 'The index is checked, but the place read is the one behind it',
     ['u8', 'i32'], '  extent %a0, %n, 1\n  extent %a1, %c, 4\n' + loop('''  %x = load.u8 %a0[%i] ro
  %q = icmp.ne.i64 %x, 0
  br %q, b4, b9b
b4:
  chkidx %i, %c, site 1
  %o = shl.i64 %i, 2
  %p = add.i64 %a1, %o
  %y = load.i32 %p[+4] ro
  %s2 = add.i64 %s, %y
  jmp b9b
b9b:
  %s1 = phi.i64 [b2 %s] [b4 %s2]
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, n, [n, n], [(0, n - 1, 0)]) for n in (1, 4, 16, 17, 64)])

case('checked_by_another', 'The index is checked against another length than that of the array',
     ['u8', 'u8'], '  %m = add.i64 %n, 9\n  extent %a0, %n, 1\n  extent %a1, %c, 1\n' + loop('''  %x = load.u8 %a0[%i] ro
  %q = icmp.ult.i64 %i, %c
  br %q, b4, b9b
b4:
  chkidx %i, %m, site 1
  %y = load.u8 %a1[%i] ro
  %z = xor.i64 %x, %y
  %s2 = add.i64 %s, %z
  jmp b9b
b9b:
  %s1 = phi.i64 [b2 %s] [b4 %s2]
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [n, c], []) for n in (16, 17, 64, 100) for c in (1, n // 2, n - 1)])

case('two_tags', 'Two stores into one array, each under its own condition: one writes the even places, the other the odd ones',
     ['u8', 'u8'], '  extent %a0, %n, 1\n  %b = add.i64 %a1, %c\n  extent %a1, %n, 1\n  extent %b, %n, 1\n' + loop('''  %x = load.u8 %a0[%i] ro tag 1
  %q = icmp.ult.i64 %x, 100
  br %q, b4, b5
b4:
  store.u8 %x, %a1[%i] tag 2
  jmp b9b
b5:
  %y = xor.i64 %x, 255
  store.u8 %y, %b[%i] tag 3
  jmp b9b
b9b:
''', tail='  ret 0\n'), [(n, c, [n, n + c], [(0, k, 150 + k % 100 if k % 2 else k % 100) for k in range(n)]) for n in rounds for c in (0, 2, 8, 20)])


# What the front end would say about the memory: (array, number of elements that are there)
VALID = {'find': [(0, 'n')], 'sum_until': [(0, 'n')], 'copy_until': [(0, 'n'), (1, 'n')], 'sums_until': [(0, 'n'), (1, 'n')], 'store_after_check': [(0, 'n'), (1, 'n')],
         'later_load': [(0, 'n')], 'read_back': [(0, 'n')], 'turned_check_store': [(1, 'c')], 'under_check': [(0, 'n'), (1, 'c')], 'table_map': [(0, 'n')], 'table_put': [(0, 'n')]}


case('under_check', 'An element is read only where the condition holds, and its index is checked there',
     ['u8', 'i32'], loop('''  %x = load.u8 %a0[%i] tag 1
  %q = icmp.gt.i64 %x, 100
  br %q, b4, b9b
b4:
  chkidx %i, %c, site 1
  %y = load.i32 %a1[%i*4] tag 2
  %s2 = add.i64 %s, %y
  jmp b9b
b9b:
  %s1 = phi.i64 [b2 %s] [b4 %s2]
''', '  %s = phi.i64 [b0 0] [b9 %s1]\n', tail='  ret %s\n'), [(n, c, [n, c], []) for n in rounds for c in {n, max(n - 1, 0), n // 2, n + 3}])


def program(name):
    about, arrays, body, calls = CASES[name]
    body = ''.join(f'  extent %a{k}, %{n}, {SIZE[arrays[k]]}\n' for k, n in VALID.get(name, ())) + body
    k = len(arrays)
    head = ''.join(f'  %a{i} = param.i64 {i}\n' for i in range(k)) + f'  %n = param.i64 {k}\n  %c = param.i64 {k + 1}\n'
    # Names of blocks and values: the reader of the corpus wants numbers
    out = [f'; {about}', f'func @k({", ".join(["i64"] * (k + 2))}) -> (i64) {{', 'b0:', head + body + '}', '']
    out += [h() for h in HELPERS]
    for j, (n, c, rooms, pokes) in enumerate(calls):
        lines = [f'func @main_{j}() -> (i64) {{', 'b0:']
        for i, (fmt, room) in enumerate(zip(arrays, rooms)):
            size = SIZE[fmt]
            lines.append(f'  %p{i} = slot.i64 {max(room, 1) * size} align {size}')
            lines.append(f'  call @fill_int(%p{i}, {room}, {j * 7 + i + 1}, {1023 if size > 1 else 255}, {-500 if fmt[0] == "i" else 0}, {size})')
            for a, p, x in pokes:
                if a == i: lines.append(f'  store.{fmt} {x}, %p{i}[{p * size}]')
        lines.append(f'  %r = call.i64 @k({", ".join(f"%p{i}" for i in range(k))}, {n}, {c})')
        for i, (fmt, room) in enumerate(zip(arrays, rooms)):
            lines.append(f'  %h{i} = call.i64 @hash_bytes(%p{i}, {room * SIZE[fmt]})')
            lines.append(f'  callx @rt_test_print(%h{i})')
        out += lines + ['  ret %r', '}', '']
    return numbered('\n'.join(out))


def numbered(text):
    """Values and blocks get numbers, function by function"""
    import re
    out = []
    for part in re.split(r'(?m)^(?=func )', text):
        names = {}
        def num(m):
            if m.group(0) not in names: names[m.group(0)] = len(names)
            return f'%{names[m.group(0)]}'
        blocks = {}
        def blk(m):
            if m.group(0) not in blocks: blocks[m.group(0)] = len(blocks)
            return f'b{blocks[m.group(0)]}'
        lines = []
        for l in part.split('\n'):
            if l.startswith(';') or l.startswith('func'): lines.append(l); continue
            lines.append(re.sub(r'\bb\d+b?\b', blk, re.sub(r'%\w+', num, l)))
        out.append('\n'.join(lines))
    return ''.join(out)


if __name__ == '__main__':
    os.makedirs(sys.argv[1], exist_ok=True)
    for name in CASES:
        with open(f'{sys.argv[1]}/{name}.rir', 'w') as f: f.write(program(name))
