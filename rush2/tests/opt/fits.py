"""Writes tests/rir/fits_*.rir: loops with an arm k * x + d of checked steps, called at the last value that fits and at the first one that does not.
The expected numbers are computed here with whole numbers of any size."""
import pathlib

MAX, MIN = 2**63 - 1, -(2**63)
OUT = pathlib.Path(__file__).resolve().parent.parent / "rir"
# name, steps as (operation, constant)
ARMS = [("up", [("smult", 3), ("saddt", 1)]), ("down", [("smult", -3), ("ssubt", 5)]), ("count", [("saddt", 1)]), ("less", [("ssubt", 1)]),
        ("mirror", [("smult", -1)]), ("wide", [("ssubt", 7), ("smult", 1000)])]


def steps(x, arm):
    for op, c in arm:
        x = x * c if op == "smult" else x + c if op == "saddt" else x - c
        if not MIN <= x <= MAX:
            return None
    return x


def failing(x, arm):
    """Number of the step that fails first"""
    for i in range(len(arm)):
        if steps(x, arm[: i + 1]) is None:
            return i


def edge(arm, side):
    """Largest or smallest x for which every step fits: by halves between 0, where all fit, and the end of the numbers"""
    end = MAX if side > 0 else MIN
    if steps(end, arm) is not None:
        return end
    good, bad = 0, end
    while abs(bad - good) > 1:
        x = (good + bad) // 2
        good, bad = (x, bad) if steps(x, arm) is not None else (good, x)
    return good


def simulate(x, arm, rounds, when, on_yes, other):
    for i in range(rounds):
        if (i == when) == on_yes:
            x = steps(x, arm)
            if x is None:
                return None
        elif other:
            x >>= 1
    return x


def function(name, arm, on_yes, other):
    v, at, body = 10, 1, []
    for i, (op, c) in enumerate(arm):
        body.append(f"  %{v} = {op}.i64 %{at if i else 4}, {c}, site {i}")
        at = v
        v += 1
    side = ["  %30 = sar.i64 %4, 1", "  jmp b4"] if other else []
    miss = "b3" if other else "b4"
    last = "%30" if other else "%4"
    came = "b3" if other else "b1"
    return "\n".join([f"func @{name}(i64, i64, i64) -> (i64) noinline {{", "b0:", "  %1 = param.i64 0", "  %2 = param.i64 1", "  %3 = param.i64 2", "  jmp b1", "b1:",
                      "  %4 = phi.i64 [b0 %1] [b4 %6]", "  %5 = phi.i64 [b0 0] [b4 %7]", "  %8 = icmp.eq.i64 %5, %3",
                      f"  br %8, {'b2, ' + miss if on_yes else miss + ', b2'}", "b2:", *body, "  jmp b4", *(["b3:"] + side if other else []), "b4:",
                      f"  %6 = phi.i64 [{came} {last}] [b2 %{at}]", "  %7 = add.i64 %5, 1", "  %9 = icmp.lt.i64 %7, %2", "  br %9, b1, b5", "b5:", "  ret %6", "}"])


def main(calls):
    lines, v = ["func @main() -> (i64) {", "b0:"], 1
    for f, x, rounds, when in calls:
        lines += [f"  %{v} = call.i64 @{f}({x}, {rounds}, {when})", f"  callx @rt_test_print(%{v})"]
        v += 1
    return "\n".join(lines + ["  ret 0", "}"])


text, calls, out, n = [], [], [], 0
for name, arm in ARMS:
    for on_yes in (True, False):
        for other in (False, True):
            f = f"{name}_{int(on_yes)}{int(other)}"
            text.append(function(f, arm, on_yes, other))
            # Rounds that differ from call to call: a loop with a known number of rounds is written out, and then there is no arm in a loop any more
            for k, x in enumerate(sorted({edge(arm, 1), edge(arm, -1), 0, 5})):
                for rounds, when in ((1, 0), (2 + k % 2, 0), (3, 1)):
                    got = simulate(x, arm, rounds, when, on_yes, other)
                    if got is not None:
                        calls.append((f, x, rounds, when))
                        out.append(got)
            # The arm is not taken: nothing may fail, also with a value that does not fit
            wrong = MAX if steps(MAX, arm) is None else MIN
            for rounds in (1, 2):
                got = simulate(wrong, arm, rounds, 7 if on_yes else 0, on_yes, other)
                if got is not None:
                    calls.append((f, wrong, rounds, 7 if on_yes else 0))
                    out.append(got)
head = "; arms with checked steps k * x + d as selections: the last values that fit, and values that do not where the arm is not taken (tests/opt/fits.py)\n"
(OUT / "fits_arms.rir").write_text(head + "".join(f"; out: {x}\n" for x in out) + "; expect: 0\n" + "\n".join(text) + "\n" + main(calls) + "\n")
for name, arm in ARMS:
    for side in (1, -1):
        x = edge(arm, side) + side
        if MIN <= x <= MAX:
            n += 1
            (OUT / f"fits_{name}_{'above' if side > 0 else 'below'}.rir").write_text(
                f"; the first value {'above' if side > 0 else 'below'} those that fit into the arm {name} (tests/opt/fits.py)\n; out: {steps(4, arm)}\n; out: 2\n; trap: {failing(x, arm)}\n"
                + function("f", arm, True, True) + "\n" + main([("f", 4, 1, 0), ("f", 5, 1, 7), ("f", x, 2, 0)]) + "\n")
print(f"{len(out)} calls, {n} programs that end with a failed check")
