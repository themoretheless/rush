"""Tests for monomorphized generics across JIT, AOT, --check, and diagnostics."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush"


def invoke(args):
    return subprocess.run(args, capture_output=True, timeout=15)


def check_jit_and_aot(root, program, expected, io=False):
    src, asm, exe = root / "script.r", root / "out.s", root / "application"
    src.write_text(program)
    base_flags = ["--io"] if io else []

    chk = invoke([compiler, *base_flags, "--check", src])
    assert chk.returncode == 0, f"--check failed: {chk.stderr}"

    emit = invoke([compiler, *base_flags, "--emit-asm", src])
    assert emit.returncode == 0 and emit.stdout.startswith(b".text"), emit.stderr
    assert emit.stdout == invoke([compiler, *base_flags, "--emit-asm", src]).stdout
    asm.write_bytes(emit.stdout)
    subprocess.run(
        ["clang", "-arch", "arm64", "-Wl,-dead_strip", asm,
         build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe],
        check=True, timeout=15,
    )

    for cmd in ([compiler, *base_flags, src], [exe]):
        p = invoke(cmd)
        assert p.returncode == 0, f"{cmd} exited {p.returncode}: {p.stderr}"
        assert p.stdout == (str(expected) + "\n").encode(), (cmd, p.stdout, expected)


def check_reject(program, label):
    for flag in ("--check", "--emit-asm"):
        p = invoke([compiler, flag, "-e", program])
        assert p.returncode != 0, f"{label} ({flag}) unexpectedly succeeded"


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)

    # 1. Main generics positive suite (JIT + AOT + --check)
    check_jit_and_aot(root, (Path(__file__).resolve().parents[1] / "rush" / "generics_checks.r").read_text(), 1337)

    # 2. io_template / io_instance on generic struct (--io JIT + AOT)
    io_prog = """struct Box<T> { val: T, scale: float }
let tpl: Box<int>[] = io_template(Box { val: 42, scale: 1.5 })
let inst: Box<int> = io_instance(tpl)
if inst.val == 42 && int(inst.scale * 2.0) == 3 { 1337 } else { 1 }
"""
    check_jit_and_aot(root, io_prog, 1337, io=True)

    # 3. Disassembly works cleanly on generic specializations
    dis = invoke([compiler, "--disasm", "-e", "fn id<T>(x: T) -> T { return x }; id(7) + int(id(2.0))"])
    assert dis.returncode == 0 and b"=== ARM64 JIT Disassembly ===" in dis.stdout, dis.stderr

    # 4. Negative diagnostic cases
    negatives = [
        ("wrong_struct_arity", "struct Box<T> { v: T }; Box<int, float> { v: 1 }"),
        ("wrong_fn_arity", "fn id<T>(x: T) -> T { return x }; id<int, float>(1)"),
        ("bare_generic_type_field", "struct Box<T> { v: T }; struct Bad { b: Box }; 0"),
        ("bare_generic_type_param", "struct Box<T> { v: T }; fn f(x: Box) -> int { return 1 }; f(1)"),
        ("type_args_on_concrete", "struct Pt { x: int }; Pt<int> { x: 1 }"),
        ("type_args_on_non_generic_fn", "fn f(x: int) -> int { return x }; f<int>(1)"),
        ("empty_tparams", "struct Empty<> { x: int }; 0"),
        ("empty_fn_tparams", "fn bad<>() -> int { return 0 }; 0"),
        ("dup_tparams", "struct Dup<T, T> { a: T, b: T }; 0"),
        ("dup_fn_tparams", "fn bad<T, T>(x: T) -> T { return x }; 0"),
        ("conflict_fn_infer", "fn same<T>(a: T, b: T) -> T { return a }; same(1, 2.5)"),
        ("conflict_struct_infer", "struct Same<T> { a: T, b: T }; Same { a: 1, b: 2.5 }"),
        ("unbound_fn_tparam", "struct Box<T> { v: T }; fn zero<T>() -> Box<T> { return Box<T> { } }; zero()"),
        ("unbound_phantom_struct", "struct Phantom<T> { x: int }; Phantom { x: 1 }"),
        ("return_type_mismatch", "fn bad<T>(x: T) -> int { return x }; bad(1.5)"),
        ("return_generic_struct_mismatch", "struct Box<T> { v: T }; fn bad<T>(x: T) -> Box<T> { return x }; bad(1)"),
        ("let_type_mismatch", "let x: int = 1.5; x"),
        ("let_generic_mismatch", "struct Box<T> { v: T }; let b: Box<int> = Box<float> { v: 1.5 }; 0"),
        ("struct_field_mismatch", "struct Box<T> { v: T }; Box<int> { v: 1.5 }"),
        ("unknown_type_name", "fn f(x: NoSuchType) -> int { return 1 }; f(1)"),
        ("infinite_poly_struct", "struct Inf<T> { x: Inf<Box<T>> }\nstruct Box<T> { v: T }\nlet a = Inf<int> { }; 0"),
        ("bare_task_type", "fn f(t: Task) -> int { return 1 }; f(1)"),
        ("nested_task_type", "fn f(t: Task<Task<int>>) -> int { return 1 }; f(1)"),
        ("task_array_type", "fn f(xs: Task<int>[]) -> int { return 1 }; f(1)"),
        ("nested_task_array_type", "struct Box<T> { v: T }; fn f(xs: Task<Box<int>>[]) -> int { return 1 }; f(1)"),
        ("bare_generic_fn_angle", "fn id<T>(x: T) -> T { return x }; id<int>"),
        ("auto_await_int_field_err", "async fn f() -> int { return 1 }; f().x"),
        ("auto_await_pipe_int_field_err", "async fn f() -> int { return 1 }; f() | .x"),
        ("auto_await_let_mismatch", "struct Box<T> { v: T }; async fn f() -> Box<float> { return Box { v: 1.5 } }; let b: Box<int> = f(); 0"),
        ("auto_await_fn_arg_mismatch", "struct Box<T> { v: T }; fn takes_int_box(b: Box<int>) -> int { return b.v }; async fn f() -> Box<float> { return Box { v: 1.5 } }; takes_int_box(f())"),
        ("task_let_mismatch", "async fn f() -> float { return 1.5 }; let t: Task<int> = f(); 0"),
        ("task_race_mismatch", "async fn fi() -> int { return 1 }; async fn ff() -> float { return 1.5 }; task_race(fi(), ff())"),
        ("task_all_non_task", "task_all(42)"),
        ("wait_it_non_task", "fn wait_it<T>(t: Task<T>) -> T { return await t }; wait_it(42)"),
        ("pipe_await_non_task", "let x = 42; x | await"),
        ("pipe_await_double", "async fn f() -> int { return 1 }; f() | await | await"),
        ("dot_await_rejected", "async fn f() -> int { return 1 }; f().await"),
        ("pipe_await_dot_without_pipe", "struct Box<T> { v: T }; async fn f() -> Box<int> { return Box { v: 1 } }; f() | await.v"),
        ("pipe_wrong_arity", "fn add(a: int, b: int) -> int { return a + b }; 1 | add(2, 3)"),
        ("readonly_generic_struct_write", "readonly struct ReadBox<T> { val: T }; let b = ReadBox { val: 1 }; b.val = 2"),
        ("readonly_generic_field_write", "struct Tagged<T> { readonly key: int, val: T }; let t = Tagged { key: 1, val: 2 }; t.key = 3"),
        ("generic_update_type_mismatch", "readonly struct A<T> { v: T }; readonly struct B<T> { v: T }; let a = A { v: 1 }; B { ..a }"),
        ("generic_update_explicit_mismatch", "readonly struct A<T> { v: T }; let a = A { v: 1 }; A<float> { ..a }"),
    ]
    for label, prog in negatives:
        check_reject(prog, label)

    print(f"Generics JIT, AOT, --check, --disasm, io_template and {len(negatives)} diagnostics passed")
