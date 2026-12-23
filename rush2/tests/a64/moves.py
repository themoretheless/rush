"""Writes tests/rir/moves_*.rir: calls and loops whose arguments and phis change places among each other, in circles of every length, with other
moves, constants and values from memory beside them, of whole numbers, floats and vectors. moves.py [FOLDER FIRST COUNT] writes others."""
import pathlib
import random
import struct
import sys

OUT = pathlib.Path(__file__).resolve().parent.parent / "rir"
M = 2**64 - 1


def signed(x):
    x &= M
    return x - 2**64 if x >> 63 else x


def bits(x):
    return struct.unpack("<q", struct.pack("<d", x))[0]


def permutation(r, n):
    """Places 0..n-1 get values of others: circles, chains, values that go to several places"""
    to = list(range(n))
    k = r.random()
    if k < 0.4:
        r.shuffle(to)
    else:
        at = r.sample(range(n), min(n, r.choice([2, 3, 4, 5])))
        for a, b in zip(at, at[1:] + at[:1]):
            to[a] = b
        for i in range(n):
            if i not in at and r.random() < 0.6:
                to[i] = r.randrange(n)
    return to


def program(r):
    ty = r.choice(["f64", "f64", "i64", "mixed"])
    n = r.choice([3, 4, 5, 6, 8, 8, 10, 12, 18, 22, 24, 26, 28, 30])
    extra = r.choice([0, 4, 10, 20, 30])         # values that live across the call or the loop
    kinds = [ty if ty != "mixed" else r.choice(["f64", "i64"]) for _ in range(n)]
    groups = {k: [i for i in range(n) if kinds[i] == k] for k in ("f64", "i64")}
    to = [0] * n
    for g in groups.values():
        p = permutation(r, len(g))
        for i, x in zip(g, p):
            to[i] = g[x]
    const = {i: r.randrange(1, 9) for i in range(n) if r.random() < 0.2}
    text = ["func @sum(" + ", ".join(kinds) + ") -> (i64) noinline {", "b0:"]
    v = 1
    names = []
    for i, k in enumerate(kinds):
        text.append(f"  %{v} = param.{k} {i}")
        names.append(v)
        v += 1
    acc = None
    for i, k in enumerate(kinds):
        x = names[i]
        if k == "f64":
            text.append(f"  %{v} = ftosi.i64.f64 %{x}")
            x = v
            v += 1
        text.append(f"  %{v} = mul.i64 {'%' + str(acc) if acc else 0}, 31")
        text.append(f"  %{v + 1} = add.i64 %{v}, %{x}")
        acc = v + 1
        v += 2
    text += [f"  ret %{acc}", "}"]
    loop = r.random() < 0.5
    text += ["func @turn(" + ", ".join(kinds + ["i64"]) + ") -> (i64) noinline {", "b10:"]
    p = [100 + i for i in range(n)]
    for i, k in enumerate(kinds):
        text.append(f"  %{p[i]} = param.{k} {i}")
    text.append(f"  %{100 + n} = param.i64 {n}")
    live = []
    for j in range(extra):
        k = r.choice(["f64", "i64"]) if ty == "mixed" else ty
        a = r.choice([i for i in range(n) if kinds[i] == k] or [None])
        if a is None:
            continue
        text.append(f"  %{200 + j} = {'fadd' if k == 'f64' else 'add'}.{k} %{p[a]}, {'%' + str(400 + j)}")
        text.insert(-1, f"  %{400 + j} = const.{k} {hex(bits(float(j))) if k == 'f64' else j}")
        live.append((200 + j, k, a, j))
    old = p
    if loop:
        q = [600 + i for i in range(n)]
        text += ["  jmp b11", "b11:"]
        for i, k in enumerate(kinds):
            back = f"%{700 + i}" if i in const else f"%{q[to[i]]}"
            text.append(f"  %{q[i]} = phi.{k} [b10 %{p[i]}] [b11 {back}]")
        text.append("  %800 = phi.i64 [b10 0] [b11 %801]")
        text += [f"  %{700 + i} = const.{kinds[i]} {hex(bits(float(c))) if kinds[i] == 'f64' else c}" for i, c in const.items()]
        text += ["  %801 = add.i64 %800, 1", f"  %802 = icmp.lt.i64 %801, %{100 + n}", "  br %802, b11, b12", "b12:"]
        old = q
    args = []
    for i, k in enumerate(kinds):
        if i in const:
            text.append(f"  %{850 + i} = const.{k} {hex(bits(float(const[i]))) if k == 'f64' else const[i]}")
            args.append(f"%{850 + i}")
        else:
            args.append(f"%{old[to[i]]}")
    text.append(f"  %900 = call.i64 @sum({', '.join(args)})")
    acc = 900
    v = 901
    for x, k, a, j in live:
        if k == "f64":
            text.append(f"  %{v} = ftosi.i64.f64 %{x}")
            x = v
            v += 1
        text += [f"  %{v} = mul.i64 %{acc}, 7", f"  %{v + 1} = add.i64 %{v}, %{x}"]
        acc = v + 1
        v += 2
    for i, k in enumerate(kinds):
        x = old[i]
        if k == "f64":
            text.append(f"  %{v} = ftosi.i64.f64 %{x}")
            x = v
            v += 1
        text += [f"  %{v} = mul.i64 %{acc}, 5", f"  %{v + 1} = add.i64 %{v}, %{x}"]
        acc = v + 1
        v += 2
    text += [f"  ret %{acc}", "}"]

    def run(vals, rounds):
        start, now = list(vals), list(vals)
        if loop:
            for t in range(rounds):
                if t:
                    now = [const[i] if i in const else now[to[i]] for i in range(n)]
        sent = [const[i] if i in const else now[to[i]] for i in range(n)]
        s = 0
        for x in sent:
            s = s * 31 + x & M
        for _, _, a, j in live:
            s = s * 7 + start[a] + j & M
        for x in now:
            s = s * 5 + x & M
        return signed(s)

    return "\n".join(text), kinds, run


def whole(r, many):
    texts, main, out = [], ["func @main() -> (i64) {", "b0:"], []
    v = 1
    for g in range(many):
        t, kinds, run = program(r)
        texts.append(t.replace("@sum", f"@sum{g}").replace("@turn", f"@turn{g}"))
        for _ in range(2):
            vals, rounds, args = [r.randrange(10, 1000) for _ in kinds], r.randrange(1, 9), []
            for x, k in zip(vals, kinds):
                main.append(f"  %{v} = const.{k} {hex(bits(float(x))) if k == 'f64' else x}")
                args.append(f"%{v}")
                v += 1
            main += [f"  %{v} = call.i64 @turn{g}({', '.join(args)}, {rounds})", f"  callx @rt_test_print(%{v})"]
            v += 1
            out.append(run(vals, rounds))
    return ("; values that change places among each other in calls and loops (tests/a64/moves.py)\n" + "".join(f"; out: {x}\n" for x in out) + "; expect: 0\n"
            + "\n".join(texts) + "\n" + "\n".join(main) + "\n  ret 0\n}\n")


if __name__ == "__main__":
    if len(sys.argv) > 1:
        for s in range(int(sys.argv[2]), int(sys.argv[2]) + int(sys.argv[3])):
            pathlib.Path(sys.argv[1], f"moves_{s}.rir").write_text(whole(random.Random(s), 12))
    else:
        for s in (1, 2, 3):
            (OUT / f"moves_{s}.rir").write_text(whole(random.Random(s), 12))
