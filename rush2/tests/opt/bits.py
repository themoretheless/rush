"""Writes tests/rir/bits_*.rir: chains of operations on bits in loops, where many bits never reach anybody (opt_bits.r). The expected numbers
come from the same chains computed here."""
import pathlib
import random

OUT = pathlib.Path(__file__).resolve().parent.parent / "rir"
M64, M32 = 2**64 - 1, 2**32 - 1


def signed(x, w=64):
    x &= 2**w - 1
    return x - 2**w if x >> (w - 1) else x


def chain(r, n):
    """Steps (name, type, op, operands): a value of the round before (1), the counter (2) and numbers. Values are kept without a sign"""
    vals, steps = [("%1", 64), ("%2", 64)], []
    for i in range(n):
        name = f"%{10 + i}"
        kind = r.choice("and and and or or xor add sub mul shl shr sar trunc sext zext zext8 zext16 bswap select".split())
        a, wa = r.choice(vals[-4:])
        if kind in ("sext", "zext"):
            small = [v for v in vals if v[1] == 32]
            if not small:
                continue
            a, _ = r.choice(small[-3:])
            steps.append((name, 64, kind, (a,)))
            vals.append((name, 64))
            continue
        if kind == "trunc":
            wide = [v for v in vals if v[1] == 64]
            steps.append((name, 32, kind, (r.choice(wide[-3:])[0],)))
            vals.append((name, 32))
            continue
        if kind in ("zext8", "zext16", "bswap"):
            steps.append((name, wa, kind, (a,)))
        elif kind in ("shl", "shr", "sar"):
            steps.append((name, wa, kind, (a, r.randrange(0, wa))))
        else:
            same = [v[0] for v in vals if v[1] == wa]
            k = r.random()
            byte = 255 << 8 * r.randrange(wa // 8)
            b = signed(~byte, wa) if k < 0.35 else signed(byte, wa) if k < 0.6 else r.choice(same)
            if kind == "select":
                b, c = r.choice(same), r.choice(same)
                steps.append((name, wa, kind, (a, b, c)))
            else:
                steps.append((name, wa, kind, (a, b)))
        vals.append((name, wa))
    return steps, vals


def run(steps, env):
    for name, w, op, args in steps:
        x = [env[a] if isinstance(a, str) else a % 2**w for a in args]
        m = 2**w - 1
        a, b = x[0], x[1] if len(x) > 1 else 0
        env[name] = {
            "and": lambda: a & b, "or": lambda: a | b, "xor": lambda: a ^ b, "add": lambda: a + b & m, "sub": lambda: a - b & m, "mul": lambda: a * b & m,
            "shl": lambda: a << b & m, "shr": lambda: a >> b, "sar": lambda: signed(a, w) >> b & m, "trunc": lambda: a & M32, "sext": lambda: signed(a, 32) & M64,
            "zext": lambda: a, "zext8": lambda: a & 255, "zext16": lambda: a & 65535, "bswap": lambda: int.from_bytes(a.to_bytes(w // 8, "little"), "big"),
            "select": lambda: b if a & 1 else x[2]}[op]()
    return env


def program(r, functions):
    text, main, out, n = [], ["func @main() -> (i64) {", "b0:"], [], 1
    for f in range(functions):
        steps, vals = chain(r, r.randrange(6, 22))
        wide = [v for v in vals if v[1] == 64]
        carried = r.choice(wide[-3:])[0]
        shown, how = r.choice(wide[-3:])[0], r.choice((255, 65535, M32, 0xFF00FF, M64))
        body = []
        for name, w, op, args in steps:
            s = [str(a) for a in args]
            if op == "select":
                body.append(f"  {name}0 = and.i{w} {s[0]}, 1")
                body.append(f"  {name}1 = icmp.ne.i{w} {name}0, 0")
                s[0] = name + "1"
            body.append(f"  {name} = {op}.i{w} " + ", ".join(s))
        text.append("\n".join([f"func @f{f}(i64, i64) -> (i64) noinline {{", "b0:", "  %3 = param.i64 0", "  %4 = param.i64 1", "  jmp b1", "b1:",
                               f"  %1 = phi.i64 [b0 %3] [b1 {carried}]", "  %2 = phi.i64 [b0 0] [b1 %6]", "  %5 = phi.i64 [b0 0] [b1 %8]", *body,
                               f"  %7 = and.i64 {shown}, {signed(how)}", "  %9 = mul.i64 %5, 31", "  %8 = add.i64 %9, %7", "  %6 = add.i64 %2, 1",
                               "  %90 = icmp.lt.i64 %6, %4", "  br %90, b1, b2", "b2:", "  ret %8", "}"]))
        for start, rounds in ((r.getrandbits(64), 1), (r.getrandbits(64), 5), (0, 3)):
            env, total = {"%1": start}, 0
            for i in range(rounds):
                env["%2"] = i
                run(steps, env)
                total = total * 31 + (env[shown] & how) & M64
                env["%1"] = env[carried]
            main += [f"  %{n} = call.i64 @f{f}({signed(start)}, {rounds})", f"  callx @rt_test_print(%{n})"]
            out.append(signed(total))
            n += 1
    return "; bits that never reach anybody (tests/opt/bits.py)\n" + "".join(f"; out: {x}\n" for x in out) + "; expect: 0\n" + "\n".join(text + main + ["  ret 0", "}"]) + "\n"


if __name__ == "__main__":
    import sys
    if len(sys.argv) > 1:
        for seed in range(int(sys.argv[2]), int(sys.argv[2]) + int(sys.argv[3])):
            pathlib.Path(sys.argv[1], f"bits_{seed}.rir").write_text(program(random.Random(seed), 20))
    else:
        for seed in (118, 123, 144):    # these find a lost sign bit and a sum that forgets its lower bits
            (OUT / f"bits_{seed}.rir").write_text(program(random.Random(seed), 20))
