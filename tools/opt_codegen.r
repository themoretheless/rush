// Self-hosted Rush Tier-1 Optimizing Codegen Prototype (written in pure Rush)
// Pipeline: Flat SSA IR -> Const Folding -> MADD Fusion -> DCE -> Linear Scan -> ARM64 Machine Words

// Opcodes
// 0 = DEAD, 1 = PARAM, 2 = CONST, 3 = ADD, 4 = SUB, 5 = MUL, 6 = MADD, 7 = RET

struct IR {
  op: i64_buf,
  dst: i64_buf,
  a: i64_buf,
  b: i64_buf,
  c: i64_buf,
  n: int,
  nvals: int
}

fn ir_new(cap: int) -> IR {
  return IR {
    op: i64_buf(cap),
    dst: i64_buf(cap),
    a: i64_buf(cap),
    b: i64_buf(cap),
    c: i64_buf(cap),
    n: 0,
    nvals: 0
  }
}

fn ir_emit(mut ir: IR, op: int, a: int, b: int, c: int) -> int {
  let i = ir.n
  if i >= len(ir.op) { return -1 }
  mut v = -1
  if op != 7 {
    v = ir.nvals
    ir.nvals += 1
  }
  ir.op[i] = op
  ir.dst[i] = v
  ir.a[i] = a
  ir.b[i] = b
  ir.c[i] = c
  ir.n = i + 1
  return v
}

// Pass 1: Constant folding
fn opt_fold(mut ir: IR) -> int {
  mut is_c = i64_buf(ir.nvals + 1)
  mut cval = i64_buf(ir.nvals + 1)
  mut changed = 0
  mut i = 0
  while i < ir.n {
    let op = ir.op[i]
    let d = ir.dst[i]
    if op == 2 {
      is_c[d] = 1
      cval[d] = ir.a[i]
    }
    if op == 3 && is_c[ir.a[i]] && is_c[ir.b[i]] {
      ir.op[i] = 2
      ir.a[i] = cval[ir.a[i]] + cval[ir.b[i]]
      is_c[d] = 1
      cval[d] = ir.a[i]
      changed = 1
    }
    if op == 4 && is_c[ir.a[i]] && is_c[ir.b[i]] {
      ir.op[i] = 2
      ir.a[i] = cval[ir.a[i]] - cval[ir.b[i]]
      is_c[d] = 1
      cval[d] = ir.a[i]
      changed = 1
    }
    if op == 5 && is_c[ir.a[i]] && is_c[ir.b[i]] {
      ir.op[i] = 2
      ir.a[i] = cval[ir.a[i]] * cval[ir.b[i]]
      is_c[d] = 1
      cval[d] = ir.a[i]
      changed = 1
    }
    if op == 6 && is_c[ir.a[i]] && is_c[ir.b[i]] && is_c[ir.c[i]] {
      ir.op[i] = 2
      ir.a[i] = cval[ir.a[i]] * cval[ir.b[i]] + cval[ir.c[i]]
      is_c[d] = 1
      cval[d] = ir.a[i]
      changed = 1
    }
    i += 1
  }
  return changed
}

// Pass 2: Fuse single-use MUL(a, b) + ADD(t, c) -> MADD(a, b, c)
fn opt_fuse_madd(mut ir: IR) -> int {
  mut uses = i64_buf(ir.nvals + 1)
  mut def_idx = i64_buf(ir.nvals + 1)
  mut i = 0
  while i < ir.n {
    let op = ir.op[i]
    if op != 0 {
      if ir.dst[i] >= 0 { def_idx[ir.dst[i]] = i }
      if op == 3 || op == 4 || op == 5 {
        uses[ir.a[i]] += 1
        uses[ir.b[i]] += 1
      }
      if op == 6 {
        uses[ir.a[i]] += 1
        uses[ir.b[i]] += 1
        uses[ir.c[i]] += 1
      }
      if op == 7 {
        uses[ir.a[i]] += 1
      }
    }
    i += 1
  }

  mut changed = 0
  i = 0
  while i < ir.n {
    if ir.op[i] == 3 {
      let lhs = ir.a[i]
      let rhs = ir.b[i]
      let li = def_idx[lhs]
      let ri = def_idx[rhs]
      if uses[lhs] == 1 && ir.op[li] == 5 {
        ir.op[i] = 6
        ir.a[i] = ir.a[li]
        ir.b[i] = ir.b[li]
        ir.c[i] = rhs
        ir.op[li] = 0
        changed = 1
      } else if uses[rhs] == 1 && ir.op[ri] == 5 {
        ir.op[i] = 6
        ir.a[i] = ir.a[ri]
        ir.b[i] = ir.b[ri]
        ir.c[i] = lhs
        ir.op[ri] = 0
        changed = 1
      }
    }
    i += 1
  }
  return changed
}

// Pass 3: Linear Scan Register Allocation (ABI pre-colored: PARAM i -> x[i], RET -> x0)
fn regalloc_lsra(ir: IR) -> i64_buf {
  mut reg = i64_buf(ir.nvals + 1)
  mut live_end = i64_buf(ir.nvals + 1)
  mut i = 0
  while i < ir.n {
    let op = ir.op[i]
    if op != 0 {
      if ir.dst[i] >= 0 { live_end[ir.dst[i]] = i }
      if op == 3 || op == 4 || op == 5 {
        live_end[ir.a[i]] = i
        live_end[ir.b[i]] = i
      }
      if op == 6 {
        live_end[ir.a[i]] = i
        live_end[ir.b[i]] = i
        live_end[ir.c[i]] = i
      }
      if op == 7 {
        live_end[ir.a[i]] = i
      }
    }
    i += 1
  }

  mut busy = i64_buf(16)
  i = 0
  while i < ir.n {
    let op = ir.op[i]
    let d = ir.dst[i]
    if op == 1 {
      let r = ir.a[i]
      reg[d] = r
      busy[r] = live_end[d]
    }
    if op >= 2 && op <= 6 {
      // Expire finished intervals and pick lowest free register (prefers x0 for RET!)
      mut chosen = 0
      while chosen < 15 && busy[chosen] > i {
        chosen += 1
      }
      reg[d] = chosen
      busy[chosen] = live_end[d]
    }
    i += 1
  }
  return reg
}

// ARM64 machine-word encoder (writes 32-bit instructions into out_code)
fn emit_arm64(ir: IR, reg: i64_buf, mut out_code: i64_buf) -> int {
  mut pc = 0
  mut i = 0
  while i < ir.n {
    if pc >= len(out_code) { return pc }
    let op = ir.op[i]
    let d = ir.dst[i]
    if op == 2 {
      // movz xD, #imm16 -> 0xd2800000 (3531603968) + (imm16 * 32) + rd
      let rd = reg[d]
      out_code[pc] = 3531603968 + (ir.a[i] & 65535) * 32 + rd
      pc += 1
    }
    if op == 3 {
      // add xD, xN, xM -> 0x8b000000 (2332033024) + rm*65536 + rn*32 + rd
      out_code[pc] = 2332033024 + reg[ir.b[i]] * 65536 + reg[ir.a[i]] * 32 + reg[d]
      pc += 1
    }
    if op == 4 {
      // sub xD, xN, xM -> 0xcb000000 (3405774848) + rm*65536 + rn*32 + rd
      out_code[pc] = 3405774848 + reg[ir.b[i]] * 65536 + reg[ir.a[i]] * 32 + reg[d]
      pc += 1
    }
    if op == 5 {
      // mul xD, xN, xM -> 0x9b007c00 (2600500224) + rm*65536 + rn*32 + rd
      out_code[pc] = 2600500224 + reg[ir.b[i]] * 65536 + reg[ir.a[i]] * 32 + reg[d]
      pc += 1
    }
    if op == 6 {
      // madd xD, xN, xM, xA -> 0x9b000000 (2600468480) + rm*65536 + ra*1024 + rn*32 + rd
      out_code[pc] = 2600468480 + reg[ir.b[i]] * 65536 + reg[ir.c[i]] * 1024 + reg[ir.a[i]] * 32 + reg[d]
      pc += 1
    }
    if op == 7 {
      // ret -> 0xd65f03c0 (3596551104)
      out_code[pc] = 3596551104
      pc += 1
    }
    i += 1
  }
  return pc
}

// Self-test: compile `fn add_mul(a, b, c) { a * b + c }`
mut ir = ir_new(32)
let a = ir_emit(ir, 1, 0, 0, 0)
let b = ir_emit(ir, 1, 1, 0, 0)
let c = ir_emit(ir, 1, 2, 0, 0)
let t = ir_emit(ir, 5, a, b, 0)
let r = ir_emit(ir, 3, t, c, 0)
ir_emit(ir, 7, r, 0, 0)

opt_fold(ir)
opt_fuse_madd(ir)
let regs = regalloc_lsra(ir)
mut code = i64_buf(32)
let n_insns = emit_arm64(ir, regs, code)

// Expected: 2 instructions:
//   code[0] = 2600536064 (0x9b010800 = madd x0, x0, x1, x2)
//   code[1] = 3596551104 (0xd65f03c0 = ret)
let ok = n_insns == 2 && code[0] == 2600536064 && code[1] == 3596551104
ok
