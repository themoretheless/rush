# Rush: the large parts of the library

The second page behind `rush://card`. Read the section you need; every other name: `search`. No imports; types need no module (`Vec3`, `Material`), functions do (`geo.box`, `http.get`). Options have names: `cell: 0.5 * MM`.

## 3D

Metres, +Y up, angles in radians (`radians(30)`), vectors hold `f32`, `MM` is 0.001. Bodies are centred at the origin with their axis along Y. An `Sdf` is a solid: unite and subtract these. A `Mesh` has triangles: `geo.box sphere cylinder plane extrude`, or a solid with `to_mesh`.

```rush
fn stand() -> Mesh ! Error {
    let hole = sdf.cylinder(6 * MM, 20 * MM).rotate_x(radians(90)).translate(Vec3(0, 14, -10) * MM)
    let base = sdf.plate(Vec3(80, 8, 60) * MM, round: 5 * MM)                          // round corners; sdf.box(size, round: r) rounds all edges
    let back = sdf.box(Vec3(80, 60, 6) * MM, round: 1 * MM).rotate_x(radians(-15)).translate(Vec3(0, 30, -14) * MM)
    base.union(back, fillet: 3 * MM).subtract(hole).to_mesh(cell: 0.5 * MM)
}
let part = stand()?
for f in inspect.printable(part) { print(f"{f.text}: {f.fix}") }                       // closed, one body, walls, flat bottom
mut s = Scene.from_mesh(part, Material(color: Color(0.8, 0.3, 0.1), roughness: 0.4))   // also metallic, emissive
s.add("ball", geo.sphere(0.02), Material(transmission: 1, roughness: 0, ior: 1.5), at: Vec3(0.1, 0.02, 0))       // glass
s.add_light(Light.sun(Vec3(-1, -2, -1)))                                               // power 1: a white surface is just white
s.camera = Camera(at: Vec3(0.2, 0.15, 0.3), target: Vec3(0, 0.02, 0), fov: radians(40))
for f in inspect.check(s) { print(f"{f.text}: {f.fix}") }                              // light, gaps, faces
let img = render.raster(s, 1280, 720)                                                  // img[y, x] is an Rgba8. An image as the value of a cell is shown to you: inspect.sheet(s), six views
fs.write_bytes("out/stand.png", png.encode(img))?
fs.write_bytes("out/stand.stl", stl.encode(part))?                                     // glb.encode(s) for a whole scene
```

## Language models

A model from a file and a hosted one are used in the same way.

```rush
struct Invoice { number: str, total: f64 }
/// The weather in a city, now
fn weather(city: str) -> String { f"rain in {city}" }

let model = llm.open("model.gguf", context: 2048)?
mut chat = model.chat(system: "You answer briefly.", tools: [tool(weather)])
// hosted: llm.chat(llm.remote(Messages, model: name, key: env.secret("API_KEY")?), …)
chat.send("Is it raining in Paris?", on: |e| if let Text(t) = e { print(t, end: "") })?          // runs the tools by itself
let invoice = chat.ask<Invoice>("Copy the data: invoice 17, total 120.50 EUR")?                  // a value of the type
print(f"{invoice.number}: {invoice.total:.2}")
```

Train a small decoder from text and continue a prompt without a chat template. Grant `fs.write:tiny.gguf` to save it.

```rush
let text = "abcabcabcabc"
let tok = token.Tokenizer.train(text, vocabulary: 256)
mut net = transformer.new(tok, dim: 32, heads: 2, layers: 1, seed: 7)?
print(net.fit(tok.encode(text), steps: 40)?)
net.save("tiny.gguf")?
let model = llm.load(net.weights())?
print(model.complete("a", max_tokens: 8, sampler: Sampler(temperature: 0))?.text)
```

For held-out text, `net.evaluate(net.encode(text))?` returns `loss`, `perplexity` and `tokens`.
To keep training, `net.checkpoint("run.ckpt")?` saves the optimizer and random generator too.
Reopen with `mut net = transformer.resume("run.ckpt")?` and pass the same corpus and window size to `fit`.

Fine-tune a decoder in a local GGUF. Only the answer contributes to the loss.

```rush
mut job = finetune.open("base.gguf", finetune.Config(method: QLoRA, rank: 4, alpha: 8))?
let samples = [job.example("The capital of France is", " Paris.")?]
print(job.fit_examples(samples, steps: 3)?)
job.save_adapter("city.adapter.gguf")?
job.checkpoint("city.ckpt")?
let model = finetune.attach("base.gguf", "city.adapter.gguf")?
```

`LoRA` keeps the base representation. `QLoRA` uses four-bit projections. `Full` trains the selected weights directly.
`encoder.load` trains embeddings on pairs. `finetune.custom` trains named tensors in your own graph.
Inspect a graph with `gguf.detect(w)?`. Match `finetune.auto(w, config)?` on `DecoderJob(job)`, `EncoderJob(job)` or `DenseJob(job)`. For one named projection use `gguf.linear<i, o>(w, name)?` or `gguf.qlora<i, o, rank>(w, name, mut rng)?`.
Use `distributed.from_env()` and `job.fit_examples_distributed(mut group, samples, steps: n)?` on each rank with at least one example per rank.
See [training from existing weights](11-llm.md#117-training-from-existing-weights) and [the examples](../examples/llm/).

## HTTP

A status from 400 on is an `Err`; with `check: false` it is an answer. A body is `[u8]`; a text fits, `r.text()?` reads it, `r.json<T>()?` reads a value. `http.get put patch post delete`.

```rush
struct Note { id: int = 0, text: str }

fn handle(r: Request) -> Response ! Error {
    match (r.method, r.path_segments()) {
        (Get, ["notes", id]) => http.json(Note(id: int.parse(id)?, text: "tea"))
        (Post, ["notes"]) => http.json(r.json<Note>()?, status: 201)                   // a body that does not fit answers 400
        _ => http.text("not found", status: 404)
    }
}
let server = http.start("127.0.0.1:8080", handle)?                                     // beside the program; http.serve(…)? waits for an interrupt
let base = "http://127.0.0.1:8080"
print(http.get(f"{base}/notes/7")?.json<Note>()?.text)
print(http.post(f"{base}/notes", json.stringify(Note(text: "milk")))?.status)
print(http.get(f"{base}/nothing", check: false)?.status)
server.stop()
```

## SQL

SQLite. An f-string binds its values, so no text of a user becomes SQL; a `str` that was computed is an error.

```rush
struct Row { id: int, name: str }

let db = sql.open("people.db")?                                                        // ":memory:" for tests
db.execute("create table if not exists people (id integer primary key, name text not null)")?
let name = "Ada"
let made = db.query_one<Row>(f"insert into people (name) values ({name}) returning id, name")?
let rows = db.query<Row>(f"select id, name from people where name = {name} order by id")?
for r in rows { print(f"{r.id} {r.name}") }
print(f"{made is Some(_)} {db.query_one<int>("select count(*) from people")? ?? 0}")
```

## Command line, files, programs

A field without default is a position, one with a default an option `--name`, a `bool` a switch, `///` above a field its help text.

```rush
struct Args {
    /// Folder to look through
    folder: str
    ext: str = ".txt"
    verbose: bool = false
}
let args = cli.parse<Args>()
mut total = 0
for e in fs.walk(args.folder)? {                                                       // e.path, e.name, e.size; files only, sorted
    if e.name.ends_with(args.ext) { total += e.size }
    if args.verbose { print(f"{e.path} {crypto.sha256(fs.read_bytes(e.path)?).to_hex()}") }
}
print(f"{total} bytes, branch {proc.run("git", ["branch", "--show-current"])?.stdout.trim()}")
fs.write_text("out/total.json", json.stringify({"bytes": total}))?                     // missing folders are made
```

## Tensors and training

`nn.Layer<input, output>` is a callable trait with tensor shapes. Use `nn.Projection<8, 16>` for a replaceable projection, `nn.Stack<8>` for stages preserving width, and `a.then(b).then(c)` to change widths. Apply `.residual()` when the result can be added to the input. An implementation supplies `fn call(self, x: …) -> …`. Mark your own callable trait `@differentiable` to record `dyn` calls.

```rush
mut rng = Rng(seed: 42)
mut model = nn.Decoder<4, 8>.init<16>(1, 2, mut rng)
mut ff = nn.SwiGLU<8, 16>.init(mut rng)
ff.up = nn.Linear<8, 16>.init(mut rng).qlora<2>(mut rng)?
mut block = nn.TransformerBlock<8>.init<16>(2, mut rng)
block.feed_forward = ff
model.blocks.push(block)
let ids = [0, 1, 2, 3, 0]
mut opt = nn.AdamW(lr: 0.01)
let (loss, g) = nn.value_and_grad_on(|m| m.loss(ids), model, Auto)?
opt.try_step(mut model, g)?
print(loss)
```

`model.blocks.replace(i, other)` returns the old stage. Reset the optimizer with `opt.reset()` after replacing trained parameters. Use `opt.checkpoint(model, path)?` and `opt.resume(mut model, path)?` to restore weights and moments together.

Use `nn.Stack<8>.init(depth, |i| …)` to build a sequence by index and `try_init` for a fallible factory. Pass the result to `nn.Decoder<4, 8>.from_blocks(blocks, mut rng)` or `nn.Encoder<4, 8>.from_blocks(blocks, context, mut rng)`. `layer.frozen()` fixes its parameters while preserving input gradients. `nn.inspect_parameters(model, |path, shape, values| …)` visits read-only slices. `job.adapter_decoder<vocab, width, hidden, kv>()?` and `job.adapter_encoder<vocab, width, hidden>()?` keep only adapter factors trainable.

To return the updated factors to GGUF, use `job.with_adapters(model)?.save_adapter(path)?`. This checks all selected parts against their original weights. `job.adapter_layer<i, o>(index)?` on a dense model includes its activation and fixed bias.

`use nn.{Mat, Vector}` gives `Mat<rows, cols>` and `Vector<n>` of `f32`. Omitted dimensions default to `_`. A layer is an ordinary structure. With `struct Pair { gate, up: Mat }` write `Pair(up:, gate:)` and `let { gate, up } = pair`. Define `fn call(self, x: Mat) -> Mat` in an `impl` to use `layer(x)`. For a scalar-valued layer `nn.grad(layer, x)` differentiates the input, `nn.grad(|l| l(x), layer)` the weights. See `examples/llm/blocks.rush`.

`Tensor<f32, [n, d]>` in a signature: n and d are numbers in the body; `_` is any size, `t.shape[0]`. No broadcasting except of numbers.

```rush
struct Net { w: Tensor<f32, [_, _]>, out: Tensor<f32, [_, _]> }
fn forward(net: Net, x: Tensor<f32, [_, _]>) -> Tensor<f32, [_, _]> { x.matmul(net.w).silu().matmul(net.out) }

mut rng = Rng(seed: 1)
let x = Tensor<f32, [_, _]>.randn([64, 2], mut rng)
let labels = (0..64).map(|i| if x[i, 0] * x[i, 1] > 0.0 { 1 } else { 0 }).collect()
mut net = Net(w: Tensor<f32, [_, _]>.randn([2, 16], mut rng, scale: 0.5), out: Tensor<f32, [_, _]>.randn([16, 2], mut rng, scale: 0.5))
mut opt = nn.AdamW<Net>(lr: 0.01)
for step in 0..200 {
    let (loss, g) = nn.value_and_grad(|n| nn.cross_entropy(forward(n, x), labels), net)
    opt.step(mut net, g)
    if step % 50 == 0 { print(f"{step} {loss:.3}") }
}
let y = forward(net, x)
let p[i, j] = softmax[j](y[i, j])                                                      // index notation; let c[i, j] = sum[k](a[i, k] * b[k, j])
print(p[0, 0])
```
