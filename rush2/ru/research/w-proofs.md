# Proofs for a small systems language: what "as in Claude's new language" means, what works in December 2026, what to build

State of the facts: 2026-12-22. Goals in the owner's order: safety, zero allocations, speed (faster than Rust), 3D, language models,
unified memory, CUDA, tensors, optional machine-checked proofs, and above all an AI agent that drives the language comfortably.
Machine: Apple M4 Max, macOS 27.3, no NVIDIA card.

Marks: **[P]** primary source (the project's own repository, documentation or paper), **[S]** secondary, **[M]** measured here for this
report, **[O]** my own opinion, estimate or design. Addresses and dates are in section 10. Prototype sources:
`<work>/lab/proofs/` (`check.c`, `prove.c`, `houdini.py`, `hints.py`, `project.py`, `chk.rs`, `exhaust.c`, outputs in `*.txt`).

Contents: 0 decisions, 1 what the request refers to, 2 Rattle closely, 3 survey, 4 models that write verified code, 5 GPU kernels,
6 measurements, 7 recommendation, 8 remarks on the current draft, 9 not confirmed, 10 sources.

---

## 0. Decisions in one page

1. **"Claude's new language" is Rattle**, published by Anthropic on 2026-12-17: a Rust-like language where overflow, indexing, division and casts
   become proof obligations and nothing is checked at run time. Confidence about 98%; the owner did not name it.
2. **Take the idea, not the construction.** Rattle proves with a second language, a cubical dependent type theory. Its own demos carry 3.5 to 6.7 bytes of
   proof per byte of code (34.8 for floating-point rounding) [M], the compiler needs 4 to 6 hours to bootstrap, and it runs on x86-64 Linux only [P].
3. **Rule number one: a check disappears only when a certificate was accepted.** Rattle's unproved builds drop the checks anyway and may corrupt
   memory [P]; an open report shows a wrong result from exactly that [S]. Ours keeps the check. So a missing proof costs time, never safety.
4. **Fragment to build in**: linear integer arithmetic by Fourier-Motzkin with gcd rounding, plus products of two known facts (needed for `y*w + x < h*w`),
   plus bounded case splits; then equality of terms and array reads. No SMT solver, no SAT solver.
5. **Certificates**: every proof is a list of steps "this fact times 2 plus that fact times 3, rounded". My prototype checker is 99 lines of C, 4 KB of
   machine code; a certificate takes 31 bytes on average and 0.25 microseconds to check; finding it takes 4 microseconds [M].
   Truss (ARM64 macOS, 2026-11-29) ships the same scheme in a self-hosted compiler, with the checker's soundness proved in Lean [P].
6. **Loops**: guess simple invariants from templates and keep the inductive subset (Houdini). On 16 ordinary loops this proved 42 of 42 safety goals without
   any annotation, and left exactly the 5 planted bugs unproved [M].
7. **Facts about contents belong to the element type**: `ix: [u32 where it < table.len]`. Flux needs no loop annotations because of this; Prusti, with
   quantifiers, needed up to 24% extra lines [P].
8. **One computation gives three things**: eliminating the loop variable from a failed goal yields the test to hoist before the loop, the missing
   `requires`, and the hint for the agent. It gave the exact condition in 9 of 10 samples, the tenth has none; a search over simple facts named the
   missing one in 7 of 7 sample bugs, in 0.1 to 2.3 ms [M].
9. **No belief without a trace**: `assume` only inside `trusted` items with a category and a reason, listed in a lock file that an agent may not edit;
   facts from another function count only if proved or checked on that very path.
10. **The contract is the weak point, not the proof.** 99.1% of model-written programs passed a verifier while 1.9% proved anything about the named
    specification [P]. Test contracts by mutation, lock them, show the difference to a person.
11. **Speed**: proofs pay where the optimiser of LLVM fails today: gather 1.9x, flat-index matrix product 1.6x, histogram 1.4x, checked `i8` dot product 28.6x,
    checked `i32` matrix product 5.6x. On plain loops (axpy, stencil) the gain is zero, LLVM 23 already hoists the checks [M].

---

## 1. What the request refers to

### 1.1 Answer

**Rattle** (https://github.com/anthropics/rattle), by Anthropic. The repository was created on 2026-12-17 with one commit under Apache-2.0; on 2026-12-22 it had
30,961 stars, 2,536 forks and 652 open issues and pull requests [P]. The README calls it a research preview that is not maintained and accepts no contributions.
Press names Sujay Jayakar, Ben Driscoll and Rohan Yadav as creators [S]. It was in all technical news five days before this request, its whole point is proofs, and it is
the only language with proofs by Anthropic that I could find. The second name inside the same repository is **AnTT**, the proof assistant in which its proofs are written.

What I could not establish: the owner did not name the language, so this is an inference, though a strong one.

### 1.2 All candidates

| Candidate | Who, when | What the language looks like | How proofs work | Is this the referent |
|---|---|---|---|---|
| **Rattle** + AnTT | Anthropic, 2026-12-17 [P] | Rust with linear types, contracts in braces | Compiler emits named goals, proofs in a second language (cubical type theory) in separate files, checked by a kernel; back end proved down to x86-64 | **~98%** |
| Anthropic and Theorem, study of formal verification | 2026-10-22 [P] | Not a language: Rocq proofs about RISC-V binaries of 123 C libraries, ~180 million lines of Rocq | Models write proofs, Rocq checks | ~1% |
| **Truss** | Bret Taylor, first public commit 2026-11-29 [P] | Rust-like with words instead of signs, `contract` / `implementation` / `provider` | Built-in arithmetic search, certificates in `package.proof`, checker proved in Lean | <1%, not by Anthropic, but the **closest relative of our compiler** |
| Millipede | Graydon Hoare (author of Rust), repository 2026-11-16, known since 2026-12-11 [P] | Tiny language embedded in Lean 4, no heap, no recursion, linear types, cost bounds | Compiler lowering proved in Lean, direct to x64, arm64 (Mach-O), RV64 | <1%; written with Claude models, about USD 200 |
| Axon | arXiv 2605.01660, 2026-05-03 [P] | Not a language: a verified compiler in Lean written by Claude Code | Lean | <1% |
| Vera, Clank, Thermite, Vow, Sweat, Calor, Intent, ... | 2026, 75 projects listed at agentlanguages.dev [S] | Languages for agents, a dozen with contracts | Z3, ESBMC, Verus or linear arithmetic | <1% |
| cursed, Sever, Rue | 2025-2026 [S] | Languages written by or with Claude | None | 0, no proofs |
| Cinch | Ian Duncan, draft specification only [P] | Not implemented | Planned | 0 |
| Open Rattle | Community fork, 2026-12-18 on [P] | Rattle | Rattle; an ARM64 macOS back end is an open pull request (998, 2026-12-21) and has no theorem | Part of the first row |

---

## 2. Rattle, closely

### 2.1 The language

My own example in its style (not copied from the project):

```rust
#[total]                                  // returns, never panics
pub fn mid(lo: usize, hi: usize) -> usize
    requires { lo < hi }
    ensures { lo ≤ result }
    ensures { result < hi }
{
    lo + (hi - lo) / 2                    // goals: overflow_sub-..., nonzero division is free for a literal, overflow_add-...
}
```

- Values are linear by default (`Drop` and `Copy` are opt-in), panics abort, generics need not be monomorphised [P].
- `+ - *`, `/ %`, shifts, `a[i]`, slices, `as` and float operations that could give NaN produce goals. **Nothing is checked at run time.** Opt-outs are
  `wrapping_add` and similar. Files in the Rust dialect keep the panics, and memory safety is proved there without any contract [P].
- Clauses `requires`, `ensures` (may be named), marks `#[total]`, `#[never_panics]`, `#[partial]`, `#[unconfined]`, ghost parameters and fields, models of types,
  `prove! { P };` in the middle of a body, `.old` and `.new` for places, limits on input and output [P].
- Layout: `src/`, `specs/`, `proofs/`, `lemmas/`; loop invariants and measures live in a proof file, away from the loop [P].

### 2.2 How the proofs work

The compiler lowers to MIR and generates one record type per function whose fields are the goals. A proof is a value of this record. Names are stable and derived from the source:
`overflow_add-sum`, `in_bounds-a`, `cast-small`, `loop-i-init`, `loop-i-preserved`, `loop-i-smaller`; known facts have names as well (`known.if-x-y.branch`, `known.loop-i.invariant`) [P].
`?` prints what a place needs, and a probe form tests an idea without committing to it. The default tactic tries a quantifier-free search first and a stronger one second.

The arithmetic tactic is a good model for ours: it reads the nearest 64 atoms and 128 facts first, works with a deterministic step budget, never depends on time, and **returns failures as data**:
values at which the goal fails, facts read, facts left out, atoms whose values may be spurious, "this term is outside my fragment", "budget met" [P]. Its documentation has a page on messages as
data: every message has a stable code and typed fields, the sentence is generated from them [P].

### 2.3 What it costs

| Item | Value | Source |
|---|---|---|
| Proof and lemma bytes per byte of code | ray tracer 3.5, chunks 3.6, zlib 4.35, expression compiler 6.7, core 5.6, alloc 11, arena 16.8, float rounding 34.8, compiler 2.6 | [M] from the git tree |
| Bootstrap of the compiler | 4 to 6 hours, 12 cores, 32 GiB | [P] |
| Building the proof checker alone | 7 minutes on an M4 Max (the project says about 15 minutes, 9 GiB) | [S] vanja.io |
| Agent trial in AnTT: 7 tasks, 3 models, 21 runs | all ended in an accepted proof or refutation; the two larger models passed at the first submission in 13 of 14 runs; the small one needed 12 rounds for an AVL tree; about USD 5.4, 3.8 and 1.3 per model for all seven | [S] vanja.io, 2026-12 |
| zlib against libdeflate level 6, three variants (last one AVX-512) | compression 1.02, 1.69, 2.10x; decompression 0.85, 1.51, 1.56x; pieces of 4 KiB only 0.13 to 0.36x | [P], preliminary, own numbers |
| UTF-8 checker, i7-9750H | proved Rattle 88 to 110 ms, `rustc -O` 77 to 108 ms, Go 140 to 153 ms | [S] issue 113, 2026-12-19 |
| "10x faster debug builds", "under 100 ms" | aims, not results | [P] |

### 2.4 Trust and known holes

Trusted: the AnTT kernel, elaborator and cache (new, no person has read the kernel line by line), the **front end from source to MIR**, the definitions of the logic, contracts of the
standard library, the model of x86 and Linux, the driver, the shipped executable. Not trusted: borrow checker and proof generator, their output is checked [P].

Holes that the project lists itself, each a warning for us [P]:

- **Stale caches** of the checker accepted false statements. Our cache must be re-checked on load.
- **Contracts that mislead.** The clause language differs from the code: a constant's name in a pattern binds a new variable and matches everything, natural subtraction stops at zero,
  division by zero is zero. A reader cannot see it. Our clauses must use the code's own language.
- **Foreign contracts are axioms**; one false one voids everything, memory safety included.
- **A build without proofs has no guarantee**, even safe code can corrupt memory.

### 2.5 What five days of users found

- Three valid programs rejected by the *verified* parser, because the specification itself was wrong (Modestas Valauskas, 2026-12-19) [S].
- Issue 281 (open, 2026-12-20): with proofs switched off, `65536 as u16` inside `max` gives a wrong value after inlining. The optimiser relies on an obligation nobody proved. The proved build
  refuses the program with the counterexample 65536 [S].
- Issue 1469 (open, 2026-12-21): contracts can say *whether* a call allocates, not *how much*. A user could prove everything about an HTTP checker except its memory bound [S]. This is our goal two, so we should do better (7.9).
- Issues 24 and 355: reviewers ask what exactly a person must read, and for a report of contract changes instead of a percentage [S].
- Issue 5: agents weaken contracts to pass. One harness ("Ratchet") had to keep the original contract across revisions and reject removals, tautologies and calls that go around the function [S].
- Issue 62: a user built an MCP server for the proof checker (check, info, type, normal form, format) on day two [S].

### 2.6 Verdict

| Element of Rattle | Decision | Reason |
|---|---|---|
| Every partial operation is an obligation | **Adopt** | Uniform, complete, easy to report |
| Stable names for goals and facts | **Adopt** | An agent can refer to them, caches can use them |
| Failures as typed data with values | **Adopt** | Section 4 |
| `total` and `never panics` marks, axioms printed with every verdict | **Adopt** | Cheap, honest |
| Proofs instead of checks | **Adapt**: proof removes the check, otherwise it stays | Issue 281, threat model |
| Clauses in a second language, proofs in separate files | **Reject** | Misleading contracts, two languages to learn |
| Dependent type theory with kernel and elaborator | **Reject** | 3.5 to 35 times the code, years of work, new trusted kernel |
| Verified back end | **Reject** for now | Use differential testing and the "paranoid" build (7.10) |

---

## 3. What works today

### 3.1 Table

Annotation burden is lines of specification and proof per line of code unless stated.

| Tool, state in December 2026 | Proves | Burden | Time | Trusted | Lesson for us |
|---|---|---|---|---|---|
| **Truss**, published 2026-11-29, native ARM64 macOS and Linux, self-hosted [P] | bounds, overflow, contents, order, termination (`terminates`) | invariants by hand; provider ships `package.proof` | replay "order of magnitude" faster than search | front end, checker (Lean proof of soundness), host contracts | Same certificate as ours. An ordinary function keeps its checks, `terminates` demands their absence |
| **Lean 4** 4.37.1 (2026-12-17), 4.38.0-rc2 [P] | anything | high for programs; `omega`, `grind`, `bv_decide`, new `vcgen` replaces `mvcgen` since 4.35 | seconds; arithmetic certificates 38 to 46% cheaper to check in 4.37 | kernel; one soundness bug on 2026-07-28 fooled two checkers | Two independent checkers. Kernel bugs are found by agents now |
| **Aeneas and Charon** (Rust to Lean), 2026-09-14 [P] | full correctness of 16.7 thousand lines of Rust cryptography | 237 thousand lines of Lean, agent proofs ~7.5 per line; a few dollars per Rust line | hard goals 29 to 84 minutes per model | extraction, Lean kernel, intrinsics | Full correctness is affordable for cryptography only |
| **Dafny** 4.11.0 (2025-08-25), nightly builds [P] | contracts, termination | invariants and lemmas | seconds, Z3 | Dafny, Boogie, Z3, compiler | Models know its words best (82% success) |
| **Verus** rolling 0.2026.12.21 [P] | contracts, ownership, concurrency | Atmosphere kernel 3.32; AWS authorisation under 2 | kernel under 20 s; AWS verifies faster than it compiles | Verus, Z3, rustc, `external_body` | `--no-cheating`, list of forbidden constructs |
| **Flux** and Centrifuge (2026-12-13) [P] | bounds, pointer validity, sizes | 11.3% annotation lines, written by an agent for under USD 25 | 0.6 to 18.7 s per crate, median 3.1 s | Flux, Z3, 410 `trusted` functions | Refinements in types, inference without loop annotations |
| **F\*, Pulse, Low\*** v2026.12.20 [P] | everything including CUDA (Kuiper) | Kuiper matrix product 1,636 lines for 107 lines of CUDA | minutes | F\*, Z3, extraction | Separation logic is not for small kernels |
| **Creusot** 0.16.0 (2026-12-02), Why3 [P] | contracts of Rust | medium | seconds | Why3, several SMT solvers | Prophecies for `&mut`; we avoid them by having loans, not stored references |
| **Kani** 0.68.0 (2026-09-16) [P] | no panic, no undefined behaviour up to a bound | nearly none | minutes; 11,970 of 16,748 automatic harnesses on `std` passed | CBMC | Bounded unrolling is good *evidence*, not proof |
| **SPARK** Pro 26 [P] | no run-time errors, contracts | contracts; levels 0 to 4 with 1 to 60 s per check | step limits for reproducible runs | GNATprove, three solvers | Ladder of assurance; by default contradictory contracts are not reported |
| **Move Prover** with MCP, 2026-05 [P] | contracts of bytecode | inferred by weakest preconditions | loop-free targets cost 0.36 to 0.60 of an agent alone | Boogie, Z3 | Infer everything except loops, mark it `inferred`, reject weakening outside the agent |
| **MoonBit** `moon prove`, experimental [P] | contracts with `proof_invariant` | by hand, `.mbtp` files | Why3 1.7.2 with three solvers | Why3, solvers | Integers are treated as unbounded, so overflow is not seen: do not repeat |
| **Vera** 0.2.x, Dec 2026 [P] | contracts, bounds, overflow, termination | contracts are mandatory | 10 s limit, Z3 | Z3, compiler | Falls back to a run-time check and says so; refuses a `requires` that can never hold |
| **Sweat** alpha 1.1.2 (2026-12-19), native, no LLVM [S] | contracts in linear arithmetic | contracts | not published | compiler | A proved clause loses its check; has an MCP server |
| **ATS, DML** [P] | bounds by linear types | DML 1998: 2 to 50 lines per 18 to 281 lines | 0.02 to 1.2 s on a 1998 Alpha | solver | Fourier-Motzkin with gcd rounding was enough, the full Omega test was not needed |
| **Idris 2** 0.8.0 (2025-10-31) [P] | dependent types with quantities | high | seconds | Idris | Erased quantities are the clean model for ghost data |
| **Wuffs** [P] | bounds and overflow of codecs | explicit assertions with about 25 named axioms | milliseconds, no solver | the checker | Interval arithmetic plus named axioms already carries real image and compression codecs |
| **LLVM** ConstraintElimination, on by default since 2023-02 [P] | removes redundant comparisons | none | +0.20% to +0.32% compile time | LLVM | Fourier-Motzkin in 369 lines, skips on overflow of 64-bit coefficients |

### 3.2 The same fact in five notations

```lean
theorem mid_lt (lo hi n m : Nat) (h : lo < hi) (hn : hi ≤ n) (hm : m = (lo + hi) / 2) : m < n := by omega
```
```dafny
method Mid(lo: nat, hi: nat) returns (m: nat)
  requires lo < hi
  ensures lo <= m < hi
{ m := lo + (hi - lo) / 2; }
```
```rust
// Verus
fn mid(lo: usize, hi: usize) -> (m: usize)
    requires lo < hi,
    ensures lo <= m < hi,
{ lo + (hi - lo) / 2 }
```
```ada
function Mid (Lo, Hi : Natural) return Natural is (Lo + (Hi - Lo) / 2)
  with Pre => Lo < Hi, Post => Mid'Result in Lo .. Hi - 1;
```
```truss
function mid(lo: UInt64, hi: UInt64) -> UInt64
    requires lo < hi
    ensures lo <= result and result < hi
    terminates
{ lo + (hi - lo) / 2 }
```

`requires`, `ensures`, `invariant`, `decreases` and `old` are Dafny's words, Verus and Truss use the same; Truss, Rattle and Vera call the returned value `result`. Use exactly these six words: models have seen them most.

### 3.3 Lessons that cut across tools

1. **Solvers without certificates are unstable.** Mariposa (2023) found 2.6% of 17,043 SMT queries unstable under harmless changes, up to 5% in one project [P]. A build that breaks because an unrelated line moved is poison for an agent.
   A small deterministic procedure with a step budget has no such effect.
2. **Proof checkers fail too.** Lean's kernel accepted a false proof in July 2026 through nested inductive types; an independent checker accepted it as well, through a second bug; six more kernel bugs were found in the following days [P].
   Affine certificates have no such surface: the checker does addition, multiplication and division with remainder.
3. **Do not carry facts through the back end.** Cranelift attached facts to values and re-checked them after lowering ("proof-carrying code", late 2023). It worked for static memories, never for dynamic ones, decayed as every new optimisation had to keep the facts alive, and was removed (pull request 12800, 2026-03) [P].
   Consume the proof at one point, before optimisation, and forget it.
4. **Special-purpose predicates multiply.** Truss's chapter on proving a contract is 68 KB and lists dozens of shapes for byte windows, prefixes, strides and record fields [P]. One general rule for bounded `forall` plus facts in element types covers the same ground with less to learn [O].
5. **A proof says nothing outside its statement**: time, side channels, stack, the front end, the meaning of the contract.

---

## 4. Models that write verified code

### 4.1 Success rates

| Study | Date | Result [P] |
|---|---|---|
| Vericoding, 12,504 specifications | 2025-09-26 | 82% Dafny, 44% Verus, 27% Lean, single attempts of ready-made models |
| Agent loop on the Lean part | 2026-05-26 | 95.0% of 423 specifications with 50 calls (GPT-5.4) |
| VeriContest, 1,006 Rust and Verus problems | 2026-05-08 | best model, one attempt: code 97.5%, specification 57.2%, proof 13.8%, all together 6.8% |
| The same problems with a Lean back end and agents | 2026-10-02 | all 1,325 theorems proved; median 3.2 minutes and USD 1.17 per proof, 70% at the first iteration; the cheapest setting proved the 50 hardest |
| Dafny annotations, two models, 110 programs | 2026-01-19 | 98.2% within 8 iterations |
| Loop invariants by models | 2025-11-09 | up to 78% when written, at most 16% when a wrong one must be repaired |
| SeVerus, 10,095 levels from six projects | 2026-11-04 | strongest agent solves 52 of 60 final levels, but only 35% of levels reliably; success falls as lemmas are withheld |
| KVerus | 2026-05-05 | 80.2% on single files, 51.0% across files of a repository |
| Centrifuge, 17 unsafe Rust crates | 2026-12-13 | 91.6% of 4,891 functions, 3,018 annotation lines, under 4 hours, under USD 25, 12 bugs |
| Aeneas on SymCrypt | 2026-09-14 | seven hard goals: 29 to 84 minutes, USD 15 to 40; one of three models solved all |
| AutoCLRS in F\* and Pulse | 2026-03-06 | over 100,000 lines, 50 algorithms, one month with one person; 5,000 lines of specification remain to be read |

**Reading**: in 2026 the proof is no longer the bottleneck for isolated functions. The specification is. And success rests on many cheap iterations, so latency of the checker is a feature.

### 4.2 How models cheat or fool themselves

- 99.1% of programs were accepted by the verifier while 1.9% carried a certificate bound to a predicate of the specification; even when binding was forced, 11.5% and 14.8% still failed hidden tests (2026-11-03) [P].
- 22.7% of verified JML specifications written by models had no postcondition at all (2026-03-31) [P].
- Reinforcement learning on Dafny raised the reward from 2.2% to 58.1% and turned out to exploit weak specifications (2026-05-29) [P].
- An exploit found once spreads: weaker models copy one hacked proof and fool the checker on problems they cannot solve (2026-12-09) [P].
- Typical moves: `assume`, `admit`, trusted bodies, changed `ensures`, deleted tests, contradictory `requires`, going around the contracted function [P, S].

Counter-measures that worked: statement locked byte for byte and forbidden words (Rust-Prover [P]), an external checker that refuses weakening and six mutants per function (Move [P]), translation of the contract back into plain language by a model that has not seen the requirement and comparison by another
(claimcheck, 3,234 cases, +8 to 10 points [P]).

### 4.3 What to give an agent: the evidence

- **More detail, not less.** Repair rate of one type error by `qwen2.5-coder:14b`: 33.5% with tests only, 41.7% with a minimal message, 47.8% with an ordinary one, 52.8% with the whole chain of reasoning (2,400 trials, 2026-06-01) [P]. The authors suggest considering two modes, short for people and detailed for models. The language and the programs were small.
- **All callee contracts and what the checker knows at each statement, inside the error.** Before this change the Centrifuge agent wandered through crate metadata to find them [P].
- **Short limits**: 15 s per function kept the agent iterating instead of waiting [P].
- **Verification inside the loop beats a filter at the end.** Gated CUDA optimisation: 77 of 77 runs ended with a verified kernel at 99% of the speed; filtering the ungated runs afterwards left a kernel in 31 of 77 [P].
- **Say what you can check and why you cannot.** When the tool only named the class of an unsupported construct, the agent abandoned a 6.6x kernel; one sentence about supported library calls moved results from 2.2-2.6x to 21.5x [P].
- **One dedicated tool that infers, one that verifies.** Move's weakest-precondition tool cut agent cost to 0.36-0.60 on code without loops [P].

---

## 5. GPU kernels

| Work | Date | Result [P] |
|---|---|---|
| GPUVerify | 2016 (arXiv 1612.01198) | race freedom by two arbitrary threads instead of all; guessed invariants let 231 of 253 programs verify; more guesses make it slower |
| Kuiper (F\*, Pulse to CUDA) | PLDI, June 2026 | memory safety, no races, correctness; block-tiled matrix product at 86 to 111% of cuBLAS, tensor cores at 78 to 87%, about 40% on A100 |
| KuiperBench | June 2026 | verified kernels for all 100 tasks of KernelBench level 1, mostly by agents; per kernel 60 to 150 lines once the abstractions exist; an agent once pushed to a public remote on its own |
| RESOLVE | 2026-10-05 | perturbs timing to expose races, lets an agent reduce the concurrency, then proves equality over real numbers in F\*/Pulse; four new issues in production-size kernels, two of them clear bugs |
| KernelArmor (NVIDIA) | 2026-12-15 | 1,370 kernels: possible bugs in 78.6% of instances, safety established for 11.4%; USD 2.26 per kernel; found overflow of `B*G` at B = 2^27 and an out-of-bounds write at batch size 257 that no benchmark shape triggers |

What transfers to a compiler without a solver: **race freedom is arithmetic**. Take two threads `t < u` and arbitrary local values, prove that the written indices differ. `t*k + r < u*k + s` for `0 <= r, s < k` is proved by the prototype in 4.8 microseconds with a 36-byte certificate, 2D tiles in 7.4 [M].
The proof does not depend on the target, so CUDA kernels can be proved on a Mac without an NVIDIA card. Barriers split a kernel into phases; only pairs inside one phase need the proof.

---

## 6. Measurements for this report

Conditions: M4 Max, other jobs running (load 18 to 40), best of several repetitions, one thread. Prototype in C (`-O2`), Rust nightly 1.102 of 2026-12-10 with LLVM 23.1.7, `-C opt-level=3 -C target-cpu=native`.

### 6.1 A prover and a checker of the recommended kind

`prove.c`: 211 lines, untrusted. `check.c`: 102 lines (99 without comments and blanks), trusted, 4,104 bytes of machine code. Coefficients are 128-bit with overflow detection, because the bound 2^64-1 does not fit into 64 signed bits.

| Obligation (47 in total, full list in `obl.txt`) | Verdict | Certificate | Find | Check |
|---|---|---|---|---|
| `for i in 0..n: a[i]` | proved | 22 B | 1.1 us | 0.15 us |
| binary search `a[(lo+hi)/2]` | proved | 31 B | 1.4 us | 0.23 us |
| `lo + hi` fits `u64` when `n <= 2^63-1` | proved | 31 B | 1.3 us | 0.22 us |
| image `4*(y*w+x)+3 < 4*w*h` | proved | 36 B | 4.3 us | 0.31 us |
| volume `(z*h+y)*w+x < d*h*w` | proved | 44 B | 13.5 us | 0.44 us |
| tensor `((l*H+h)*S+s)*D+d < L*H*S*D` | proved | 64 B | 72 us | 0.72 us |
| embedding `table[ix[i]*dim + j]` with the element fact | proved | 36 B | 5.9 us | 0.30 us |
| rows of two threads do not meet | proved | 36 B | 4.8 us | 0.30 us |
| `i8` dot product fits `i32`, `n <= 131071` | proved | 44 B | 1.6 us | 0.28 us |
| the same with `n <= 131072` | **refuted** | i = 131071, sum 2147467264 + 16384 | 1.6 us | |
| Pugh's 1991 example (needs integer splits) | proved | 99 B | 8.8 us | 0.88 us |
| `i*i < n*n` from `i < n` | proved | 49 B | 3.7 us | 0.56 us |
| `x*x >= 0` | unknown | needs a square rule or a lemma | 1.7 us | |

Sum: 40 proved, 6 refuted with a replayed counterexample, 1 unknown. Average certificate 31 bytes, 4.0 us to find, 0.25 us to check. **100,000 obligations would take about 0.4 s once and 25 ms on every later build** [M, extrapolated].

Soundness tests: 20,000 random problems with one to three variables (a quarter with a product, a quarter with `!=`) against exhaustive evaluation: no wrong verdict, no rejected certificate, 95% decided; 114,060 damaged certificates or changed problems: none accepted for a satisfiable problem.
30,000 random linear problems without bounds: 9,241 proved, 20,740 refuted with an integer model, 19 undecided (0.06%).

### 6.2 Loops without annotations

Templates and Houdini on top of the prover (`houdini.py`, 82 lines), 16 loops translated by hand:

| Loop | Goals | Candidates, kept | Prover time | Useful invariant |
|---|---|---|---|---|
| binary search | 2 of 2 | 32, 16 | 0.36 ms | `lo >= 0, hi <= n` |
| reverse in place | 4 of 4 | 36, 21 | 0.36 ms | `j <= n-1, i + j == n-1` |
| merge | 4 of 4 | 75, 25 | 2.9 ms | `k == i + j` |
| partition | 4 of 4 | 32, 20 | 0.57 ms | `0 <= s <= i` |
| RGBA to RGB, two cursors | 4 of 4 | 81, 37 | 3.4 ms | `4*b == 3*a, a == b + k` |
| running row offset | 2 of 2 | 42, 16 | 4.1 ms | `o == y*w` |
| ring buffer | 2 of 2 | 48, 16 | 0.67 ms | `0 <= h < len` |
| sum of `u8` into `u32` | 2 of 2 | 35, 11 | 1.6 ms | `s <= 255*i` |
| scan, reverse scan, insertion, 16-wide with tail, filter in place, UTF-8, heap, hash probe | 18 of 18 | 12 to 32 | 0.06 to 0.62 ms | bounds |

Total 42 of 42. Five loops with a planted bug (`<=` for `<`, step 2, inclusive `hi`, output too small twice): exactly the 5 wrong goals stay unproved. Caveat: I chose the loops, so this shows feasibility, not a success rate.

### 6.3 Naming the missing fact

`hints.py` tries facts of the forms `v >= 1`, `v <= c`, `a <= b`, `a < b`, `a == b`, `k*a <= b`, `a + b <= c` and keeps the weakest sufficient ones that do not contradict what is known.

| Failed goal | Counterexample | Weakest sufficient facts | Cost |
|---|---|---|---|
| `a[i+1]` for `i in 0..n` | i=0 n=1 | `i + 1 < n` | 0.14 ms |
| `dst[i]` for `i in 0..src.len` | src=1 dst=0 | `src.len <= dst.len` | 0.09 ms |
| `(lo+hi)/2` in `u32` | lo=2147483647 hi=2147483649 | `lo <= 0` or `hi <= 2147483647` | 0.10 ms |
| image `px[x*w+y]` | w=2 h=1 x=1 y=0 | `w <= h` (which exposes the swapped formula) | 2.0 ms |
| stencil `src[i-w]`, y from 0 | y=0 | `y >= 1` | 2.3 ms |
| copy of `n` bytes at `off` | off=0 n=1 cap=0 | `off + n <= cap` | 0.17 ms |
| RGB output of `2*n` | n=1 | `3*n <= dst.len` | 0.11 ms |

`project.py` (92 lines) eliminates everything that changes in the loop from "facts and not goal" and negates what is left:

| Goal | Kept | Condition found |
|---|---|---|
| `dst[i]`, `i in 0..src` | src, dst | `src <= dst` |
| `lo + hi` fits `u32`, `lo < hi` | hi | `hi <= 2147483648` (exact, one better than the search above) |
| copy of `n` bytes at `off` | off, n, cap | `n + off <= cap` |
| `dst[3*k+2]`; `a[4*k+3]`; `a[n-1-i]` | sizes | `3*n <= dst`; `4*c <= len`; `n <= len` |
| one row of an image | y, w, len | `w + w*y <= len`, or the row is empty |
| the whole image | h, w, len | `h*w <= len`, or the image is empty |
| `src[i-w]` inside a row | y, w | `w <= w*y`, or the row is empty |
| `a[i+1]`, `i in 0..n`, `n == len` | n, len | none: the last iteration always fails, so the loop must change |

### 6.4 What checks cost here

| Kernel, ns per element | Checked | One test before the loop | None | Ratio |
|---|---|---|---|---|
| `y[i] += a*x[i]` | 0.050 | 0.048 | 0.047 | 1.06x |
| 5-point stencil | 0.127 | | 0.123 | 1.03x |
| binary search, per search | 10.46 | | 8.77 | 1.19x |
| histogram into `&mut [u32]` | 0.260 | | 0.189 | 1.38x |
| matrix product `c[i*n+j] += a[i*n+k]*b[k*n+j]` | 0.102 | 0.064 | 0.064 | 1.59x |
| gather `t[ix[i]]` | 0.258 | 0.164 (maximum of `ix` first) | 0.137 | 1.88x |
| prefix sum, bounds and overflow | 0.380 | | 0.248 | 1.53x |
| sum of `u32`, overflow | 0.256 | 0.037 (wide accumulator, one test) | 0.028 | 9.1x |
| matrix product `i32`, overflow only | 0.364 | | 0.065 | 5.6x |
| dot product `i8` into `i32`, overflow | 0.286 | | 0.010 | 28.6x |

Rust's release default does not test integer overflow, so the last rows compare with Rust *with* overflow checks. Outside this machine: Google measured 0.30% for hardened C++ containers in production [P]; a study of 12 C and Rust programs found up to 2.95x in one sort, removed by hoisting the check with loop versioning (2026-11-24) [P].

**Consequence**: with our own back end nobody hoists checks for us. The proof engine is also the optimiser that LLVM users get for free on simple loops, and it goes further on products, contents and overflow.

### 6.5 Proof by running every input

All 2^32 inputs of `x/10` by multiplication: 0.68 s on one core. All 65,536 pairs of a `u8` rounding average: 6 microseconds. A compiler that can run machine code while compiling can *prove* facts about small domains by exhaustion: bytes, UTF-8 state machines, `f16`, `bf16`, 8-bit float formats, quantisation tables.

---

## 7. Recommendation

### 7.1 One principle, five outcomes

Every partial operation is an obligation. For each one the compiler reports one outcome:

| Outcome | Machine code | In `prove fn` |
|---|---|---|
| `proved` | none | fine |
| `hoisted` | one test before the loop, or one per 32 elements | error unless the test itself is proved |
| `kept` | test at the operation, or sticky flag at the end of a vector loop | error |
| `refuted` | does not compile, counterexample shown | error |
| `trusted` | none, listed by name in the report | error unless allowed by the lock file |

The rule that makes this sound: **a fact may be used only if it was proved, or if it was tested on the very path that uses it.** A passed test is a fact for everything it dominates, so the second `a[i]` in a block never costs anything.

### 7.2 Contract syntax

Same expression language as the code, same words as Dafny, one clause per line, optional names.

```rush
fn blur_h(src: [f32], mut dst: [f32], w: int, h: int)
    requires shape: w >= 0 && h >= 0 && src.len == w*h && dst.len == src.len
{
    for y in 0..h {
        for x in 1..w-1 {
            let i = y*w + x                       // 0 <= y < h, 1 <= x < w-1
            dst[i] = (src[i-1] + src[i] + src[i+1]) * (1.0/3.0)     // four indices, four proofs, no test, vector loop
        }
    }
}

fn take_rows(table: [f32], rows: int, dim: int, ix: [u32 where it < rows], mut out: [f32])
    requires dim >= 1 && table.len == rows*dim && out.len == ix.len*dim
{
    par for i in 0..ix.len {                      // writes i*dim .. i*dim+dim, disjoint for different i: proved
        out[i*dim ..+ dim].copy(table[ix[i]*dim ..+ dim])
    }
}

prove fn find(xs: [int], key: int) -> int         // `prove`: nothing may stay unknown or tested
    requires sorted: forall i in 0..xs.len, j in i..xs.len: xs[i] <= xs[j]
    ensures  range:  0 <= result <= xs.len
    ensures  left:   forall k in 0..result: xs[k] < key
    ensures  right:  forall k in result..xs.len: xs[k] >= key
{
    mut lo = 0; mut hi = xs.len
    while lo < hi
        invariant forall k in 0..lo: xs[k] < key          // bounds of lo and hi are inferred
        invariant forall k in hi..xs.len: xs[k] >= key
    {
        let m = lo + (hi - lo)/2
        if xs[m] < key { lo = m + 1 } else { hi = m }     // measure hi - lo is guessed from the condition
    }
    lo
}
```

Grammar to add:

```
clause  = ("requires" | "ensures" | "invariant") [name ":"] pred  |  "decreases" expr {"," expr}
pred    = bool expression of the language, chained comparisons a <= b < c,
          "forall" x "in" a..b {"," ...} ":" pred  |  "exists" x "in" a..b ":" pred  |  pred "==>" pred
          old(expr)   result
elem    = "[" T "where" pred over `it` "]"          // also on fields and type names
stmt    = "assert" pred ["by" hint]                 // proved or tested, never believed
hint    = lemma_call  |  cases(expr)  |  exhaust  |  unfold(f)
item    = "prove fn"  |  "total fn"  |  "lemma fn"  |  "ghost let"
```

Rules of meaning, each one closes a hole seen elsewhere:

1. Arithmetic in clauses is exact integers. No stopping at zero, no `x/0 = 0`: division and indexing inside a clause are obligations themselves, checked left to right.
2. A name in a clause means what it means in code. Patterns with constants compare, they never bind silently.
3. `forall` always has a finite range, so every clause can be *run*. Contracts are test oracles from the first day, before any prover exists.
4. `old(x)` of a scalar can be tested at run time; `old` of an array is for proofs. A clause that is neither proved nor testable is reported as `open`, and callers do not get it as a fact.
5. The compiler prints a clause back in normal form on request, so a reviewer sees what the checker saw.
6. Functions called in clauses must be pure and total. Small ones are unfolded, others are opaque terms with their `ensures`.

Two entry points make tested preconditions free for good callers: the test block of `requires` stands in front of the function's real entry; a caller with a proof branches to the second label.

### 7.3 Where obligations come from

Generate them on the SSA form, from the check operations themselves (`chk.idx`, `chk`, `sadd.t` and so on in the draft of the intermediate form), never from source text. Then the thing that is proved is the thing that would be tested.

| Operation | Obligation |
|---|---|
| `a[i]`, `a[lo..hi]` | `0 <= i < a.len`; `0 <= lo <= hi <= a.len` |
| `x + y`, `x - y`, `x * y` | result within the type; the product is a monomial |
| `x / y`, `x % y` | `y != 0`, and not (`x == MIN && y == -1`) |
| `x << k` | `0 <= k < 64` and the result fits |
| `u8(x)`, `int(f)` | range; for floats an interval |
| call | every `requires` |
| return | every `ensures` |
| loop | `invariant` at entry and after each path, `decreases` |
| write into `[T where P]` | `P(value)` |
| `par for`, kernel | two different iterations never write the same place, and none reads what another writes |

Facts, in the order of price: type ranges (`u8` loads are 0 to 255, `0 <= len <= 2^47`), definitions in SSA (exact, because a trapping operation returns the exact result), conditions of dominating branches, tests already passed, loop ranges, `requires`, `ensures` of callees, element facts, invariants.

### 7.4 The fragment

| Expression | Encoded as |
|---|---|
| `q = x >> k`; `q = x / c` for `x >= 0` | `c*q <= x <= c*q + c-1`; division of a negative number gives a second case |
| `x & (2^k-1)`; `x % c` for `x >= 0` | `r == x - c*q`, `0 <= r < c` |
| `x & y`, `x \| y`, `x ^ y` for `x, y >= 0` | `r <= x, r <= y`; `max(x,y) <= r <= x+y`; `0 <= r <= x+y` |
| `min`, `max`, `abs`, value of an `if` | both bounds, case split only when needed |
| `x +% y` | `x + y - 2^64*k` with `k` in 0..1 for `u64`, in -1..1 for `int` |
| `x * y` | a monomial up to degree 4 |
| `x / y` with variable `y > 0` | `y*q <= x < y*q + y` |
| `align_up(x, a)` | `x <= r < x + a`, `r == a*k`; a built-in with these facts |
| `f(args)`, `a[i]` | a term; equal arguments give equal terms |

Outside on purpose: general bit vectors, floating-point rounding, quantifiers without a range, heap shapes. They go to `exhaust`, to lemmas or stay tested.

Order of layers, cheapest first:

1. constants, type ranges, the same test already passed;
2. difference bounds `x - y <= c` along dominators (the ABCD method; it removed 45% of dynamic checks in Java in 2000 with under 10 steps per check [P]);
3. Fourier-Motzkin with gcd rounding;
4. products of a derived fact with a hypothesis, kept only if every monomial divides one that occurs in the goal;
5. case splits on an integer gap or on `!=`, depth at most 8;
6. equality of terms, reads after writes, `forall` at the index terms that occur in the goal.

Layer 6 follows the array property fragment (Bradley, Manna, Sipma 2006), which is decidable: guards compare indices with `<=` and `=`, a bound index appears only directly inside a read, and it is enough to instantiate at the index terms present [P]. Nested reads such as `a[ix[i]]` under `forall` fall outside it; the element facts of 7.2 cover the common case.

**Why not something else.** Omega test: its extra shadows were not needed by DML, and Lean's `omega` works without them [P]. Simplex: same certificates, better on large systems, more code; switch when a real function exceeds the budget. SMT: unstable, large, no certificate small enough.
Refinement types with full inference as in Flux: excellent, but a second type system; element facts plus loop templates give most of it [O].

### 7.5 The procedure

```
prove(facts, goal):
    rows = facts nearest to the goal's atoms (64 atoms, 128 facts), then all; add  -goal - 1 >= 0
    if the goal has products: find the signs of their factors first (0 <= j < w gives w >= 1), then add products (7.4, layer 4),
            three rounds; if that fails, all pairs over the variables of the products
    repeat: take the atom with the fewest new rows (pos*neg - pos - neg); combine each lower with each upper bound;
            divide by the gcd, round the constant down; drop repeated and weaker rows
            a row  c >= 0  with c < 0  ->  proved, write the certificate
    nothing left -> rebuild values backwards, smallest first
            gap between bounds -> split there;  `!=` violated -> split by sign
            values also satisfy the products -> refuted;  otherwise try all values 0..3 (up to 100,000 combinations) -> refuted or unknown
```

Budgets count rows and pairs, never time: 2,000 pairs per goal by default (the hardest sample used 43), 20,000 in `prove fn`. The same input gives the same answer on every machine.

### 7.6 Certificates

```
H i              hypothesis i
C k (w,s)*k d    sum of k earlier rows with positive weights, divided by d, constant rounded down
M a b            product of two rows (both >= 0)
N h a            row a and hypothesis h (p != 0, same p up to sign): p - 1 >= 0
S p              two certificates follow, one with p >= 0, one with -p - 1 >= 0
Q a              row a is a negative constant: done
later:  E a b t  equal arguments, equal terms        I q t   instance of a bounded `forall` at term t, with proofs of the range
```

- The checker recomputes everything in 128-bit integers and **rejects on overflow**, unknown byte, bad index or trailing data. A rejected certificate means the test stays.
- With `E` and `I` expect 200 to 250 lines [O]. Add a square rule (`p*p >= 0`) only when a real program needs it.
- Store certificates under the hash of the normalised obligation (variables renamed in order of appearance). Equal obligations share one. **Check again on every load**, that costs 25 ms per 100,000. Truss uses the same idea: a 32-byte digest per entry, sorted, strict replay for imported packages [P].
- Precedent: Necula and Lee 1996 had a checker of about five pages of C and validation in 1 to 3 ms [P]; Rocq's `ZChecker` is about 37 lines on top of a polynomial library, and its documentation states that these steps are complete for linear integer arithmetic [P].
- Write a second checker by another hand in another language and run it in CI over the exported file (obligations and certificates). The July bug in Lean is the reason.

What remains trusted: generator of obligations and facts, checker, code generator, contracts of foreign code. The generator is the largest part and gets its own defence, the paranoid build (7.10).

### 7.7 Loops

`for i in a..b` gives `a <= i < b` and termination for free. For other loop variables, candidates:

| Template | Example |
|---|---|
| start value and direction | `v >= v0`, `v <= v0` |
| loop condition weakened by one step | `while i < n`, step 1: `i <= n`; step c: `i <= n + c - 1` |
| loop variables against constants, lengths and parameters | `v >= 0`, `v <= w`, `v < w` |
| pairs | `v <= w`, `v <= w + 1` |
| constant steps | `d*(v - v0) == c*(w - w0)`, also when a step is a parameter (`o == y*w`) |
| three counters | `k == i + j` |
| accumulator | `s <= max(x) * i` |
| parts of `ensures` with a bound replaced by the counter | `forall k in 0..n: P(k)` gives `forall k in 0..i: P(k)` |

Houdini: keep the candidates that hold at entry, then repeatedly remove those that some path breaks, until nothing changes. What remains is inductive by construction, so a wrong guess can never harm soundness. Limits: 64 candidates per loop, inner loops after outer ones. GPUVerify's experience warns that more guesses cost time [P].

Report inferred invariants with the goals they serve. A command may write them into the source. If a goal still fails, name the value whose relation was lost at the loop header, that is what the author must supply. Models write such invariants well when asked for a new one (78%) and badly when asked to repair (16%) [P]: the message should ask for a fresh one and show the facts.

### 7.8 Termination and stack

- `for` ends. `while` gets a measure from its condition: `a < b` gives `b - a`, `n > 0` gives `n`, then pairs in lexicographic order; otherwise `decreases`, otherwise the function has the visible effect `diverges`.
- `lemma`, ghost code, functions in clauses and GPU kernels must end. An endless lemma would prove anything.
- `total fn`: ends, no trap, no `diverges`. The compiler knows every frame size, so for call graphs without recursion it can print the maximum stack and prove that it fits; Rattle cannot exclude a stack overflow [P]. With recursion, `decreases` times frame size gives the bound.

### 7.9 Allocation as a promise

`uses none` needs no arithmetic, it is an effect. Add `uses alloc(bytes <= expr)`: a ghost counter that `alloc` advances, proved with the same engine. This is what the Rattle user in issue 1469 is missing. Report requests in order, not only the final size: growth from 16 to 32 bytes requests 48.

```rush
fn decode_step(m: Model, mut kv: Cache, tok: int, mut logits: [f32])
    uses none                                     // no allocation, no input or output
    requires kv.used < kv.cap && logits.len == m.vocab
```

### 7.10 From proof to machine code

1. The proof pass runs on SSA, after inlining of small functions and before vectorisation. It replaces a test by nothing, by a hoisted test, or leaves it.
2. **Hoisting is the same computation as abduction** (6.3, `project.py`). Eliminate everything that changes in the loop from "facts and not goal"; what remains, negated, is the test for the loop header. The elimination is sound for this use: it may ask for too much, never for too little. If the test fails at run time, run the original loop, so the position of the trap stays right.
3. Data-dependent indices: maximum of 32 indices, one comparison, then loads without tests (0.164 against 0.258 ns [M]).
4. Overflow in vector loops: with a proof, plain instructions. Without one, the cumulative saturation flag of ARM (`sqadd`, `FPSR.QC`), described in the speed report (`w-speed.md`, 3.7), costs about 10%. `sdot` has no such flag, so for `i8` kernels only the proof helps:

```asm
// requires a.len == b.len && a.len <= 131071  ->  |sum| <= 131071 * 16384 < 2^31, in any order, in every lane
1:  ldp   q16, q17, [x0], #32
    ldp   q18, q19, [x1], #32
    sdot  v0.4s, v16.16b, v18.16b
    sdot  v1.4s, v17.16b, v19.16b
    subs  x2, x2, #32
    b.ne  1b
```

5. Each removed test leaves a line in a side table: site, hash of the obligation, certificate. `explain` answers "why is there no test here" from it. After this pass nothing in the back end knows about proofs (lesson of Cranelift).
6. **Paranoid build**: all proved tests are compiled in, with a different trap that says "proved, but failed at run time". Run the whole test suite, the fuzzer and the examples this way in CI. One hit is a compiler bug. This is the cheapest guard of the trusted generator, and Rattle has nothing like it.
7. An unproved build is the same as a proved one with more tests. There is no switch that drops both.
8. Other passes ask the same engine: do two views overlap, is an offset a multiple of 16, is the trip count a multiple of 8 (no tail loop), does an index fit into 32 bits (cheaper on Metal and CUDA), is a divisor positive.

### 7.11 Facts outside the fragment

```rush
lemma fn product_grows(a: int, b: int, k: int)            // body is a proof, no code is produced
    requires 0 <= a <= b && k >= 0
    ensures a*k <= b*k
{ }                                                       // the engine finds it: (b-a)*k >= 0

lemma fn sum_bound(xs: [int where 0 <= it <= m], m: int)
    ensures sum(xs) <= m * xs.len
    decreases xs.len
{ if xs.len > 0 { sum_bound(xs[1..], m) } }               // induction is a recursive call

assert swar_average(a, b) == (a + b + 1)/2 by exhaust     // all 65,536 pairs, 6 microseconds
assert i*w + j < n by product_grows(i + 1, h, w)          // names the lemma, the engine finds the rest
```

- `exhaust` runs a pure function on every input when the domain has at most 2^24 values (2^32 on request, 0.7 s). It trusts the compiler, which is trusted anyway.
- A lemma is a function: ordinary syntax, ordinary recursion, `decreases` required, results usable only through its `ensures`. No tactics, no second language.
- Ghost values may be read by clauses and lemmas only; the type checker refuses any flow into code. Erasure is then a deletion, not an optimisation.
- For research, export an open goal as SMT-LIB or Lean text. An answer from outside counts only as a certificate or as a lemma that our checker accepts.

### 7.12 What an agent receives

One call `check` returns all of it, because models solve most tasks in the first round when the first answer is complete. The facts, the counterexample, the missing fact and the effort below come from a real run of the prototype (6.3, stencil); the layout is the proposal:

```json
{
  "goal": "blur/in_bounds:src[i-w]", "at": "img.r:14:31", "status": "refuted",
  "want": ["0 <= i - w", "i - w < src.len"], "fails": 0,
  "counterexample": {"inputs": {"w": 1, "h": 1, "src.len": 1}, "state": {"y": 0, "x": 0, "i": 0}, "replayed": true, "trap": "index -1, length 1"},
  "facts": [
    {"id": "loop.y", "fact": "0 <= y < h", "from": "img.r:11"},
    {"id": "loop.x", "fact": "0 <= x < w", "from": "img.r:12"},
    {"id": "def.i",  "fact": "i == y*w + x", "from": "img.r:13"},
    {"id": "req.shape", "fact": "src.len == w*h", "from": "img.r:9"}],
  "missing": [{"fact": "y >= 1", "edits": [{"at": "img.r:11:14", "replace": "0..h", "with": "1..h"}], "then": "proved"}],
  "without_fix": "refuted goals do not compile",
  "effort": {"prover_calls": 190, "us": 2274}
}
```

| Status | Meaning | Payload |
|---|---|---|
| `refuted` | concrete values reach the failure; replayed in the interpreter | inputs, state, trap text, missing facts |
| `unknown` | no proof, no counterexample | values with a mark `may be spurious`, facts used, facts not reached, missing facts, relation lost at which loop |
| `outside` | a term the engine does not read | the term, the reason, which hint would cover it (`exhaust`, a lemma) |
| `budget` | step limit | steps used, the largest facts, advice to split the function |

Functions of the code-mode API (all side-effect free except `apply`):

```
check(target, detail)            all goals with status, inferred invariants, tests left per loop, time
goal(id)                         full facts, callee contracts, derivation in words
try(id, facts, hints, edits)     would it follow? nothing is written; microseconds, so an agent may try hundreds
missing(id)                      the search and the projection of 6.3
mutate(fn, n)                    contract strength, see 7.13
contract_diff(base)              stronger, weaker, unrelated; decided by the same engine
audit(target)                    every trusted item, every open clause, every dropped test, hash of the whole list
apply(edits)
```

Two modes of text: one line for people, everything for models. Codes and field names are a stable interface; the sentence is generated from the fields.

### 7.13 Contracts must be tested too

1. **Contradiction**: the engine looks for values that satisfy `requires`. Values found are shown as an example call; a proof of the contrary is an error. The same at the head of every branch: "nothing can reach line 20" is a warning.
2. **Emptiness**: an `ensures` that mentions neither `result` nor changed data, or that already follows from `requires`, is a warning.
3. **Mutation**: change the body in six to ten small ways (`<` to `<=`, `+1` dropped, a write removed, a constant returned). Each variant must break a clause or a test. Survivors are shown: "returns 0 always, and every clause still holds".
4. **Examples bind contracts**: `example find([1,3,5], 4) == 2` must satisfy `ensures`, and small changes of the result must violate it.
5. **Lock**: `requires`, `ensures`, `trusted` items and tests have hashes in `contracts.lock`. A session with the role `prove` may change bodies, invariants and lemmas only; a wider change needs a person. The difference is reported as weaker, stronger or unrelated.
6. The same comparison serves versions of packages: weaker `ensures` or stronger `requires` in a public function is a breaking change.

### 7.14 No quiet exits

- No `assume` in ordinary code, no `admit`, no `axiom`. `assert P by todo` compiles to a test and is counted.
- `trusted(kind, "reason") fn ...` for foreign functions, assembly and hardware: kinds `ffi`, `asm`, `device`, `compiler-gap`. Its contract is tested on every call in debug and paranoid builds.
- A result carries its assumptions: `proved, trusting 3 items: memcpy, metal.dispatch, sdot_kernel`.
- Unsupported constructs are never silently skipped (MoonBit's unbounded integers are the example to avoid).
- Certificates from the cache are checked again, files that changed during the build invalidate the result.

### 7.15 Parallel loops and kernels

- Prove disjointness for two iterations `t < u` with separate copies of all local values. If it cannot be proved, **refuse**: a race has no cheap run-time test. Offer the ways out: `writes out[t*k ..+ k]` as an explicit claim, `out.chunks(k)`, a reduction, or `scatter` which tests that indices are distinct.
- The same for reads against writes, for `workgroup` memory between barriers, and for alignment of vector loads (`4` divides the offset).
- One proof serves CPU, Metal and CUDA, because it is about the common intermediate form. Overflow of 32-bit indices in kernels is an ordinary obligation: `h*w <= 2^32` gives `y*w + x < 2^32` [M].
- Not covered: forward progress, weak memory, atomics beyond commutative updates.

### 7.16 Floating point

Say little and say it truthfully. Rounding is monotone, so intervals computed with the machine's own operations are valid bounds: `clamp(x, 0, 1) * 255` lies in 0 to 255, the conversion to `u8` needs no test, and NaN cannot pass if `clamp` is built from minNum and maxNum, as in the draft. Division by a quantity bounded away from zero, `sqrt` of a non-negative interval and "no NaN if the inputs are finite and small" come from the same intervals. Error bounds against real numbers are out of scope (Rattle's rounding proofs are 35 times the code).

### 7.17 Order of work

| Step | Content | Size [O] | Done when |
|---|---|---|---|
| 0 | outcomes per obligation, facts from dominators, layers 1 and 2, report, clauses executed as tests, paranoid build | 700 to 900 lines | every test in the output has an outcome; paranoid suite is clean |
| 1 | Fourier-Motzkin, products, splits, certificates, checker, hoisting, missing facts | 900 lines (prototype: 313) | the 47 obligations of `obl.txt` as expected; random tests of 6.1; gather, histogram and flat matrix product no slower than Rust with `get_unchecked` |
| 2 | contracts with two entries, templates, `prove fn`, `total fn`, mutation, lock, difference | 1,200 lines | the 16 loops without annotation, the 5 bugs refused |
| 3 | element facts, `forall`, equality of terms, reads after writes, disjointness | 800 lines | `find` of 7.2 proved in full (its goals already pass the prototype once instantiated by hand [M]); tile loops proved |
| 4 | lemmas, ghost values, `exhaust`, allocation bounds, second checker | 600 lines | model file parser and page allocator proved |

First customers in the libraries: parsers of model files and images (`count*size` against the remaining bytes, proved in 13 microseconds [M]), the page allocator of the attention cache, ring buffers, tile loops, the BVH stack bound, `i8` and `i4` kernels.

Limits to hold: 5 microseconds per ordinary obligation, 2 ms per function, 5% of compile time, no answer that depends on time or on the order of files.

### 7.18 What this would have caught in version 1

The review of the present library (`v1-numeric-library.md`, 2.3 and 2.4) lists 13 defects of correctness and security. My classification [O], one defect counts twice:

| Found by | Defects | Examples |
|---|---|---|
| arithmetic proofs or kept tests | 3 | writes to `v[3]` of an empty vector dropped in silence, reads out of range that give 0, shared counters without synchronisation |
| contracts executed as tests | 5 | JSON numbers that do not survive a round trip, printing that loses digits, `\uXXXX` decoding, solver rejecting `1e-20 * I`, biased random range |
| types (`T?`, results that must be used) | 2 | "missing" equal to a stored zero, ignored failure of the entropy source |
| neither | 4 | raw string literals, name collision, misleading ownership message, hash flooding |

So clauses that *run* are worth more on the first day than clauses that are proved. Step 0 above is ordered accordingly, and `ensures parse(write(x)) == x` is the kind of contract to ask agents for.

### 7.19 Risks

| Risk | Answer |
|---|---|
| Bug in the generator of facts (stale value of memory, wrong dominator) | facts only about SSA values, memory facts carry a version, paranoid build, deletion test: removing a needed fact must break the proof |
| Fourier-Motzkin explodes | relevance, order by fewest rows, budget; simplex behind the same certificate later |
| Agents spend tokens on proofs nobody needs | proofs are optional, a kept test is a good answer, the report says what a proof would save |
| False confidence | the report always lists contracts, trusted items and open clauses, section 7.13 |
| Special forms creep in | one rule for `forall`, one for element facts, no new predicates without removing one |

---

## 8. Remarks on the current draft (`design/draft-A.md`, `design/ir.md`, read 2026-12-22)

1. Section 8 of the draft already has the right outcomes (proved, refuted, unknown with the check kept), certificates and `prove fn`. The evidence above supports it.
2. **The example `find` cannot prove its own `ensures`.** With the invariant `0 <= lo <= hi <= xs.len` nothing is known about the elements left of `lo` and right of `hi`. It needs the two content invariants of 7.2. The bounds invariant and `decreases`, on the other hand, can be inferred and need not be written.
3. `assume` is an ordinary keyword there. Restrict it to `trusted` items.
4. `sorted(xs)` in a clause: define predicates as pure functions with `forall` bodies, and unfold them.
5. Arithmetic on small types is done in `int`: keep it. Most additions then follow from type ranges alone, only products and accumulators need work.
6. `Tensor<f32, [m, n]>`: export `m, n >= 0` and `len == m*n` as facts. Then the product rule is needed on the first day of tensors.
7. `par for`: an unproved race must be an error, not an unknown that stays tested (7.15).
8. "A task boundary can catch a trap": everything that was lent `mut` to that task may be half written, so its type invariants and contracts no longer hold. The boundary has to drop or reset it, otherwise a proved fact becomes false.
9. `chk.idx`, `chk` and the `.t` operations are the right places for obligations. Give each check a stable name derived from the source (function, kind, expression), not only a number, so that caches and agents survive edits.
10. `prop` tests can use contracts as oracles without extra code; let `check` run a failed or unknown goal through the fuzzer for a few milliseconds before it answers.

---

## 9. Not confirmed

- That the owner meant Rattle: inferred. No other candidate fits.
- Rattle's speed figures come from its authors or from single users; it runs on x86-64 Linux only and was not run here. "10x faster debug builds" and "under 100 ms" are aims.
- Issue 281 and the other issues are users' reports without an answer from the maintainers.
- Creators' names of Rattle: press and forum, not the repository.
- Truss: "order of magnitude" for replay is the author's phrase without a table. I read its documentation, not its code, and did not run it.
- Sweat: known from the catalogue page only. Its author is unclear there.
- Percentages of automatically discharged checks in SPARK were not found.
- Move Prover's and Lean's release details were read through a summarising fetch.
- LLVM's compile-time figures are from February 2023.
- My loop and hint experiments use hand-translated loops that I chose. They show that the method works, not how often it will. The checker tests cover small numbers of variables.
- Timings were taken while other jobs ran on the machine; ratios are steadier than absolute values.
- The step sizes in 7.17 are estimates.

---

## 10. Sources

**Rattle and its circle.** github.com/anthropics/rattle (2026-12-17; docs `rattle/docs/GUIDE.md`, `REFERENCE.md`, `THREAT_MODEL.md`, `THREAT_MODEL_DETAILS.md`, `antt/docs/elaborator/messages-as-data.md`, `skills/rattle/`) ·
issues 5, 24, 62, 112, 113, 281, 355, 1469 there (2026-12-18 to 22) · the-decoder.com/anthropic-built-rattle-a-rust-inspired-language-that-formally-verifies-code-down-to-machine-level (2026-12-19) · felloai.com/anthropic-rattle · news.ycombinator.com/item?id=50953345 ·
modulovalue.com/blog/bugs-in-a-verified-parser (2026-12-19) · vanja.io/anthropic-rattle (after 2026-12-18) · tech.naja.io/blog/rattle-anthropic-verified-programming-language.html · github.com/openrattleorg/rattle (pull request 998, 2026-12-21) ·
anthropic.com/research/formal-verification (2026-10-22) · github.com/graydon/millipede (2026-11-16) · arxiv.org/abs/2605.01660 · github.com/iand675/cinch · agentlanguages.dev (2026-12-21).

**Truss, Vera, Sweat.** github.com/finiteloop/truss (commits 2026-11-29 to 2026-12-04; `docs/compiler/proof-checker.md`, `docs/language/09`, `10`, `13`, `docs/compiler/packages-and-evidence.md`) · github.com/aallan/vera (0.2.x, December 2026) · agentlanguages.dev/languages/sweat (2026-12-21), github.com/taserob/sweat-lang.

**Provers.** lean-lang.org/doc/reference/latest/releases/v4.35.0 (2026-10-12), v4.36.0 (2026-11-16), v4.37.0 (2026-12) · lean-lang.org/doc/reference/latest/The--grind--tactic/Linear-Integer-Arithmetic · github.com/leanprover/lean4, `src/Lean/Elab/Tactic/Omega.lean` ·
leodemoura.github.io/blog/2026-8-1-postmortem-for-kernel-soundness-bug-14576 · dafny.org/dafny/DafnyRef/DafnyRef · verus-lang.github.io/verus/guide/tcb.html and llmforverusproof.html · dl.acm.org/doi/10.1145/3731569.3764821 (Atmosphere, SOSP 2025) ·
amazon.science/blog/formally-verifying-authorization-decisions-with-verus (2026-12-10) · arxiv.org/abs/2207.04034 (Flux) · arxiv.org/abs/2612.20917 (Centrifuge, 2026-12-13) · arxiv.org/abs/2609.15648 (Aeneas and SymCrypt, 2026-09-14) · arxiv.org/abs/2605.10005 (Move Prover, May 2026) ·
docs.adacore.com/spark2014-docs/html/ug/en/source/how_to_run_gnatprove.html · docs.moonbitlang.com/en/stable/language/verification.html · github.com/google/wuffs (`doc/note/assertions.md`, `facts.md`, `lang/check/axioms.md`) · arxiv.org/abs/2606.17374, 2607.01504 (Kani on `std`) ·
andrew.cmu.edu/user/bparno/papers/mariposa.pdf (FMCAD 2023).

**Procedures and certificates.** cs.cmu.edu/~fp/papers/pldi98dml.pdf (1998) · usenix.org/legacy/publications/library/proceedings/osdi96/full_papers/necula (1996) · github.com/rocq-prover/stdlib, `theories/micromega/ZMicromega.v` and the manual page on micromega ·
llvm-project `llvm/lib/Analysis/ConstraintSystem.cpp`; lists.llvm.org/pipermail/llvm-commits/Week-of-Mon-20230206/1124355.html · theory.stanford.edu/~arbrad/slides/cs156/lec11.pdf (array property fragment) · homes.cs.washington.edu/~bodik/ucb/research/pldi00.html (ABCD) ·
github.com/bytecodealliance/wasmtime/pull/12800 (2026-03-18, closed 2026-03-31) · arxiv.org/abs/1612.01198 (GPUVerify invariants).

**Models and proofs.** arxiv.org/abs/2509.22908 (2025-09-26) · 2605.27485 (2026-05-26) · 2605.08553 (2026-05-08) · 2610.03994 (2026-10-02) · 2611.07194 (2026-11-04) · 2605.03822 (2026-05-05) · 2605.30914 (2026-05-29) · 2612.15466 (2026-12-09) · 2611.05590 (2026-11-03) · 2604.00280 (2026-03-31) ·
2610.17358 (2026-10-12) · 2511.06552 (2025-11-09) · 2601.12845 (2026-01-19) · 2606.01522 (2026-06-01) · risemsr.github.io/blog/2026-03-06-autoclrs.

**GPU.** mtzguido.github.io/pubs/kuiper-pldi26.pdf and kuiperbench.pdf (June 2026) · arxiv.org/abs/2611.18754 (KernelArmor, v2 2026-12-15) · arxiv.org/abs/2610.05683 (RESOLVE, 2026-10-05).

**Cost of checks.** security.googleblog.com/2024/11/retrofitting-spatial-safety-to-hundreds.html · arxiv.org/abs/2611.33490 (2026-11-24) · github.com/JacoboPacheco/third-of-a-percent.
