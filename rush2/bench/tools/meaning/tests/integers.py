#!/usr/bin/env python3
"""What constants, integers and characters become: sections 2.1 (rule 4) and 2.6 of the specification, line by line."""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import run  # noqa: E402

HASH = """fn hash(data: [u8]) -> u64 {
    mut h = 5381
    for b in data { h = h *% 33 ^ b }
    h
}
"""
# what the text says, declarations, the body of main, what comes out: the printed text, or the beginning of the message
CASES = [
    ("let: a name for the number", "", "let m = 0x5555555555555555; mut x: u64 = 0xffffffffffffffff; x &= m; print(x)", "6148914691236517205"),
    ("let: beside a float", "", "let k = 3; let f: f32 = 0.5; print(f * k)", "1.5"),
    ("mut: an int from its first line", "", "mut h = 0; let x: u64 = 1; h ^= x; print(h)", "mistake"),
    ("mut: a part of a value is an int", "", "let (a, b) = (0, 1); let x: u64 = 1; print(a ^ x)", "mistake"),
    ("mut 0.0: the first float is an f32", "", "let x: [f32] = [0.1, 0.2, 0.3]; mut s = 0.0; for e in x { s += e }; print(s)", "0.6"),
    ("mut 0.0: the first float is an f64", "", "let x: [f64] = [0.1, 0.2, 0.3]; mut s = 0.0; for e in x { s += e }; print(s)", "0.6000000000000001"),
    ("an int for a u64, it fits", HASH, 'print(hash("ten letter".bytes()))', None),
    ("an int for a u64, it does not fit", HASH, 'print(hash("eleven char".bytes()))', "trap"),
    ("a constant that does not fit", "", "let b: u8 = 300; print(b)", "mistake"),
    ("all values fit", "fn f(x: u8) -> u32 { x }", "print(f(200))", "200"),
    ("not all values fit", "fn f(x: u32) -> u8 { x }", "print(f(200))", "mistake"),
    ("a signed one for a u64", "fn f(x: i32) -> u64 { x }", "print(f(200))", "mistake"),
    ("an f64 for an f32", "fn f(x: f64) -> f32 { x }", "print(f(0.5))", "mistake"),
    ("an integer for a float", "fn f(x: int) -> f32 { x }", "print(f(7))", "7.0"),
    ("a char constant for a u8", "", "let b: u8 = 'a'; print(b)", "97"),
    ("a char constant above 127 for a u8", "", "let b: u8 = '\\u{e9}'; print(b)", "mistake"),
    ("a char for an int", "fn f(c: char) -> int { c }", "print(f('a'))", "97"),
    ("a char for a u8", "fn f(c: char) -> u8 { c }", "print(f('a'))", "mistake"),
    ("a char counts as its number", "", "print('0' + 3)", "51"),
    ("a char beside -%", "", "let t: [u8] = [51, 52]; print(t[0] -% '0')", "mistake"),
    ("small integers become an int", "", "let a: u8 = 200; print(a + a)", "400"),
    ("the type that holds both", "", "let a: u8 = 255; let b: u16 = 65535; print(a +% b)", "254"),
    ("no type holds both", "", "let a: u8 = 1; let b: i8 = 1; print(a +% b)", "mistake"),
    ("a u64 with an int", "", "let a: u64 = 1; let b = [1][0]; print(a + b)", "mistake"),
    ("the elements of a list are ints", "", "let xs = [1, 2]; let a: u64 = 1; print(a + xs[0])", "mistake"),
    ("[0; n] has ints", "", "mut xs = [0; 3]; let a: u64 = 1; xs[1] = a; print(xs[1])", "mistake"),
    ("[0; n] where another type is wanted", "", "mut xs: [u64; 3] = [0; 3]; let a: u64 = 1; xs[1] = a; print(xs[1])", "1"),
    ("a list where another type is wanted", "fn f(xs: [u64]) -> u64 { xs[1] }", "print(f([1, 0xffffffffffffffff]))", "18446744073709551615"),
    ("Some of a constant is an int", "", "let a: u64 = 1; print(a + (Some(1) ?? 2))", "mistake"),
    ("Some where another type is wanted", "fn f(x: u64?) -> u64 { x ?? 7 }", "print(f(Some(1)) + f(None))", "8"),
    ("constants beside an f32 in a list", "", "let x: f32 = 0.5; let xs = [1, x]; print(xs[0] + xs[1])", "1.5"),
    ("the type of the left side", "", "let a: u8 = 129; let b: u64 = 1; print(a << b)", "2"),
    ("op= goes back, it fits", "", "mut a: u32 = 1; let b: u64 = 6; a ^= b; print(a)", "7"),
    ("op= goes back, it does not fit", "", "mut a: u32 = 1; let b: u64 = 5000000000; a ^= b; print(a)", "trap"),
    ("op= of a small one", "", "mut a: u8 = 250; for _ in 0..6 { a += 1 }; print(a)", "trap"),
]

if __name__ == "__main__":
    bad = 0
    with tempfile.TemporaryDirectory() as folder:
        for number, (name, before, body, want) in enumerate(CASES):
            file = Path(folder) / f"case{number}.rush"
            file.write_text(before + "\nfn main() {\n    " + body.replace("; ", "\n    ") + "\n}\n")
            out = run.in_thread(str(file), [])
            got = f"{type(out).__name__.lower()}: {out}" if isinstance(out, Exception) else out.strip()
            good = got.split(":")[0] == want if want in ("trap", "mistake") else not isinstance(out, Exception) if want is None else got == want
            bad += not good
            if not good or "-v" in sys.argv:
                print(f"{'ok   ' if good else 'WRONG'} {name}: {got}" + ("" if good else f", not {want}"))
    print(f"{len(CASES)} cases, {bad} wrong")
    sys.exit(bad > 0)
