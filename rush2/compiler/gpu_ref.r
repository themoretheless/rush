// What a kernel has to do: every round of a test case (gpu_case.r) in the interpreter of RIR, one after the other.
//
//   mut r = ref_new(m)              m = the module as it was written, with all its functions
//   ref_run(r, m, c)                0 = done; r.mem = the buffers afterwards, r.trap = the failed check with the lowest
//                                   round (site, x, y, z, left, right) or empty; 2 = the kernel is wrong, see r.msg
//
// The rounds share the memory of the buffers. A round whose check fails ends there, the others run on. The environment
// is read only, and nothing else can be reached. r.fuel = steps for all rounds together, 0 = enough for each of them;
// r.back = the last round comes first and all addresses are other ones, which shows kernels whose result depends on the
// order or on an address. Subnormal numbers count as zero, as on every GPU: the interpreter
// computes with the processor, which can do the same.

struct Ref { vm: Vm, at: Ints, mem: Bytes, trap: Ints, msg: Bytes, failed: int, fuel: int, back: bool, host: Host }

fn ref_new(m: Ir) -> Ref {
    return Ref { vm: vm_new(m), at: ints_new(8), mem: bytes_new(4096), trap: ints_new(8), msg: bytes_new(128), failed: 0, fuel: 0, back: false, host: host_new() }
}

// How the processor computes with floats: an environment of the C library
fn ref_floats(mut r: Ref, name: str) {
    r.host.name.n = 0
    put_str(r.host.name, name)
    put(r.host.name, 0)
    let e = host_find(r.host.name.d)
    if e != 0 { host_c(r.host, "fesetenv", e, 0, 0, 0) }
}

// n bytes from b at `from` to the simulated address p
fn ref_put(mut r: Ref, p: int, b: Bytes, from: int, n: int) {
    let q = p + r.vm.mem.obj[(p >> 30) * 4 + 3]
    mut i = 0
    while i < n {
        vm_write(r.vm.mem, q + i, 1, b.d[from + i])
        i += 1
    }
}

fn ref_run(mut r: Ref, m: Ir, c: Case) -> int {
    r.trap.n = 0
    r.failed = 0
    r.msg.n = 0
    r.vm.s.out.n = 0
    r.vm.s.msg.n = 0
    r.vm.s.strict = r.vm.strict
    vm_mem_reset(r.vm.mem, r.vm.strict, r.vm.c.facts)
    r.vm.mem.heap = 2
    vm_kind(r.vm.mem, 2, VM_K_CODE(), 0)
    if !vm_data(r.vm, m) { return 2 }
    r.at.n = 0
    if r.back { vm_heap(r.vm.mem, 4096, 16, true, VM_K_HEAP(), 4096) }
    mut i = 0
    while i < c.buf.n {
        let n = c.count.d[i] * case_size(c.fmt.d[i])
        let p = vm_heap(r.vm.mem, n, 16, true, VM_K_HEAP(), n)
        ints_push(r.at, p)
        ref_put(r, p, c.mem, c.start.d[i], n)
        i += 1
    }
    let env = vm_heap(r.vm.mem, max2(c.env.n, 8), 16, false, VM_K_HEAP(), c.env.n)
    ref_put(r, env, c.env, 0, c.env.n)
    let place = env + r.vm.mem.obj[(env >> 30) * 4 + 3]
    i = 0
    while i < c.rel.n {
        vm_write(r.vm.mem, place + c.rel.d[i], 8, r.at.d[c.rel.d[i + 1]] + c.rel.d[i + 2])
        i += 3
    }
    ref_floats(r, "_FE_DFL_DISABLE_DENORMS_ENV")
    let how = ref_rounds(r, m, c, env)
    ref_floats(r, "_FE_DFL_ENV")
    if how == 2 {
        r.msg.n = 0
        put_slice(r.msg, r.vm.s.msg.d, 0, r.vm.s.msg.n)
        return 2
    }
    r.mem.n = 0
    put_slice(r.mem, c.mem.d, 0, c.mem.n)
    i = 0
    while i < c.buf.n {
        let q = r.at.d[i] + r.vm.mem.obj[(r.at.d[i] >> 30) * 4 + 3]
        mut j = 0
        while j < c.count.d[i] * case_size(c.fmt.d[i]) {
            r.mem.d[c.start.d[i] + j] = vm_read(r.vm.mem, q + j, 1)
            j += 1
        }
        i += 1
    }
    return 0
}

fn ref_rounds(mut r: Ref, m: Ir, c: Case, env: int) -> int {
    mut z = 0
    while z < c.nz {
        mut y = 0
        while y < c.ny {
            mut x = 0
            while x < c.nx {
                r.vm.args.n = 0
                ints_push(r.vm.args, if r.back { c.nx - 1 - x } else { x })
                ints_push(r.vm.args, if r.back { c.ny - 1 - y } else { y })
                ints_push(r.vm.args, if r.back { c.nz - 1 - z } else { z })
                ints_push(r.vm.args, env)
                let how = ref_round(r, m, c.fun)
                if r.fuel > 0 { r.fuel = max2(r.vm.s.steps, 1) }
                if how == 2 { return 2 }
                if how == 1 {
                    if r.failed == 0 || r.back { ref_note(r, m, r.vm.args.d[0], r.vm.args.d[1], r.vm.args.d[2]) }
                    r.failed += 1
                }
                x += 1
            }
            y += 1
        }
        z += 1
    }
    return 0
}

fn ref_round(mut r: Ref, m: Ir, f: int) -> int {
    r.vm.s.calls.n = 0
    r.vm.s.past.n = 0
    r.vm.s.kind = 0
    r.vm.s.site = 0 - 1
    r.vm.s.sticky = 2
    r.vm.s.steps = if r.fuel > 0 { r.fuel } else { 100000000 }
    // Slots of a round that ended in a check are still there
    while r.vm.mem.slots > 0 {
        vm_close(r.vm.mem, r.vm.mem.slots, VM_K_LEFT())
        r.vm.mem.slots -= 2
    }
    r.vm.mem.part = 0
    r.vm.mem.top = 0
    vm_first_call(r.vm, m, f)
    if !vm_ready(r.vm, m, f) { return 2 }
    let how = vm_enter(r.vm.s, r.vm.mem, r.vm.r, r.vm.c, m, 0 - 1, f, 0)
    if how != VM_GO() { return vm_outcome(r.vm, how) }
    return vm_go(r.vm, m)
}

// The operands of the check that has just failed, docs/gpu.md section 3
fn ref_note(mut r: Ref, m: Ir, x: int, y: int, z: int) {
    let v = r.vm.c.d[r.vm.s.pc + 7]
    let op = m.ins.op[v]
    mut left = 0
    mut right = 0
    if op == O_CHKIDX() || op >= O_SADDT() && op <= O_UMULT() {
        left = ref_value(r, m, m.ins.a[v], op >= O_UADDT() && op <= O_UMULT())
        right = ref_value(r, m, m.ins.b[v], op >= O_UADDT() && op <= O_UMULT())
    } else if op == O_CHK() {
        let test = m.ins.a[v]
        if m.ins.op[test] == O_ICMP() {
            left = ref_value(r, m, m.ins.a[test], (m.ins.k[test] & 255) >= C_ULT())
            right = ref_value(r, m, m.ins.b[test], (m.ins.k[test] & 255) >= C_ULT())
        }
    }
    r.trap.n = 0
    ints_push(r.trap, m.ins.x[v])
    ints_push(r.trap, x)
    ints_push(r.trap, y)
    ints_push(r.trap, z)
    ints_push(r.trap, left)
    ints_push(r.trap, right)
}

fn ref_value(r: Ref, m: Ir, v: int, unsigned: bool) -> int {
    let w = r.vm.r[r.vm.s.fp + r.vm.c.place.d[v]]
    if m.ins.ty[v] == T_I32() && unsigned { return w & 4294967295 }
    return w
}
