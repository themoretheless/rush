# The proof engine: interface

Files: `compiler/cert.r` (the language of statements and the checker of certificates, trusted) and the solver (not trusted): `prove.r` (numbers, sums, terms, formulas, facts), `prove_rows.r` (elimination and models),
`prove_case.r` (which facts, products and cases to use; proofs), `prove_ask.r` (certificates as text, counterexamples, questions, limits, printing), `prove_store.r` (certificates of earlier builds), `prove_loop.r` (invariants).
Order in a build: `base.r cert.r prove.r prove_rows.r prove_case.r prove_ask.r prove_store.r prove_loop.r`. Prefixes for users: `t_` terms, `f_` formulas, `pv_` everything else; kinds of nodes `X_`.
Nothing here knows the syntax tree. Numbers are mathematical integers: ranges of storage types, wrapping and overflow are facts and goals that the caller writes.

```rush
mut p = prover_new()                      // one value for all functions; prover_reset(p) forgets everything and keeps the memory
```

## Terms: a term is an int, 0 = none. Equal terms get equal numbers (except new unknowns)

| | |
| --- | --- |
| `t_int(p, v)`, `t_pow2(p, k)` | constants; `t_pow2` up to 2^120, for `2^64 - 1` and the like |
| `t_var(p, name, lo, hi)` | a new unknown integer each time; `lo hi`: terms or 0. `name` is a number of the caller, only for messages. Limits hold everywhere, so there must be a number between them in every case: constants, or terms that differ by a constant. Any other upper limit becomes a fact at the present place |
| `t_add t_sub t_mul(p, a, b)`, `t_neg(p, a)` | |
| `t_div t_mod(p, a, b)` | rounded down, meant for `b > 0`; `a mod b` in `0..b` |
| `t_quot t_rem(p, a, b)` | rounded to zero, as `/` and `%` of the language. Case split on signs that are not known from ranges: use `t_div` when `a >= 0` was proved |
| `t_shl t_shr(p, a, k)`, `t_band t_bor t_bxor(p, a, b)` | `k` a plain int; bits of numbers as wide as needed (two's complement). Exact for constant masks; for an unknown mask `m >= 0`: `0 <= a & m <= m` |
| `t_min t_max(p, a, b)`, `t_abs(p, a)` | |
| `t_if(p, cond, a, b)`, `t_truth(p, f)` | value chosen by a formula; 1 or 0 |
| `t_fun(p, name, lo, hi)` | a new uninterpreted function with results in `lo..=hi` (0 = no limit; terms that differ by a constant) |
| `t_app(p, g, args)`, `t_app1(p, g, a)`, `t_app2(p, g, a, b)` | arguments: numbers or runs |

Runs are functions of the index with a length. Versions, stores and parts live here:

| | |
| --- | --- |
| `t_run(p, name, lo, hi, len)` | new contents: elements in `lo..=hi` as with `t_fun`, `len` a term. `[x; n]` is `t_run(p, 0, x, x, n)` |
| `t_len(p, r)`, `t_at(p, r, i)` | |
| `t_store(p, r, i, v)`, `t_push(p, r, v)` | the run after a write; same length, or one more |
| `t_part(p, r, from, len)` | `r[from .. from + len]` |
| `t_pick(p, cond, r, s)` | the run after `if` |

## Formulas: also ints from the same table

`f_le f_lt f_ge f_gt f_eq f_ne(p, a, b)`, `f_not(p, f)`, `f_and f_or f_implies f_iff(p, f, g)`, `f_true(p)`, `f_false(p)`, `f_nonzero(p, t)`,
`f_all f_any(p, x, from, to, body)` with `x = t_idx(p, name)` made new for this quantifier, range `from <= x < to`.

## Facts and questions

Facts form a tree: `pv_back` only moves the current end, nothing is erased, so a position can be visited again.

| | |
| --- | --- |
| `pv_mark(p) -> pos`, `pv_back(p, pos)` | the current end of the facts; go back to an earlier one. `pv_here`, `pv_goto` are the same two under names that fit a later visit |
| `pv_assume(p, f) -> int` | number of the fact. Costs a push; the work is done when somebody asks. Facts with alternatives (`c ==> F`, `a \|\| b`) are touched only when they share terms with a question and its model breaks them |
| `pv_ask(p, goal, steps) -> int` | `PV_PROVED`, `PV_REFUTED`, `PV_UNKNOWN`, `PV_BUDGET`. `p.spent` = steps used by the last question |

After `PV_PROVED`: `p.used` (numbers of the facts that the proof needs), `p.cert` (number of the certificate). The certificate was accepted by the checker before the answer is given.
After `PV_REFUTED`: `pv_value(p, t)` gives the value of a term in the counterexample, `pv_put_model(o, p, names)` writes it. It was evaluated against every fact at this position.
It is a run of the program only when no fact at this position is weaker than the program (heads of loops, results of calls); that is the caller's knowledge.
After `PV_UNKNOWN`: `p.why` = `UN_LINEAR` (needs products beyond the fragment), `UN_QUANT` (a quantified fact could not be evaluated or used), `UN_DEEP` (too many cases), `UN_WIDE` (numbers above 122 bits).
`pv_value` then answers with values that may be spurious.

`pv_low(p, t)`, `pv_high(p, t) -> term`: limits of a term from the limits of its unknowns alone, without facts and steps; 0 = none. `pv_put_term(o, p, t, names)` writes a term or formula.
`pv_size(p, c)` = bytes of certificate `c`, `pv_check(p, c)` checks it once more.

`pv_project(p, goal, keep, steps) -> formula`: the weakest condition over the terms in `keep` (unknowns) that closes the goal, 0 = none: test to hoist, missing `requires`, hint.

## Loops

One walk is enough. Record positions, ask afterwards. All loops of a nest support each other.

| | |
| --- | --- |
| `pv_loop(p) -> l` | called at the head, before the unknowns of the head are made |
| `pv_vars(p, l, vars)` | once, before the first `pv_edge` of `l`: the unknowns (`t_var`, `t_run`, `t_fun`) that stand for the values at the head |
| `pv_edge(p, l, next) -> int` | called where control enters the head and where it goes back: the facts at this position hold there, the variables get the terms `next`. Edges are numbered from 0; edge 0 is the entry |
| `pv_head(p, l, guard)` | puts a marker among the facts: if `guard` holds, all invariants of `l` hold here (normally `f_true(p)`) |
| `pv_born(p, u, l)` | the unknown `u` was fixed before `pv_loop(l)` although its term is made later (0 = before every loop). Call it right after making `u` |
| `pv_guess(p, l, f) -> g` | an invariant that somebody wrote. It is used only if it survives. It may mention the variables of `l` and unknowns that were made before `pv_loop(l)`; every other unknown belongs to one round, such a guess is refused (`pv_dead` = 0) |
| `pv_want(p, f) -> w` | registers a goal at the current position before the loops are solved: a source of templates, and answered by `pv_solve` |
| `pv_templates(p, l)` | allows the usual candidates (directions, limits, order, equations of constant steps, sums, remainders); after all edges of `l` and all wants are recorded. They are made only when a goal needs an invariant |
| `pv_solve(p, l, steps)` | for `l` and all loops made after it: checks all guesses, answers all wants |
| `pv_got(p, w) -> int` | outcome of a want; `pv_got_cert(p, w)` its certificate |
| `pv_dead(p, g) -> int` | -1 = the guess is an invariant, otherwise the number of the edge that breaks it (0 also when it was refused or the steps ran out) |
| `pv_alive(p, l, out)` | all formulas known to be invariants of `l` |

Candidates of templates are checked only when a proof needs them. A candidate counts as a fact only when every edge preserves it and all proofs of this use such candidates only (largest inductive set of what was needed).
`pv_ask` at a position inside a loop does the same for its single goal, also after `pv_solve`.

Values of a refuted goal inside of a loop: the unknowns of a head have values that no known invariant excludes. That is not a run of the program: call it a counterexample only after the program was run with it.

## Certificates of earlier builds

| | |
| --- | --- |
| `pv_load(p, bytes)` | once, before the first function: takes the certificates of a file and keeps from now on what is found. An empty text starts a new file. Several files may be loaded |
| `pv_name(p, name, hash)` | after `prover_reset` and before the first question of a function: a number for the text of a name, the same in every build (`hash_bytes`). Name 0 is the function itself. Unknowns without it are told apart by their order alone, so a change at the beginning of a function makes the certificates behind it useless |
| `pv_save(p, out)` | after the last function: the certificates that were used, for the next build. What nobody used is left out |

Nothing else changes: a question looks for a certificate first and searches when there is none. `p.ce.past.hits` and `p.ce.past.lost` count both.
An entry stands under the hash of the function and of its goal. It names its facts by their hashes and nodes by their places in goal and facts, so it is found again when other parts of the function change. Goal and facts are those of the present program and the checker goes through every entry before it counts,
so the file needs no trust: a damaged or planted one only means that the search has to be done. Invariants are kept as formulas with the certificates for each edge; no templates are made when all are found.
The same program gets the same answers with and without the file. After a change some goals of the changed function may be decided that an empty file leaves open, or the other way round (about 1 in 1000 random loops), because the templates are made in another order: who needs equal bytes on two machines builds without the file.
Goals that are not proved are searched in every build.

## Numbers and floats

Numbers have 122 bits and a sign. A term or a sum beyond them is no mistake, the answer is "unknown" (`UN_WIDE`). Limits of `i64` and `u64`, products of two of them and sums of such products fit.
There are no floats here. The caller models a float as its place in the order, an integer (both zeros the same place), and one more fact "is a number": `a < b` is true when both are numbers and the places compare, and false says nothing more unless both are known to be numbers.

## Trying statements by hand

`provetest FILE [-v | -t] [STORE]` reads lines `name | expected | facts |- goal` (`tests/prove/*.txt`): `-v` prints steps, sizes and invariants, `-t` times, STORE is a file of certificates that is read and written. Unknown names are unknown numbers, `xs[i]` reads a run, `f(i)` calls a function:

```
index | proved | 0 <= i ; i < len(xs) |- 0 <= i < len(xs)
sum   | proved | head i = 0 ; { i < len(xs) ; want 0 <= i < len(xs) ; next i = i + 1 } ; done |- i >= 0
write | proved | 0 <= i < len(xs) ; let ys = xs[i := 5] ; j != i |- ys[j] == xs[j]
order | proved | forall i in 0..n: forall j in i..n: xs[i] <= xs[j] ; 0 <= a <= b ; b < n |- xs[a] <= xs[b]
```
