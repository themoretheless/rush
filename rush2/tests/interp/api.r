// The interpreter as a library: many runs of one module with arguments, runs that end in the middle, memory after a run,
// another module. Prints what tests/interp/api.out has.
//   api FILE.rir OTHER.rir

fn main() -> int {
    mut o = bytes_new(4096)
    mut m = ir_new()
    mut other = ir_new()
    if !api_read(m, io_arg(0)) || !api_read(other, io_arg(1)) { return 1 }
    mut vm = vm_new(m)
    mut round = 0
    while round < 3 {
        put_str(o, if round == 1 { "strict" } else { "plain" })
        put(o, 10)
        vm_strict(vm, m, round == 1)
        api_runs(o, vm, m)
        round += 1
    }
    put_str(o, "another module")
    put(o, 10)
    vm_renew(vm, other)
    api_run(o, vm, other, "last", 5, -1)
    vm_renew(vm, m)
    api_run(o, vm, m, "add", 5, -1)
    write_out(1, o)
    return 0
}

fn api_read(mut m: Ir, path: str) -> bool {
    read_ir(m, read_file(path))
    if m.bad == 0 { verify_ir(m) }
    write_out(2, m.msg)
    return m.bad == 0
}

fn api_runs(mut o: Bytes, mut vm: Vm, mut m: Ir) {
    api_run(o, vm, m, "add", 40, -2)
    api_turn(o, vm, m)
    // Every run begins with the data as they were written
    api_one(o, vm, m, "next", 1)
    api_one(o, vm, m, "next", 10)
    // Nothing is left of a run that ended in a loop, in a call that only reads, in the middle of an endless program
    api_one(o, vm, m, "store_half", 7)
    api_one(o, vm, m, "store_half", 6)
    vm.steps = 10
    api_one(o, vm, m, "rounds", 100)
    vm.steps = 1 << 62
    api_one(o, vm, m, "rounds", 100)
    api_one(o, vm, m, "outside", 1)
    api_one(o, vm, m, "outside", 0)
    api_run(o, vm, m, "outside", 0, 0)
    api_memory(o, vm, m)
    api_round(o, vm, m)
}

fn api_one(mut o: Bytes, mut vm: Vm, mut m: Ir, name: str, a: int) {
    vm.args.n = 0
    ints_push(vm.args, a)
    api_show(o, vm, m, name)
}

fn api_run(mut o: Bytes, mut vm: Vm, mut m: Ir, name: str, a: int, b: int) {
    vm.args.n = 0
    ints_push(vm.args, a)
    ints_push(vm.args, b)
    api_show(o, vm, m, name)
}

// A vector takes two numbers, the low half first
fn api_turn(mut o: Bytes, mut vm: Vm, mut m: Ir) {
    vm.args.n = 0
    ints_push(vm.args, 4607182418800017408)     // 1.0
    ints_push(vm.args, 1 + (2 << 32))
    ints_push(vm.args, 3 + (4 << 32))
    ints_push(vm.args, -9)
    api_show(o, vm, m, "turn")
}

// NAME: what it prints, the results or how it ended
fn api_show(mut o: Bytes, mut vm: Vm, mut m: Ir, name: str) {
    let f = fun_find(m, name_of_str(m.names, name))
    let how = vm_run(vm, m, f)
    put_str(o, name)
    put_str(o, ":")
    if how == 2 {
        put_str(o, " wrong, ")
        put_slice(o, vm.msg.d, 0, vm.msg.n)
        put(o, 10)
        return
    }
    if vm.out.n > 0 {
        put_str(o, " prints ")
        put_slice(o, vm.out.d, 0, vm.out.n - 1)
    }
    if how == 1 {
        put_str(o, " trap ")
        put_int(o, vm.site)
    }
    mut i = 0
    while how == 0 && i < m.fun.nrets[f] {
        put(o, 32)
        put_int(o, vm.ret[2 * i])
        if m.pool.d[m.fun.rets[f] + i] == T_V() {
            put(o, 47)
            put_int(o, vm.ret[2 * i + 1])
        }
        i += 1
    }
    put(o, 10)
}

// The objects of a run can be read until the next one
fn api_memory(mut o: Bytes, mut vm: Vm, mut m: Ir) {
    vm.args.n = 0
    vm_run(vm, m, fun_find(m, name_of_str(m.names, "text")))
    let p = vm.ret[0]
    put_str(o, "text: ")
    for i in irange(0, 5) { put(o, vm_peek(vm, p + i, 1)) }
    put(o, 32)
    put_hex(o, vm_peek(vm, p, 4), 8)
    put_str(o, if vm_holds(vm, p, 5) && !vm_holds(vm, p, 6) && !vm_holds(vm, p - 1, 1) && !vm_holds(vm, 0, 1) { " bounds are right" } else { " WRONG bounds" })
    put(o, 10)
}

// Rounds that share the memory of a run, as those of a kernel do (compiler/gpu_ref.r): the first one fails in a call that
// only reads, the next one may write all the same
fn api_round(mut o: Bytes, mut vm: Vm, mut m: Ir) {
    api_one(o, vm, m, "store_half", 7)
    vm.args.d[0] = 6
    let f = fun_find(m, name_of_str(m.names, "store_half"))
    vm_first_call(vm, m, f)
    let how = if vm_ready(vm, m, f) && vm_enter(vm.s, vm.mem, vm.r, vm.c, m, 0 - 1, f, 0) == VM_GO() { vm_go(vm, m) } else { 2 }
    put_str(o, "next round: ")
    if how == 0 { put_int(o, vm.s.ret[0]) } else { put_slice(o, vm.s.msg.d, 0, vm.s.msg.n) }
    put(o, 10)
}
