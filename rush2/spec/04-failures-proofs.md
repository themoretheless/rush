# 4. Failures, contracts, proofs

## 4.1 Two kinds of failure

- **Expected**: a file is missing, a text is not a number. A result type `T ! E`. `?` passes it on; `E` is converted when `impl From<E1> for E2` exists or `E2` is `Error`.
  Where it does not exist, the message has one finished text for each variant that can hold the error: `impl From<Error> for ApiError { fn from(e: Error) -> ApiError { Storage } }`, `… { BadInput(f"{e}") }`.
  `Error { text, kind, cause }` also knows the place where it was made; it is the only error type of the library, and `kind` tells what a program can react to: `NotFound Denied Exists Timeout Cancelled Closed Format TooBig Unsupported Status(int) Trap Other` and a few more (`api/0-core.rush`).
  `Error("text")` or `Error("text", NotFound)` makes one, `x.context("config")?` puts a text in front of the text, `Err("text")` is short for `Err(Error("text"))`, `match fs.read_text(p) { Err(e) if e.kind == NotFound => … }`. An unused result is an error with the repairs `?` and `.ignore()`.
- **Broken promise**: index out of range, overflow, failed `assert`, violated contract. The task ends and nothing is unwound: it cancels the tasks it has started and waits until they have ended, then its resources are closed and its regions are freed.
  The message names the place, the expression, the values involved (for a comparison both sides, also when the `assert` has a text of its own) and the calls that led there. Kinds and texts: docs/ir.md section 3, docs/runtime.md section 2.

`attempt { … }` runs its block as a task of its own on the same thread and gives `T ! Error`: a broken promise becomes an error of kind `Trap` with place and text, an `Err` of the block stays what it is. The block may change only its own variables; its result moves out. This is the only place where
broken promises are caught: servers, test runners and code mode use it. It catches failed checks and `panic`; a machine fault ends the process, because a rule of the language is already broken then.
`return` and `?` inside of `attempt` or `spawn` end that block, like in a closure; `break` and `continue` cannot leave it (`E0702`). Leaving a `scope` early waits for its tasks; what leaves a `region` or `scope` is moved or copied out first.
A `Mutex` or `Once` whose holder failed is marked: the next use ends the task that tries, until `m.reset(value)` gives it a new value. `spawn` and `scope` pass a trap of a child to the parent when it is awaited, at the latest at the end of the scope.

In a function `! Error` a last line that can fail itself is the result: `fn f() ! Error { …; g() }`. A key that is missing in `m[k]` and a handle of a value that is gone end the task (kind 15).
`panic(text)`, `unreachable()`, `todo()` end the task. Status of a program: 0, or the number that `fn main() -> int ! Error` gives; 1 when `main` returns an error (printed to standard error), 101 after a trap. `exit(status)` ends the program after closing what is open.

## 4.2 Contracts

```rush
prove fn find(xs: [int], key: int) -> int?
    requires sorted: xs.is_sorted()
    ensures  match result { Some(i) => xs[i] == key, None => forall i in 0..xs.len(): xs[i] != key }
{
    mut lo = 0
    mut hi = xs.len()
    while lo < hi
        invariant forall i in 0..lo: xs[i] < key
        invariant forall i in hi..xs.len(): key <= xs[i]
    {
        let mid = lo + (hi - lo) / 2
        if xs[mid] < key { lo = mid + 1 } else { hi = mid }
    }
    if lo < xs.len() && xs[lo] == key { Some(lo) } else { None }
}
```

Clauses stand between the signature and the `{` of the function, those of a loop between its head and its `{`. As the first lines of the body they are moved there (1.4). Further down one is the error `E0115`, "a contract stands between the signature and the `{`, `invariant` between the head of the loop and its `{`",
with the repair `assert width > 0`; a word of a clause at the beginning of a statement never gets a nearest name.

The limits of `lo` and `hi` and the end of the loop are found by the compiler (4.4). `is_sorted` is a function of the library:
`fn is_sorted(self) -> bool ensures result == forall i in 0..self.len(), j in i..self.len(): self[i] <= self[j]`. An order is written with two positions like this: from neighbours the prover does not reach a distant element.

| word | meaning |
| --- | --- |
| `requires c` | the caller owes it |
| `ensures c` | the function owes it at every return. `result` is the value returned, a `mut` parameter has its value at the return |
| `old(e)` | in `ensures`, `invariant` and `assert`: the value of `e` at the entry of the function (`invariant forall i in 0..lo: xs[i] == old(xs)[n - 1 - i]`). A build that tests such a clause copies what stands in it |
| `invariant c` | at `while` and `loop`: before the first and after every round, so once for a loop without rounds, a `for` included. At `for i in a..b` it speaks about the round that comes next: it holds for `i = a` before the loop and for `i = max(a, b)` behind it (after a `break`: what holds at the `break`). At `par for` it speaks about one round, is owed at its end and known for all rounds behind the loop. In a structure: below |
| `decreases e` | a non-negative integer (or a tuple) that shrinks in every round or recursive call; needed only where the compiler finds none |
| `assert c, "text"` | proved, or tested here in every build. The condition is evaluated like any expression: when it is proved only the comparison disappears, calls in it that change something stay |
| `forall i in a..b: P`, `forall i in a..b, j in c..d: P`, `exists …` | in clauses and in `assert`; when it has to run it is a loop. `forall x: u8: P`, all values of a small type, only with `by exhaust` (4.5) |
| `prove fn` | every obligation of this function is proved, nothing is left to run time |
| `notrap` | the same here and in everything that is called |
| `total` | `notrap`, and every loop and recursion ends |
| `lemma fn name(…) requires … ensures … { … }` | a proof written as a program: always `total`, without effects. No code is made, calling it gives its `ensures`. Induction is recursion with a proved `decreases`; all its goals must be proved, also its `requires` at each call |
| `@trusted("reason")` | the contract is believed; allowed only in native code (5.1), listed in every report |

A clause may have a name (`requires sorted: …`), which messages use.

**What a clause may contain.** Expressions without effects that change nothing; a call of any other function is an error. A function whose body is one expression is replaced by its body, once for each call that occurs. Of the others the prover uses
the `ensures`, and only when they are proved to end. An operation means what it means in code; where it would end the task the clause is false, in the test and in the proof.

**Invariants of structures** are owed where a value is made, at the end of every function that may change its fields (2.3), and before the value is given to another function; they are known at the start of every function that receives it.
Everything that makes values from data (`json.parse`, `f.set`) tests them and gives `Err`.

## 4.3 What the compiler does with an obligation

Every index, part of a run (of a `str` also: both ends are boundaries of characters), overflow, division, conversion, shift, `unwrap`, clause, `decreases` and the disjointness of parallel writes is one obligation. Its name is
`function/kind expression` (`find/index xs[mid]`), with `#2` for the second of the same text, so that it survives edits around it.

| outcome | effect |
| --- | --- |
| **proved** | the check disappears from the machine code; a certificate is kept |
| **hoisted** | one test before the loop replaces the test in every round; if it fails, the loop runs in order with its checks and reports the exact round |
| **kept** | tested where it stands, in every build |
| **open** | only a clause with a loop inside (`forall`, `exists`, a call of a function with a loop or recursion) that is not proved: tested by `rush test` only, an invariant in the rounds 0, 1, 2, 4, 8… Nothing else may rest on it |
| **refuted** | the check fails in every run that reaches it: compile error with the values (`E06`; a constant shift count that is too large `E03`; a field of a structure with an `invariant` that is changed outside of its functions `E04`), also in a function that nobody calls. Inside of `attempt { … }` it is a note, because there the failure may be what is wanted |
| **trusted** | believed because of `@trusted` |

**A clause is a fact where it was proved, and behind the place where it was tested; nowhere else.** This holds for `requires`, `ensures`, `invariant` and `assert` alike, so a check disappears only because of something that is true in the same build. The `ensures` of a function are
proved from its `requires`; a caller that has not proved or tested the `requires` does not get the `ensures`. A `requires` without a loop is tested at the entry of the function; a caller that proved it goes past the test. The caller of a `prove fn` must prove its `requires`, or test it:
`assert xs.is_sorted()` before the call is the repair, and its cost stands where it is paid. A function called through a value, `dyn`, `spawn` or as a tool is entered through its test. An `impl` may not demand more, or promise less, than the function of its trait.
A function that touches an `Atomic` or `Mutex` (effect `shared`) is never the same number twice for the prover.

In ordinary functions `kept` and `open` are normal and only counted; the note N3 shows values for which a kept check fails. In a `prove fn` they are errors with the facts known at this point, the missing fact in one line, and candidates for an `invariant` or `requires` that would close it.
Values are called a counterexample only when the compiler ran the function with them and it failed; otherwise the message says that they may be impossible.

Writes of `par` loops are proved to be disjoint or hoisted (`s >= w` tested once before the loop; if it fails, the loop runs in order on one thread, which is its meaning); otherwise `E0701` with the two rounds that could meet.

## 4.4 The prover

Decides linear integer arithmetic over terms: variables, lengths (0 to 2^47), contents `xs[i]` with their changes, results of functions. Method: normalise to linear forms; equality substitution; Fourier-Motzkin elimination with tightening by the greatest common divisor; case splits on
disjunctions, `min max abs clamp` and changed elements. Products: first the signs of the factors (`0 <= j < w` gives `w >= 1`), then products of two facts when their terms occur in the goal, up to degree 4. `q = x / y` and `r = x % y` with `x >= 0`, `y >= 1`, also for a variable `y`: `y*q <= x < y*q + y`, `r == x - y*q`.
Masks and shifts by constants give ranges. A `forall` is used at the index terms that occur, two rounds at most. Outside: other operations on bits, contents of maps, arithmetic on floats. Coefficients have 122 bits, overflow means "unknown". The budget is counted in steps, never in time, so the answer is the same on every machine.

Floats are ordered like numbers when they are known not to be NaN (constants, `!x.is_nan()`, a side of a comparison that was true). Without that a comparison is a fact of its own: `!(a < b)` does not give `b <= a`. A clause that needs arithmetic on floats is tested; a `prove fn` refuses it with this reason.

Invariants for index safety are found without the author. Templates, for variables v, w that a loop changes and their values v0, w0 before it: `v >= v0`, `v <= v0`, `v <= c`, `v < c` (c: constant, length, parameter, limit of a condition), `v <= w`, `v + w <= c`, `v == w + x`, `d*(v - v0) == c*(w - w0)`
(c, d: steps that do not change in the loop), `s <= limit * i` for sums of values with a known limit, `xs.len()` unchanged. Kept are those that hold at the entry and survive one round (Houdini). The author writes invariants only about contents.

**When it searches.** Always: ranges of types, tests that dominate the place, limits of `for`, constants. In `check`, `run` and `test` also: functions with `prove`, `notrap` or `total`, clauses, writes of `par` loops. In `build`: in addition all innermost loops that would keep a check.
Functions are searched in parallel. What was not searched is kept and listed as "not tried".

A proof is stored as a certificate, a list of steps: a fact; a sum of facts with positive weights, divided and rounded down; the product of two facts; a case split; equal arguments give equal terms; an instance of a `forall`; an element read after a change; the body of a function put in once.
A separate checker of about 1,000 lines (`cert.r`) goes through it with numbers of 122 bits. A wrong certificate means that the check stays, never that it is dropped. Certificates name facts by number; they are stored under the hash of the goal and of all facts it uses, the facts are made anew from the present program in every build, and the checker runs again
(0.25 microseconds each); only the search is saved, and the folder of certificates needs no trust. Trusted is the part that makes goals and facts from programs. `rush test --paranoid` guards it: every proved check is compiled in and says "proved, but failed".

The caller sees the contract of a function and, inside of the package, also derived facts: the range of the result, `result.len()` of a run. Other packages see the contract only.

## 4.5 What proofs are used for besides safety

Facts reach the optimiser: known ranges remove widening and overflow checks, `requires a.len() == b.len()` removes the second bound check, disjointness allows vector code and parallel loops, `total` allows removing unused calls of functions without effects.
`rush prove` lists outcomes. `rush check --contracts` compares contracts with `contracts.lock` and reports every one that changed: stronger or weaker when one follows from the other, otherwise "changed, not compared", which counts as weaker.

`by exhaust` runs all cases while compiling (at most 2^24): `assert forall a: u8, b: u8: (a & b) +% ((a ^ b) >> 1) == (a + b) / 2 by exhaust`.
