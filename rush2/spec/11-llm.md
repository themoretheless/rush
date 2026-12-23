# 11. Language models

Declarations: `api/5-llm.rush`. A model from a file and a hosted one are used in the same way. Everything that comes from a file or the network is checked before memory is taken; running a model needs no allocation after `load`.

```rush
let model = llm.load(gguf.decode(fs.mmap("model.gguf")?)?)?
mut chat = llm.chat(model.session(), system: "You answer briefly.", tools: [tool(read_file), tool(mcp.github.list_issues)])
chat.send("What is a fillet?", on: |e| if let Text(t) = e { print(t, end: "") })?
let invoice = chat.ask<Invoice>(f"Copy the data of this invoice:\n{scan}")?            // a value of the type
```

## 11.1 Model files: `weights gguf safetensors`

- `Weights` is a view of the bytes of the file: `w.get(name) -> Weight?`, `w.tensors()`, `w.metadata("general.architecture")`. A `Weight` has name, kind, shape and its bytes where they lie. The whole mapping is one block for the GPU.
- Products read every kind of 6.4 where it lies, so `load` copies nothing. `llm.plan(w, repack: true)` `[2]` makes panels of 64 rows in own memory, which is faster; they hold every scale and minimum of the file, so no bit of a product changes. A kind that 6.4 does not know is an `Err` with the name of the tensor.
- `Weight.matvec` chooses the kernel at run time; `w.view<q4_k, [_, _]>()?` gives the tensor with its type, `Err` when the kind or the shape differs; `to_tensor()` a copy as `f32`.
- Checks (contracts, meant to be proved): each count against the bytes that remain, product of dimensions without overflow, ranges inside of the file and, for safetensors, not overlapping, names once, depth of nested arrays, length of texts. A damaged file is an `Err` with the offset.
- Made by hand: `mut out = Weights()`, `out.add(t.name, x.quantize<q8_0>())`, `gguf.encode(out)`. `safetensors.encode(net)` writes every tensor inside of a value under its path (`blocks.3.q`), `load_into` is the way back.

## 11.2 Tokens: `token`

- `encode` never gives a special token, whatever the text contains. They come only from `apply_chat_template(messages, tools)`, which runs the template of the file: a small interpreter for the subset of Jinja that these templates use, with limits on steps and output; an unknown construct is an `Err` that names it.
- Splitting is done by hand-written scanners for the known patterns; merging uses a table with a heap for long words, never quadratic. `decoder()` holds back a character that is not complete.

## 11.3 Models and sessions: `llm`

- `llm.plan(w, context: 32_768, memory: 8 * GIB)?` says before loading what is mapped and what is taken, printed with units; when it does not fit, the `Err` says what would.
- A model is a list of blocks read from the metadata of the file; a new family is a new table entry, not new code. First implementation: attention (grouped heads, `rope`, sliding windows) with a gated network of layers or a mixture of experts (half of the models of 2026 have one); state-space and short convolution blocks `[2]`.
- `feed(ids)` gives the numbers for the next token, `Err(kind: TooBig)` when the context is full. `next(sampler)` chooses one and feeds it; `None` is the end of the answer.
- `checkpoint()` and `rollback(c)` instead of a "truncate", because recurrent state cannot be cut. `fork()` `[2]` shares the pages of the cache until they change. The cache holds `f16`; quantised caches only on request.
- The numbers of a session do not depend on other sessions, on the number of threads or on the machine (6.4).
- `llm.benchmark(model)` `[2]` prints speed together with the limit that the memory sets, and names the reason when its share is below 60 percent.

**Sampler.** `temperature top_k top_p min_p` are `None`: what the file recommends, otherwise greedy; for a hosted model `None` means that the field is not sent. Random numbers depend only on seed, session and position, so a run can be repeated.

**Grammars.** `Grammar.of<Plan>()` is made from a type while compiling: the model can only produce text that `json.parse<Plan>` accepts. `Grammar.from_schema(json)`, `Grammar.one_of([…])`. The sampled token is tested first; a full mask is computed only after a refusal.

## 11.4 Conversations

- A speaker is a session of a local model, `llm.remote(Messages, model: name, key: env.secret("API_KEY")?)`, or a structure of a test: `trait Speaker`.
- `chat.send(text, on: |e| …) -> Reply ! Error` asks, runs the tools the model wants, gives all results of the turn back in one message (a tool that fails or traps answers with `failed: true`), and asks again until the model ends or a limit is reached. `chat.ask<T>(text)` gives the answer as a value: by a grammar for a file, by a schema for a hosted model.
- Messages are only appended; parts that only the hosted model understands go back unchanged. A tool runs only after the model has stopped for tools and its arguments passed the typed reader. Unknown events are ignored, retries happen only before the first event.
- **Tools.** `tool(f)` makes a `Tool` from any function: name, first line of the documentation, schema of the parameters and reader come from its declaration (`Args<F>`, 7.1). Its effect is visible at this place, so the rights of 5.1 hold: a program needs the rights of every function that it hands to a model.
- `Secret` cannot be printed. A recorded stream is the test double of a hosted model.

## 11.5 Training: `nn`

- Kernels are plain functions of tensors with a plain definition in Rush that the tests compare with; they run on NEON and SME together and, inside of `par(gpu)`, on the GPU.
- `nn.value_and_grad(f, at) -> (f32, X)` calls `f(at)` and gives its value and its derivative in the form of `at`, which is any value made of `f32` tensors. `f` may use operators and functions of whole tensors, the functions of `nn`, loops over lists and ranges, and functions that keep to the same rule; index notation and single elements `[2]`.
  Anything else that depends on `at` is an error that names the expression. `nn.grad` gives the derivative alone, `nn.check_grad` compares with differences.
- There is no graph to build: the model is a structure, its forward pass an ordinary function, a step is `let (loss, mut g) = nn.value_and_grad(…)`, `nn.clip_grad_norm(mut g, 1)`, `opt.step(mut net, g)`. The memory of a step is given back at its end.
- The test of the whole chain needs no download: train a small byte-level model on generated arithmetic in seconds, write GGUF, quantise, load, generate with a grammar, compare (`tests/programs/3b-train.rush`).

## 11.6 `eval` `[2]` and speed

`perplexity`, `kl_divergence` (mean over the positions), `agreement` (share of greedy steps that are equal).
Matrix products use both matrix units and the performance cores at the same time, with tiles handed out by measured rate; on the GPU a layer has at most four launches, and two launches are in flight.
