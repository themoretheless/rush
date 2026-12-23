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

let model = llm.load(gguf.decode(fs.mmap("model.gguf")?)?)?
mut chat = llm.chat(model.session(), system: "You answer briefly.", tools: [tool(weather)])
// hosted: llm.chat(llm.remote(Messages, model: name, key: env.secret("API_KEY")?), …)
chat.send("Is it raining in Paris?", on: |e| if let Text(t) = e { print(t, end: "") })?          // runs the tools by itself
let invoice = chat.ask<Invoice>("Copy the data: invoice 17, total 120.50 EUR")?                  // a value of the type
print(f"{invoice.number}: {invoice.total:.2}")
```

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
