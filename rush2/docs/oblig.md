# From programs to obligations

Language side: spec/04-failures-proofs.md. The prover (`prove.r`: facts, goals, certificates) knows nothing about programs. `oblig.r` walks over a checked body (docs/checked.md), keeps what is known at the current point, and asks. Files: `compiler/oblig.r` (walk, terms),
`compiler/oblig_loop.r` (invariants), `compiler/oblig_say.r` (outcomes, messages, `rush prove`), `tests/prove/`.

It works on source functions, once per function, generic code included; expansion and types of instances do not matter. Its answers are indexed by (node, kind) and are read by the lowering through `outcome(f, n, kind)`: `PROVED`, `PROVED_IF` (for clauses only, see hard and soft facts), `HOIST`, `KEPT`, `REFUTED`, `TRUSTED`.
A function without contracts, loops over indices, or `prove` costs one quick walk; the budget of a function is counted in steps of the prover.

## 1. Terms

- Every variable of plain type has a *current term*. An assignment gives it a new one. Integers, `bool`, `char`, enums without fields are integers with their range as a fact.
- Floats are opaque terms: only equality of the same term is known, and facts of comparisons as given (`x >= 0.0` in the path); there is no arithmetic on them.
- Runs, lists, texts, arrays: a *version* s with the term `len(s) >= 0` and the function `at(s, i)`. `xs[i] = v` makes a version s' with `len(s') = len(s)` and the update (s, i, v); `push` makes s' with length + 1 and the update (s, len(s), v); reading `at(s', j)` splits the cases `j = i` and `j != i` when the prover cannot decide them at once.
  A part `xs[a..b]` is a version with the shift (s, a) and the length `b - a`: `at(part, i) = at(s, a + i)`.
- Structures: one term per field, by path. Enums with fields: a tag term and terms for the fields; `match` and `is` give facts about the tag. `T?` and `T ! E` are such enums.
- `Map`, `Set` and everything that is not known: opaque; a call gives a new opaque term. `old(e)`: the term of e at the entry. `result`: the term of the returned value.
- Pure functions whose body is one expression are unfolded once in facts and goals, also inside clauses (`ensures self.len <= self.cap()`); all others are uninterpreted functions of their argument terms when they are `total` and without effects, otherwise a new term for each call.

## 2. The walk

Facts live in a stack with marks. `if c`: facts of c, walk one side; back to the mark, facts of `not c`, walk the other. At the join a variable that differs gets a new term t with two guarded facts (`c -> t = a`, `not c -> t = b`); a side that does not come back adds nothing, and the condition of the other side stays as a fact.
`&&`, `||`, `!`, chained comparisons, `is`, `let … else` give their facts to the right places. `return`, `?` prove `ensures` at their point.

**Calls**: `requires` of the callee with arguments for parameters are goals here; afterwards `mut` arguments get new terms, `ensures` are facts (with `old` = the terms before the call). A function without contract offers derived facts, computed once per function and kept in its record: range of an integer result, `len` of a run result as a linear term over the parameters,
"result is an index of parameter i" (`oblig_tell.r`: candidates are offered at every `return` and stay when all of them prove it). Methods of the library that the prover should understand have contracts in the library source (`len`, `push`, `pop`, `split`, `min`, `max`, `clamp`, `abs`…), nothing is built in.

**Loops**: variables that the body can assign get new terms at the head. Facts there: the invariants. `while c`: head, facts of c, body, prove invariants again and `decreases`; after the loop: head with `not c`, joined with the states at each `break`.
An `invariant` at `for i in a..b` speaks about the round that comes next: goal for `i = a` before the loop and for `i + 1` after a round; known behind the loop for `i = max(a, b)`, after a `break` only what holds there. At `par for`: goal at the end of a round, fact for all rounds behind the loop.
Accumulators (spec 6.1): their `OVERFLOW` goal is one goal for the total on every way out of the outermost loop that adds them up (its end, `break`, `return`, `?`, a jump to a loop outside); the outcome stands at each `+=` statement; behind the loop the variable is the exact total.
`for i in a..b`: `a <= i < b` is known, `b` is evaluated once. `for x in xs`: a hidden counter k with `0 <= k < len(xs)` and `x = at(xs, k)`. Chains with closures (`xs.map(|x| …)`): the body of a closure is walked with the contracts of the method about its arguments (`requires` for the parameters of a `fn` parameter are written in the library:
`fn at(self, i: int) -> T requires 0 <= i < self.len()`).

**Invariants without the author** (Houdini): candidates for each integer variable v that the loop changes, from its terms before the loop, the limits in conditions of the loop, lengths of runs indexed in the body: `v0 <= v`, `v <= v0`, `0 <= v`, `v <= n`, `v < n`, `v <= w`, `v + w <= n`, `v = w + x`, `v = v0 + c * k`, `d * (v - v0) = c * (w - w0)` for steps c, d that do not change in the loop, `v % c = v0 % c`, `s0 + k * lo <= s <= s0 + k * hi` for sums of terms in `lo..=hi`, and `len(xs) = len0` for lists that the body changes only by elements. Take all,
throw out those that fail at the entry or after one round, repeat until none fails. Limit 40 candidates.

**Goals** by node: `INDEX`, `SLICE`, `OVERFLOW` (each `+ - *` on `int` and each store into a narrow type), `DIV0`, `SHIFT`, `UNWRAP`, `CONVERT`, `REQUIRES`, `ENSURES`, `INVARIANT` (entry, round), `DECREASES`, `ASSERT`, `DISJOINT` (two rounds i != j of a `par for`: same place written by both, or written by one and read by the other), `UNREACHABLE`.

**After a goal** its condition is a fact when it was proved or when the check stays: a check that is kept has passed when the program goes on. A goal that is `OPEN` gives no fact.

**Hard and soft facts.** A check may disappear only because of facts that hold in the same build. *Hard*: conditions on the path, ranges of types, checks that stay in every build (index, overflow, `assert`, a `requires` without quantifier and loop, which is tested at the entry
unless the caller proved it), clauses that are proved, and clauses without a loop inside that were not: they are `KEPT`, tested where they stand in every build (`requires` at the entry, `ensures` at the return, `invariant` in every round). *Soft*: a clause with a loop inside (`forall`, `exists`, a call of a function with a loop or recursion) that was not proved;
its outcome is `OPEN`, only `rush test` tests it (an `invariant` in the rounds 0, 1, 2, 4, 8…).
Every fact on the stack carries this bit; a fact derived from a soft one is soft. Goals of safety (`INDEX` to `CONVERT`, `DISJOINT`, `UNWRAP`) are tried with hard facts only. Goals of clauses are tried with hard facts first (`PROVED`, hard for the caller), then with all (`PROVED_IF`: soft for the caller,
no message, counted). The `ensures` of a callee is hard at a call when it was proved from the `requires` and each `requires` it needed is proved at this call. In a `prove fn` everything is hard, because each of its callers must prove its `requires` (`E06` otherwise, with the repair `assert c` or `if c { … }`).

**Hoisting** is left to the optimiser (`opt_loop.r` moves checks that do not change, or are linear in the counter, in front of the loop). A check that stays in the source is therefore not always a check in every round. The outcome `HOIST` exists, nothing gives it today.

**Refuted**: the negation of the goal is proved at this point, so the check fails in every run that reaches it (constant index out of range, `assert 1 == 2`): the values come from a model search over small numbers, are tried by substitution and shown.
A goal that only fails for some arguments is `KEPT`, never refuted (`fn area(w: int, h: int) -> int { w * h }` is a correct program); the note shows the example. In a `prove fn` it is an error.

## 3. Quantifiers

`forall x in a..b: P(x)` as a goal: new constant x with `a <= x < b`, goal P(x). As a fact: kept with its trigger terms (reads `at(s, x + c)` in P); an instance is made for each read `at(s', t)` of a goal or fact of the same run, twice at most. `exists` as a fact: new constant; as a goal: instances from the reads in the facts. Nested quantifiers: the same, outer first.

## 4. Lemmas, induction, termination

A `lemma fn` is walked like any function, all its goals must be proved, and no code is made. A recursive call may use the `ensures` only when `decreases` is proved smaller. `total` = every loop has a proved `decreases` (found for counted loops) and every recursive call too, and no callee without `total`.

## 5. Results

`rush prove file.rush [name]` prints per function the counts and every goal that is not proved: place, goal in the words of the source, what is known (only facts that share terms with it, at most eight), and one or two ready candidates (an `invariant` from the Houdini candidates that failed only because of another one, or a `requires`) tested before they are shown.
Names of goals: `function/kind expression` (`find/index xs[mid]`), `#2` for the second of the same text. Certificates go to `.rush/proofs/` under the hash of the goal and of all facts they use (with the contracts and derived facts of callees as they are now); they name facts by number, the facts are made anew and `cert.r` checks again whenever one is used.
`rush test --paranoid`: the lowering keeps every proved check and gives it the text "proved, but failed".

**When it searches.** Always: ranges of types, conditions that dominate the place, limits of `for`, constants (the quick walk). In `check`, `run`, `test` also: functions with `prove`, `notrap`, `total`, clauses, writes of `par` loops. In `build`: in addition every innermost loop that would keep a check. The rest is `KEPT` and counted as "not tried".

**Floats.** A comparison that is true is a fact and says that both sides are numbers. A comparison that is false is a fact of its own (`!(a < b)` is not `b <= a`) unless both sides are known not to be NaN (constants, `!x.is_nan()`, a side of a true comparison). Goals with arithmetic on floats are not searched.

**Clauses.** Expressions without effects. A function whose body is one expression is put in; of the others the `ensures` is used only when they are proved to end. An operation inside a clause that would trap makes the clause false. `ensures`: a `mut` parameter has its value at the return. An `impl` may not demand more or promise less than its trait: two goals at the `impl`.

## 6. The way into the machine code

`oblig_give.r` puts the proved goals into `g.s.ext.say.out` (32 * node + kind). The lowering asks `chk_wanted(f, g, n, kind)` before it makes a check and `clause_wanted` before it tests a clause (`low_clause.r`). What is not in the table is tested: a node that no walk reached, a body that is expanded or quiet, a goal that was not tried.

- Nodes: index, slice: `N_INDEX`; overflow, division, shift: the operator or the assignment with an operator; conversion: the converted node or the call; `ensures`, `invariant` of a loop: the expression of the clause, all returns or edges together; `invariant` of a structure: the construction, the call that gets the value, or the body for the end of a function;
  `decreases`: its first number; `assert`: the statement. The size of new memory is always tested: the goal says only that the count is not negative.
- **One predicate** says which clauses have a loop inside: `about_quick` (`low_about.r`). A clause with one is `OPEN`: not tested in a build, no fact. All others are tested where they stand: `requires` at the entry, `ensures` on every way out (with a copy of what stands in `old`, made at the entry), `invariant` whenever the head of the loop is reached
  (for `i in a..b` with `i = a`, then `i + 1`; for `par for` at the end of a round), structures first and then `ensures`, because what an `ensures` calls rests on the invariants. `o.sm.tests` has a bit for each kind (`BT_*`); a kind that a lowering does not test must be 0 there.
- A clause of a trait is not tested by the code of its impl. Its `ensures` is a fact only when it is proved.
- Inside of a clause nobody tests that the arguments of a call keep their invariants. Promises and derived facts of such a call count only for values whose invariant is known.
- Names of the pattern of a loop have values only inside of a round. In an invariant they are refused (`E0603`) unless the loop is `for i in a..b` or `par for`.
- `rushc -p` leaves out what is proved, `rushc -P` keeps it and lists the places (`; proved SITE`): a run that ends at one of them has found a mistake in the proofs.
- `apart_proved(f, loop, local)` is there in every build, also without `-p` (section 8).

## 7. How much is searched

`proofs_want(o, all)`. Without `-p` nobody uses the outcomes of checks, so `all` is false: only bodies where the author has said something are searched (clauses of their own or of their trait, invariants and measures of loops, `par for`, calls of a `prove fn` or lemma) and what these call. Every other body gets one quick walk that asks only whether something certainly fails: 60 steps for a question, no invariants for loops, only small callees looked into.
The 82,000 lines of the compiler: 4.8 G instructions (4.8 M for each 80 lines), of 1,002 functions of the lexer package four took 13.3 of 13.7 seconds before. The quick walk finds 80 of the 92 certain failures in 266 test programs; the other twelve need an invariant.
A goal may take 6,000 steps, and 36,000 when a failure refuses the program (`prove fn`, demands of one); a body 400,000. The full search is slow for functions of several hundred lines: `-p` is for programs of ordinary size so far.

## 8. More goals

- **Certain failures** are `E0604`, with the values (`index 7, length 3`), also in functions nobody calls; inside of `attempt` and in tests the note N405. Open goals of a `prove fn` are `E0606`, a demand of one that the caller does not prove is `E0605`.
- **Lemmas and `total`** have to end (`oblig_end.r`): `decreases`, `while a < b`, or a parameter that shrinks at every call.
- **Impls** (`oblig_impl.r`): what an impl demands follows from its trait, what the trait promises follows from the impl (`E0607`), so a caller through the trait may rely on the promise. `notrap` holds in everything that is called; a function value is not known, so it is refused.
- **Library words** are statements in clauses: `xs.contains(x)` is `exists`, `xs.all(f)` and `xs.any(f)` are `forall` and `exists` when `f` only computes; in code they are the same as facts about the result.
- **Guesses** for a loop: the invariants of the loops around it, and the demands of the `prove fn` called in it. Nothing is told about them.
- **par for** (`oblig_par.r`): every index is written down where it is evaluated. For a write of one round and any access of another one the facts of the second round are copied with new unknowns; then the indices have to differ. `E0701` only when two rounds certainly meet, or can meet for arguments that a caller may give; otherwise the loop runs on one thread. Not looked at: loops over several ranges, accesses in closures.
- In messages the value of a `mut` parameter at the call is written with `old`.

## 9. Limits

A `requires` with a loop in an ordinary function is tested by nobody, its callers are not refused. Results of recursive functions are known only by their promises. Floats: order and NaN, no rounding. A `match` with a pattern inside of a pattern is one unknown for the parts behind it. GO_COUNT says only "not negative". No hoisting of `par` conditions (`s >= w`) into the program yet.

## 10. Tests

`tests/oblig.sh`: every program of `tests/prove/ok` and `bad` in both builds, then random programs. `//~ refuted index` or `//~ kept overflow, open invariant` at the end of a line says what is not proved there (`tool_prove -t` compares).
`tests/clauses.sh`: small programs that must stop exactly at the clause marked `//! fails`, before anything that rests on it, with and without proofs, interpreted and as machine code.
`tests/proved.sh`: programs that exist run with every check, also those that are proved; one that fails was proved wrongly.
`tests/prove/fuzz`: `fuzz.py` (numbers, runs, loops, contracts, with their meaning in Python), `chains.py` (chains, closures, structures, traits, maps, texts; a run tells the truth), `rounds.py` (par loops against all pairs of rounds), `strength.py` (planted mistakes).
`tests/prove/repairs.py`: takes out the repair of each hole that existed; a test has to notice.
