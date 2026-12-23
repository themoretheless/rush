# Derivatives: how `nn.value_and_grad` works

Spec 11.5 promises `nn.value_and_grad(f, at) -> (f32, X)` for any `f: fn(X) -> f32` whose work on `at` uses operators and functions of whole
tensors, the functions of `nn`, loops over lists and ranges, and functions that keep to the same rule.

## 1. The tape: `std/nn.rush`

- `Tape { values, grads, steps, ints, leaves }`: the numbers of all steps one behind the other, one `Step { op, at, len, a, b, c }` for each step that a parameter
  reaches, the integers that embedding and cross_entropy need, `(at, len)` of every parameter. `Var<s> { at, needs, shape }` is a tensor on it.
- Twins: `@twin("nn.rms_norm") fn rms_norm_r(mut t: Tape, x: Var<s>, …)`. Each computes with the plain kernel on `t.get(x)`, a view of the tape, and appends the
  result. `Tape.back` has the rule of every step; `backward` runs them from the last to the first.
- The value is that of `f(at)`, with one difference: `a * b + c` on whole tensors rounds once in `f`, and twice when it is recorded, because `a * b` is a step.

## 2. The compiler: `compiler/record.r`

When a program is checked without a mistake and calls `value_and_grad`, `grad` or `check_grad`, one more round of the front end writes recorded copies. They
are text, made from the text and the types of the author, at the end of the files; then everything is checked again. Nothing behind the checker knows about it.

| in the program | in the copy |
| --- | --- |
| `nn.value_and_grad(\|n\| loss(n, x), net)` | `record.value_and_grad(\|rec_t, n: Net_recorded_5\| loss_recorded_7(rec_t, n, rec_t.lift(x)), net, enter: \|rec_t, v\| enter_recorded_0(rec_t, v, true))` |
| `struct Net { w: Tensor<f32, [_, _]>, name: str }` | `struct Net_recorded_5 { w: record.Rec<[_, _]>, name: str }`, and `enter_recorded_0`, which makes one from a `Net`: every tensor becomes a leaf, in the order of the fields |
| `fn loss(n: Net, …) -> f32` | `fn loss_recorded_7(rec_t: record.Recorder, n: Net_recorded_5, …) -> record.Rec<[1]>` |
| `n.forward(x)` | `forward_recorded_9(rec_t, n, x)` |
| `nn.rms_norm(x)` | `record.rms_norm(x)` |
| `x[2..5]`, `total += l` | `x.part(2, 5)`, `total = total + (l)` |
| a tensor that depends on nothing recorded | `rec_t.lift(…)`: a constant of the tape |
| a number that depends on nothing, where a recorded one is wanted | `rec_t.number(…)` |

`std/record.rush` has what the copies compute with: `Rec<s>`, a tensor that knows its tape, with operators, functions and the kernels of `nn` under their names.

An expression is *touched* when a variable that holds something recorded stands in it, and *recorded* when it is touched and its type is `f32` or holds tensors of `f32`.
A tensor inside of a copy is always a `Rec`; an `f32` variable is one when something recorded is assigned to it. A function of the program gets one copy for each set of `f32`
parameters that are recorded. Refused with E0350, at the expression of the author: comparisons, index notation, single elements, texts of recorded values, `mut` parameters with tensors,
functions of the library without a twin, a recorded number times a tensor, structures with parameters, functions that do not stand in the call themselves. `[2]`: the first of these.

`rush fix` does not write the copies. The reference model does the same without copies: `record`, `to_twin`, `recorded_op` in `tests/lang/tools/model/tens.py`.

## 3. What is checked

- `tests/std/llm/grad.py`: value and derivative of `sum(w * f(x))` for every twin and a chain of several, against central differences of the same functions
  in Python with f64 (worst distance 1.1e-7 of the largest derivative); a wrong rule fails it.
- `tests/std/llm/train.py`: optimisers bit for bit, `check_grad` of a small net, and a loss that falls.
- `tests/std/llm/record.py`: programs with structures, methods, lists, options, tuples, branches, parts, numbers that add up, and those that have to be refused.
