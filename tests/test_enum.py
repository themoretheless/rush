"""Tests for Discriminated Unions (enum + match) in JIT, AOT, and --check diagnostics."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"


def run_jit_and_aot(work_dir: Path, name: str, src: str, expected: bytes, extra_flags=()):
    src_path = work_dir / f"{name}.r"
    src_path.write_text(src)

    # 1. Check
    chk = subprocess.run([compiler, *extra_flags, "--check", src_path], capture_output=True, timeout=10)
    assert chk.returncode == 0, (name, "check", chk.stderr)

    # 2. JIT
    jit = subprocess.run([compiler, *extra_flags, src_path], capture_output=True, timeout=10)
    assert jit.returncode == 0 and jit.stdout == expected, (name, "jit", jit)

    # 3. AOT
    asm_path = work_dir / f"{name}.s"
    exe_path = work_dir / f"{name}_aot"
    emit = subprocess.run([compiler, *extra_flags, "--emit-asm", src_path], capture_output=True, timeout=10)
    assert emit.returncode == 0, (name, "emit-asm", emit.stderr)
    asm_path.write_bytes(emit.stdout)
    subprocess.run(
        ["clang", "-arch", "arm64", "-Wl,-dead_strip", asm_path,
         build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe_path],
        check=True, timeout=10,
    )
    aot = subprocess.run([exe_path], capture_output=True, timeout=10)
    assert aot.returncode == 0 and aot.stdout == expected, (name, "aot", aot)


def must_fail(src: str, desc: str):
    p = subprocess.run([compiler, "--check", "-e", src], capture_output=True, timeout=10)
    assert p.returncode != 0, f"expected compile failure for {desc}, got rc=0: {src}"


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)

    # 1. Concrete unit enum + match expression & statement
    run_jit_and_aot(tmp, "unit_enum", """
enum Color { Red, Green, Blue }

fn code(c: Color) -> int {
  match c {
    Color.Red => 10,
    Green => 20,
    Blue => 30,
  }
}

let mut acc = code(Color.Red) + code(Color.Green) + code(Color.Blue)
let c = Color.Green
match c {
  Red => { acc += 1000 },
  _ => { acc += 7 },
}
acc
""", b"67\n")

    # 2. Concrete payload enums (int, float, str, struct), float match return, _ ignore
    run_jit_and_aot(tmp, "payload_enum", """
struct Pair { a: int, b: int }
enum Shape {
  Point,
  Circle(float),
  Box(int),
  Named(str),
  Custom(Pair),
}

fn area(s: Shape) -> float {
  match s {
    Shape.Point => 0.0,
    Shape.Circle(r) => 3.0 * r * r,
    Box(w) => float(w * w),
    Named(_) => 1.5,
    Custom(p) => float(p.a * p.b),
  }
}

let t = area(Shape.Point)
      + area(Shape.Circle(2))
      + area(Shape.Box(3))
      + area(Shape.Named("sq"))
      + area(Shape.Custom(Pair { a: 4, b: 5 }))
int(t * 2.0)
""", b"85\n")

    # 3. Generic enums (Option<T>, Result<T, E>), nested generics, pipes & spawn auto-await
    run_jit_and_aot(tmp, "generic_enum", """
enum Option<T> { None, Some(T) }
enum Result<T, E> { Ok(T), Err(E) }

fn unwrap_or<T, E>(r: Result<T, E>, def: T) -> T {
  match r {
    Ok(v) => v,
    Err(_) => def,
  }
}

fn map_opt(o: Option<int>, addv: int) -> Option<int> {
  match o {
    Option.None => Option.None,
    Option.Some(v) => Option.Some(v + addv),
  }
}

async fn compute(ok: int, x: int) -> Result<int, str> {
  if ok != 0 {
    return Result.Ok(x * 2)
  }
  return Result.Err("bad")
}

fn nested_inferred() -> Option<Result<int, str>> {
  Option.Some(Result.Ok(7))
}

let typed_none: Option<int> = Option.None
let sibling_if = if 0 != 0 { Option.Some(1) } else { Option.None }
let v_bidi = match typed_none { None => 1, Some(x) => x }
           + match sibling_if { None => 2, Some(x) => x }

let r1 = spawn compute(1, 20)
let r2 = spawn compute(0, 99)
let v1 = match r1 { Ok(x) => x, Err(_) => -1 }
let v2 = unwrap_or(r2, 5)
let o = Option.Some(10) | map_opt(3)
let v3 = match o { Some(x) => x, _ => 0 }

let oflt = Option.Some(3.5)
let ostr = Option.Some("hi")
let vflt = match oflt { Some(f) => int(f * 2.0), None => 0 }
let vstr = match ostr { Some(s) => len(s), None => 0 }

let nested = nested_inferred()
let v4 = match nested {
  None => 0,
  Some(inner) => match inner {
    Ok(x) => x,
    Err(_) => -1,
  },
}

let nested_match = match nested {
  None => 0,
  Option.Some(Result.Ok(x)) => x + 4,
  Some(Err(_)) => -1,
  _ => -2,
}

let nested2 = Option<Result<int, str>>.Some(Result<int, str>.Err("oops"))
let il1 = if let Some(Ok(x)) = nested {
  x
} else {
  -100
}
let il2 = if let Some(Ok(x)) = nested2 {
  x
} else if let Some(Err(_)) = nested2 {
  5
} else {
  0
}
let mut il_stmt = 0
if let Ok(x) = spawn compute(1, 4) {
  il_stmt += x
}
if let None = Option<int>.None {
  il_stmt += 2
}

v1 + v2 + v3 + v4 + vflt + vstr + nested_match + il1 + il2 + il_stmt + v_bidi
""", b"110\n", extra_flags=("--threads", "2"))

    # 4. Compile-time negative diagnostics
    must_fail("enum Empty {}", "empty enum")
    must_fail("enum Dup { A, A }\n0", "duplicate variant in enum decl")
    must_fail("enum E { A, B }\nmatch E.A { A => 1 }", "non-exhaustive match")
    must_fail("enum E { A, B }\nmatch E.A { A => 1, A => 2, B => 3 }", "duplicate arm in match")
    must_fail("enum E { A, B }\nmatch E.A { _ => 1, B => 2 }", "arm after wildcard")
    must_fail("enum E { A, B }\nmatch E.A { C => 1, _ => 2 }", "unknown variant in match")
    must_fail("enum E { A }\nenum F { A }\nmatch E.A { F.A => 1 }", "wrong qualifier in match")
    must_fail("enum E { A }\nE.B", "unknown variant in constructor")
    must_fail("enum E { A }\nE.A(1)", "payload passed to unit variant ctor")
    must_fail("enum E { A(int) }\nE.A", "missing payload in payload variant ctor")
    must_fail('enum E { A(int) }\nE.A("hi")', "wrong payload type in ctor")
    must_fail("enum E { A }\nmatch E.A { A(x) => x }", "payload pattern on unit variant")
    must_fail("enum E { A(int) }\nmatch E.A(1) { A => 1 }", "unit pattern on payload variant")
    must_fail('enum E { A, B }\nlet v = match E.A { A => 1, B => "no" }\nv', "mismatched arm expr types")
    must_fail("match 5 { _ => 1 }", "match on int")
    must_fail("struct S { x: int }\nmatch (S { x: 1 }) { _ => 1 }", "match on struct")
    must_fail("enum E { A }\nE { A: 1 }", "struct literal syntax on enum")
    must_fail("enum E { A(int) }\nlet x = E.A(1)\nx.A", "field access on enum value")
    must_fail("enum Option<T> { None, Some(T) }\nOption.None", "unconstrained unit variant without <T>")
    must_fail("enum Result<T, E> { Ok(T), Err(E) }\nResult.Ok(1)", "partially unconstrained Result without <T, E>")
    must_fail("enum Option<T> { None, Some(T) }\nenum Result<T, E> { Ok(T), Err(E) }\nlet n = Option.Some(Result<int, str>.Ok(1))\nmatch n { None => 0, Some(Ok(x)) => x }", "non-exhaustive nested match")
    must_fail("if let Some(x) = 5 { x } else { 0 }", "if let on non-enum")

print("Discriminated Unions (enum + match + nested patterns + if let + ctor inference) JIT, AOT and 22 diagnostics passed")
