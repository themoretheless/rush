#!/usr/bin/env python3
"""unicode.py > std/core/unicode.rush      the tables of characters beyond ASCII, from the Unicode data of this Python

A table is a text of numbers: five bits in each character, the lowest first, 32 is added when more follow. `sets` holds the
positions where a set of characters begins and ends in turn, each as the distance from the one before. `cases` holds ranges of
characters that are equally far away from their other form: distance from the end of the last range, count, step, way * 2 + (1 for minus).
"""
import unicodedata as u

N = 0x110000
real = [i for i in range(N) if not 0xD800 <= i < 0xE000]


def number(v):
    out = ""
    while True:
        d = v & 31
        v >>= 5
        c = 48 + d + (32 if v else 0)
        out += chr(c + 1 if c >= 92 else c)
        if not v:
            return out


def sets(f):
    ends, inside = [], False
    for i in range(128, N + 1):
        now = i < N and not 0xD800 <= i < 0xE000 and bool(f(chr(i)))
        if now != inside:
            ends.append(i)
            inside = now
    last, out = 0, ""
    for e in ends:
        out += number(e - last)
        last = e
    return len(ends), out


def other(change):
    return {i: ord(change(chr(i))) for i in real if i >= 128 and len(change(chr(i))) == 1 and change(chr(i)) != chr(i)}


def cases(m):
    keys, out, count, last, i = sorted(m), "", 0, 0, 0
    while i < len(keys):
        best = (1, 1)
        for step in (1, 2):
            j = i
            while j + 1 < len(keys) and keys[j + 1] == keys[j] + step and m[keys[j + 1]] - keys[j + 1] == m[keys[i]] - keys[i]:
                j += 1
            if j - i + 1 > best[0]:
                best = (j - i + 1, step)
        n, step = best
        way = m[keys[i]] - keys[i]
        out += number(keys[i] - last) + number(n) + number(step) + number(way * 2 if way > 0 else -way * 2 + 1)
        last = keys[i + n - 1]
        i += n
        count += 1
    return count, out


def lines(name, kind, count, text, doc):
    print("/// " + doc)
    print('pub const %s: [%s; %d] = %s("%s")' % (name, kind, count, "spread" if kind == "u32" else "ranges", text))


up, low = other(str.upper), other(str.lower)
print("""//! Characters beyond ASCII, Unicode %s. Written by tools/unicode.py, which explains the texts; they become tables while a program is
//! compiled that needs them

/// Characters that are equally far away from their other form
pub struct CaseRange { from: u32, to: u32, step: u32, way: i32 }
/// The other form of c, c itself when there is none
pub fn other_case(table: [CaseRange], c: u32) -> u32 {
    let i = table.partition_point(|r| r.to < c)
    if i < table.len() && table[i].from <= c && (c - table[i].from) %% table[i].step == 0 { u32.wrapping(int(c) + table[i].way) } else { c }
}
/// Does c stand between a beginning and an end?
pub fn is_in(table: [u32], c: u32) -> bool { table.partition_point(|x| x <= c) %% 2 == 1 }

/// The next number of a table, and the position behind it
fn number(s: str, at: int) -> (int, int) {
    mut (v, shift, i) = (0, 0, at)
    loop {
        let b = int(s.byte_at(i))
        let d = if b > 92 { b - 49 } else { b - 48 }
        v += (d & 31) << shift
        shift += 5
        i += 1
        if d < 32 { return (v, i) }
    }
}
@comptime fn spread<n>(s: str) -> [u32; n] {
    mut (out, last, at) = ([u32(0); n], 0, 0)
    for i in 0..n { let (d, next) = number(s, at); last += d; at = next; out[i] = u32(last) }
    out
}
@comptime fn ranges<n>(s: str) -> [CaseRange; n] {
    mut (out, last, at) = ([CaseRange(0, 0, 1, 0); n], 0, 0)
    for i in 0..n {
        let (gap, a) = number(s, at)
        let (count, b) = number(s, a)
        let (step, c) = number(s, b)
        let (way, next) = number(s, c)
        at = next
        last += gap + (count - 1) * step
        out[i] = CaseRange(u32(last - (count - 1) * step), u32(last), u32(step), i32(if way %% 2 == 0 { way / 2 } else { -(way / 2) }))
    }
    out
}
""" % u.unidata_version)
lines("ALPHABETIC", "u32", *sets(str.isalpha), "Letters")
lines("NUMERIC", "u32", *sets(str.isnumeric), "Digits and other signs for numbers")
lines("PUNCTUATION", "u32", *sets(lambda c: u.category(c)[0] == "P"), "Punctuation")
lines("UPPER_ODD", "u32", *sets(lambda c: c.isupper() != (ord(c) in low)), "Capitals without a small form, and what has a small form but is no capital")
lines("LOWER_ODD", "u32", *sets(lambda c: c.islower() != (ord(c) in up)), "Small letters without a capital, and what has a capital but is no small letter")
lines("TO_UPPER", "CaseRange", *cases(up), "From small letters to capitals")
lines("TO_LOWER", "CaseRange", *cases(low), "From capitals to small letters")
