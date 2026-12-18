"""Tests for scoped memory regions (`region { ... }`) and dual-mut no-alias checks."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush"


def run_jit_and_aot(work_dir: Path, name: str, src: str, expected: bytes, extra_flags=()):
    src_path = work_dir / f"{name}.r"
    src_path.write_text(src)

    chk = subprocess.run([compiler, *extra_flags, "--check", src_path], capture_output=True, timeout=15)
    assert chk.returncode == 0, (name, "check", chk.stderr)

    jit = subprocess.run([compiler, *extra_flags, src_path], capture_output=True, timeout=30)
    assert jit.returncode == 0 and jit.stdout == expected, (name, "jit", jit)

    asm_path = work_dir / f"{name}.s"
    exe_path = work_dir / f"{name}_aot"
    emit = subprocess.run([compiler, *extra_flags, "--emit-asm", src_path], capture_output=True, timeout=15)
    assert emit.returncode == 0, (name, "emit-asm", emit.stderr)
    asm_path.write_bytes(emit.stdout)
    subprocess.run(
        [
            "clang",
            "-arch",
            "arm64",
            "-Wl,-dead_strip",
            asm_path,
            build / "obj/aot_main.o",
            build / "librush_asm.a",
            "-o",
            exe_path,
        ],
        check=True,
        timeout=15,
    )
    aot = subprocess.run([exe_path], capture_output=True, timeout=30)
    assert aot.returncode == 0 and aot.stdout == expected, (name, "aot", aot)


def must_fail(src: str, desc: str, extra_flags=()):
    for mode in ("--check", "--emit-asm"):
        p = subprocess.run([compiler, *extra_flags, mode, "-e", src], capture_output=True, timeout=15)
        assert p.returncode != 0, f"expected compile failure ({mode}) for {desc}, got rc=0"


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)

    # 1. Basic region forms: int result, float result, statement form, nested regions, outer mut write
    run_jit_and_aot(
        tmp,
        "region_basic",
        """
struct Pair { a: int, b: int }

mut out = i64_buf(4)
mut side = 0

let r1 = region {
  mut tmp = i64_buf(4)
  tmp[0] = 10
  tmp[1] = 20
  let p = Pair { a: 3, b: 4 }
  out[0] = tmp[0] + p.a
  tmp[1] + p.b
}

let r2 = region {
  mut fb = f64_buf(3)
  fb[0] = 1.5
  fb[1] = 2.5
  fb[0] + fb[1] + 0.5
}

region {
  mut b = i64_buf(8)
  b[7] = 99
  side = b[7] + 1
  out[1] = side
}

let r3 = region {
  let x = 5
  let inner = region {
    mut b1 = i64_buf(3)
    b1[0] = 7
    let deeply = region {
      mut b2 = i64_buf(2)
      b2[1] = 11
      b2[1] + 1
    }
    b1[0] + deeply
  }
  mut b0 = i64_buf(2)
  b0[0] = x + inner
  b0[0]
}

r1 + int(r2 * 2.0) + out[0] + out[1] + r3
""",
        b"170\n",
    )

    # 2. Hot loop with large buffer allocations inside region (O(1) arena reset)
    run_jit_and_aot(
        tmp,
        "region_hot_loop",
        """
mut acc = 0.0
mut i = 0
while i < 5000 {
  let s = region {
    mut buf = f64_buf(4096)
    buf[0] = float(i)
    buf[4095] = 1.0
    buf[0] + buf[4095]
  }
  acc += s
  i += 1
}
// sum_{i=0..4999} (i + 1) = 5000 * 5001 / 2 = 12502500
int(acc)
""",
        b"12502500\n",
    )

    # 3. Early return (scalar) and break inside region, plus nested region + break
    run_jit_and_aot(
        tmp,
        "region_early_exit",
        """
fn early_ret(flag: int) -> int {
  let a = region {
    mut b = i64_buf(16)
    b[0] = 42
    if flag > 0 {
      return b[0] + 8
    }
    1
  }
  return a
}

mut loop_sum = 0
mut k = 0
while k < 10 {
  let step = region {
    mut tmp = i64_buf(32)
    tmp[0] = k
    if k == 5 {
      break
    }
    tmp[0]
  }
  loop_sum += step
  k += 1
}

// Also test nested region inside loop with break leaving inner & outer region frames cleanly
mut k2 = 0
mut nested_sum = 0
while k2 < 6 {
  let v = region {
    mut b1 = i64_buf(8)
    b1[0] = 10
    let w = region {
      mut b2 = i64_buf(8)
      b2[0] = 3
      if k2 == 3 {
        break
      }
      b2[0]
    }
    b1[0] + w
  }
  nested_sum += v
  k2 += 1
}

// Labeled break/continue exiting nested region frames cleanly
mut lbl_sum = 0
mut oi = 0
r_outer: while oi < 4 {
  oi += 1
  let rv = region {
    mut rb = i64_buf(8)
    rb[0] = oi * 10
    mut oj = 0
    while oj < 3 {
      oj += 1
      let inner_v = region {
        mut ib = i64_buf(8)
        ib[0] = oj
        if oi == 2 && oj == 2 {
          continue r_outer
        }
        if oi == 4 && oj == 1 {
          break r_outer
        }
        ib[0]
      }
      rb[0] += inner_v
    }
    rb[0]
  }
  lbl_sum += rv
}
// oi=1: 10 + 1 + 2 + 3 = 16
// oi=2: oj=1 -> +1, oj=2 -> continue r_outer (exits both regions cleanly)
// oi=3: 30 + 1 + 2 + 3 = 36
// oi=4: oj=1 -> break r_outer (exits both regions cleanly)
// lbl_sum = 16 + 36 = 52

// Allocate normally after early exits to verify heap/region state is clean
mut post = i64_buf(4)
post[0] = 7
early_ret(1) + early_ret(0) + loop_sum + nested_sum + lbl_sum + post[0]
""",
        b"159\n",
    )

    # 4. Multithreaded region inside spawn and par_for (--threads 4, JIT + AOT)
    run_jit_and_aot(
        tmp,
        "region_multithreaded",
        """
fn worker_task(base: int) -> int {
  mut total = 0
  mut iter = 0
  while iter < 200 {
    let part = region {
      mut scratch = i64_buf(256)
      scratch[0] = base
      scratch[255] = iter
      let inner = region {
        mut inner_buf = f64_buf(64)
        inner_buf[0] = 2.0
        int(inner_buf[0])
      }
      scratch[0] + scratch[255] + inner
    }
    total += part
    iter += 1
  }
  return total
}

let t1 = spawn { worker_task(1) }
let t2 = spawn { worker_task(2) }
let t3 = spawn { worker_task(3) }
let t4 = spawn { worker_task(4) }

let ch = chan(128)
par_for(0, 100, i => {
  let v = region {
    mut b = i64_buf(512)
    b[0] = i
    b[511] = 1
    b[0] + b[511]
  }
  send(ch, v)
})
close(ch)

mut psum = 0
mut c = 0
while c < 100 {
  psum += recv(ch)
  c += 1
}

let ssum = (t1 | await) + (t2 | await) + (t3 | await) + (t4 | await)
// 4 * (0..199 sum = 19900) + 200*(1+2+3+4 + 4*2) = 79600 + 3600 = 83200
// par_for: sum_{i=0..99} (i+1) = 5050
// total = 88250
ssum + psum
""",
        b"88250\n",
        extra_flags=("--threads", "4"),
    )

    # 5. Positive dual-mut distinct locals AND 1 readonly + 1 mut same local (softmax_into)
    run_jit_and_aot(
        tmp,
        "dual_mut_ok",
        """
use llm

fn swap_bufs(mut a: i64_buf, mut b: i64_buf) -> int {
  let t = a[0]
  a[0] = b[0]
  b[0] = t
  return a[0] + b[0]
}

mut x = i64_buf(2); x[0] = 10
mut y = i64_buf(2); y[0] = 25
let s = swap_bufs(x, y)

mut scores = f64_buf(3); scores[0] = 1.0; scores[1] = 2.0; scores[2] = 3.0
let ok = softmax_into(scores, scores)

s + ok + x[0] + y[0]
""",
        b"71\n",
    )

    run_jit_and_aot(
        tmp,
        "region_str_and_slice",
        """
mut acc = 0
for round in 0..3 {
  let step = region {
    mut b = i64_buf[1, 2, 3, 4, 5]
    mut sl = b[1..=3]
    sl[0] += 10
    let s = "round-" + "ok"
    let eq = s == "round-ok"
    mut fa = f32_buf[1.0, 2.0]
    let fb = f32_buf[3.0, 4.0]
    mut fc = f32_buf(1)
    let ok = f32_matmul(fa[0..2], fb, fc, 1, 2, 1)
    let d = f32_dot(fa, fb)
    b[1] + sl[2] + len(s) + eq + ok + int(fc[0] + d)
  }
  acc += step
}
acc
""",
        b"144\n",
    )

    # 6. Negative compile-time escape checks for region { ... }
    region_negative_cases = [
        (
            "return i64_buf from region",
            "let b = region { mut x = i64_buf(4); x }; len(b)",
        ),
        (
            "return struct from region",
            "struct S { x: int }\nlet s = region { S { x: 1 } }; s.x",
        ),
        (
            "return tuple from region",
            "let t = region { (1, 2) }; t.0",
        ),
        (
            "return record from region",
            "let r = region { { a: 1, b: 2 } }; r.a",
        ),
        (
            "return enum from region",
            "enum Opt { None, Some(int) }\nlet o = region { Opt.Some(5) }; 0",
        ),
        (
            "return array from region",
            "let a = region { mut xs = array(2, 1); xs }; len(a)",
        ),
        (
            "return str from region",
            'let s = region { "hi" }; len(s)',
        ),
        (
            "assign region buffer to outer mut local",
            "mut outer = i64_buf(2)\nregion { mut inner = i64_buf(2); outer = inner; 0 }\nlen(outer)",
        ),
        (
            "assign region buffer into outer struct field",
            "struct Box { b: i64_buf }\nmut box = Box { b: i64_buf(1) }\nregion { mut inner = i64_buf(2); box.b = inner; 0 }\nlen(box.b)",
        ),
        (
            "store region buffer into outer array element",
            "mut outer = array(2, i64_buf(1))\nregion { mut inner = i64_buf(2); outer[0] = inner; 0 }\nlen(outer[0])",
        ),
        (
            "capture region-local reference into spawn",
            "region { mut b = i64_buf(2); let rb = b; let t = spawn { rb[0] }; await t }",
        ),
        (
            "pass region-local reference to async fn",
            "async fn rd(b: i64_buf) -> int { return b[0] }\nregion { mut b = i64_buf(2); let rb = b; let t = rd(rb); await t }",
        ),
        (
            "early return of region-local buffer from inside region",
            "fn f() -> i64_buf { region { mut b = i64_buf(4); return b }\n return i64_buf(1) }\nlen(f())",
        ),
        (
            "assign region slice to outer mut local",
            "mut outer = i64_buf[1, 2, 3]\nregion { mut b = i64_buf[4, 5, 6]; outer = b[0..2]; 0 }\nlen(outer)",
        ),
        (
            "append region str to outer mut str",
            'mut s = "a"\nregion { let b = "b"; s += b; 0 }\nlen(s)',
        ),
        (
            "return f32_buf from region",
            "let b = region { mut x = f32_buf[1.0, 2.0]; x }\nlen(b)",
        ),
    ]
    for desc, src in region_negative_cases:
        must_fail(src, desc)

    # 7. Negative dual-mut no-alias checks
    noalias_negative_cases = [
        (
            "direct call aliasing two mut params",
            "fn swap_bufs(mut a: i64_buf, mut b: i64_buf) -> int { return a[0] + b[0] }\nmut x = i64_buf(2)\nswap_bufs(x, x)",
        ),
        (
            "UFCS call aliasing two mut params",
            "fn swap_bufs(mut a: i64_buf, mut b: i64_buf) -> int { return a[0] + b[0] }\nmut x = i64_buf(2)\nx.swap_bufs(x)",
        ),
        (
            "pipe call aliasing two mut params",
            "fn swap_bufs(mut a: i64_buf, mut b: i64_buf) -> int { return a[0] + b[0] }\nmut x = i64_buf(2)\nx | swap_bufs(x)",
        ),
    ]
    for desc, src in noalias_negative_cases:
        must_fail(src, desc)

    # 8. Positive: zero-copy temporary readonly borrow in par_for and scope { ... }
    run_jit_and_aot(
        tmp,
        "par_for_borrow_loop",
        """
mut buf = i64_buf(4)
mut total = 0
mut round = 0
while round < 3 {
  buf[0] = round + 1
  buf[1] = round + 2
  buf[2] = round + 3
  buf[3] = round + 4

  let ch = chan(16)
  par_for(0, 4, i => {
    send(ch, buf[i] * 10)
  })
  close(ch)
  mut c = 0
  while c < 4 {
    total += recv(ch)
    c += 1
  }

  buf[0] += 100
  total += buf[0]
  round += 1
}
total
""",
        b"726\n",
        extra_flags=("--threads", "4"),
    )

    run_jit_and_aot(
        tmp,
        "scope_borrow_spawn",
        """
fn sum_slice(b: i64_buf, n: int) -> int {
  mut s = 0
  mut i = 0
  while i < n { s += b[i]; i += 1 }
  return s
}

fn early_in_scope(flag: int) -> int {
  mut local = i64_buf(3)
  local[0] = 5; local[1] = 6; local[2] = 7
  let r = scope {
    let t1 = spawn { sum_slice(local, 2) }
    if flag > 0 {
      return 99
    }
    t1 + local[2]
  }
  local[0] = 10
  return r + local[0]
}

mut data = i64_buf(4)
data[0] = 1; data[1] = 2; data[2] = 3; data[3] = 4

mut acc = 0
mut iter = 0
while iter < 3 {
  let res = scope {
    let done = atomic_i64(0)
    let t1 = spawn { sum_slice(data, 4) }
    let t2 = spawn { data[0] + data[3] }
    spawn { done.add(data[1] + data[2]) }
    let inner = scope {
      let t3 = spawn { data[2] }
      await t3
    }
    if iter == 2 {
      acc += 1000
      break
    }
    t1 + t2 + inner
  }
  data[0] += 10
  acc += res + data[0]
  iter += 1
}

acc + early_in_scope(1) + early_in_scope(0)
""",
        b"1215\n",
        extra_flags=("--threads", "4"),
    )

    # 8b. Range and range slices inside region { ... }
    run_jit_and_aot(
        tmp,
        "region_ranges",
        """
let res = region {
  let r: Range = (0..8).step(2).rev()
  mut b = i64_buf[10, 20, 30, 40, 50]
  let sub = b[1..^1]
  let rsub = b[(..).rev()]
  let s = "hello"[(..).rev()]
  (if s == "olleh" { 1 } else { 0 }) + r.start + sub[0] + rsub[0] + (0..5 | sum())
}
res
""",
        b"87\n",
    )

    # 9. Negative borrow / scope escape checks
    scope_negative_cases = [
        (
            "mutate outer mut buffer inside par_for",
            "mut b = i64_buf(4); par_for(0, 4, i => { b[i] = i }); b[0]",
        ),
        (
            "pass outer mut buffer to mut param inside par_for",
            "fn touch(mut x: i64_buf) -> int { return len(x) }\nmut b = i64_buf(4)\npar_for(0, 2, i => { touch(b) })\nb[0]",
        ),
        (
            "mutate outer mut buffer directly inside scope",
            "mut b = i64_buf(4); scope { b[0] = 1; 0 }; b[0]",
        ),
        (
            "mutate outer mut buffer inside spawn within scope",
            "mut b = i64_buf(4); scope { spawn { b[0] = 1 } }; b[0]",
        ),
        (
            "return unawaited Task out of scope",
            "let t = scope { spawn { 42 } }; t",
        ),
        (
            "early return of unawaited Task out of scope",
            "fn f() -> Task<int> { scope { let t = spawn { 42 }; return t }; return spawn { 0 } }\nf()",
        ),
    ]
    for desc, src in scope_negative_cases:
        must_fail(src, desc)

print(
    f"region, scope & no-alias tests passed: 8 JIT+AOT positive suites, "
    f"{len(region_negative_cases)} region escape rejections, "
    f"{len(noalias_negative_cases)} dual-mut aliasing rejections, "
    f"{len(scope_negative_cases)} par_for/scope borrow rejections"
)
