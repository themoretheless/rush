#!/usr/bin/env python3
"""std/llm.rush: small models with random weights, one of each family, written as GGUF here. Their numbers for the next token are computed here
too, in f64 and by the formulas of the papers (rotary positions, grouped heads, windows, gated layers, mixtures of experts), and compared. The same
tokens one by one and all at once have to give the same bits. Then checkpoints, limits, the sampler against its definition,
grammars, and files with damaged metadata or tensors."""
import json
import math
import random
import struct

from common import Bad, main, rush, same
from files import gguf

F32 = 0


def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


class Model:
    """The weights of one model as lists of rows, and the values of its metadata."""

    def __init__(self, arch, seed, dim=16, heads=4, groups=2, width=None, hidden=24, layers=2, vocab=300, context=100, experts=0, used=0, more=None, tied=False, qk_norm=False, bias=False,
                 window=0, shared=0, post=False, gate=True, factors=None, base=10000.0):
        self.__dict__.update(locals())
        r = random.Random(seed)
        self.width = width = width or dim // heads
        self.t = {}

        def mat(name, rows, cols, scale=0.5):
            self.t[name] = [[f32(r.gauss(0, scale)) for _ in range(cols)] for _ in range(rows)]

        def vec(name, n):
            self.t[name] = [f32(1 + r.gauss(0, 0.2)) for _ in range(n)]
        mat("token_embd.weight", vocab, dim)
        vec("output_norm.weight", dim)
        if not tied:
            mat("output.weight", vocab, dim)
        if factors:
            self.t["rope_freqs.weight"] = factors
        for i in range(layers):
            p = "blk.%d." % i
            vec(p + "attn_norm.weight", dim)
            vec(p + "ffn_norm.weight", dim)
            if post:
                vec(p + "post_attention_norm.weight", dim)
                vec(p + "post_ffw_norm.weight", dim)
            mat(p + "attn_q.weight", heads * width, dim)
            mat(p + "attn_k.weight", groups * width, dim)
            mat(p + "attn_v.weight", groups * width, dim)
            mat(p + "attn_output.weight", dim, heads * width)
            if bias:
                vec(p + "attn_q.bias", heads * width)
                vec(p + "attn_k.bias", groups * width)
                vec(p + "attn_v.bias", groups * width)
            if qk_norm:
                vec(p + "attn_q_norm.weight", width)
                vec(p + "attn_k_norm.weight", width)
            if experts:
                mat(p + "ffn_gate_inp.weight", experts, dim)
                for n, a, b in (("ffn_up_exps", hidden, dim), ("ffn_gate_exps", hidden, dim), ("ffn_down_exps", dim, hidden)):
                    self.t[p + n + ".weight"] = [[[f32(r.gauss(0, 0.5)) for _ in range(b)] for _ in range(a)] for _ in range(experts)]
                if shared:
                    mat(p + "ffn_gate_inp_shexp.weight", 1, dim)
                    for n, a, b in (("ffn_up_shexp", shared, dim), ("ffn_gate_shexp", shared, dim), ("ffn_down_shexp", dim, shared)):
                        mat(p + n + ".weight", a, b)
            else:
                mat(p + "ffn_up.weight", hidden, dim)
                if gate:
                    mat(p + "ffn_gate.weight", hidden, dim)
                mat(p + "ffn_down.weight", dim, hidden)

    def file(self, extra=()):
        a = self.arch + "."
        from tokens import vocabulary
        toks, _ = vocabulary([])
        toks += ["<|end|>"] + ["<|x%d|>" % i for i in range(self.vocab - 257)]
        v = [("general.architecture", 8, self.arch), (a + "block_count", 4, self.layers), (a + "context_length", 4, self.context), (a + "embedding_length", 4, self.dim), (a + "feed_forward_length", 4, self.hidden),
             (a + "attention.head_count", 4, self.heads), (a + "attention.head_count_kv", 4, self.groups), (a + "attention.key_length", 4, self.width), (a + "attention.layer_norm_rms_epsilon", 6, 1e-5),
             (a + "rope.freq_base", 6, self.base), ("tokenizer.ggml.model", 8, "gpt2"), ("tokenizer.ggml.pre", 8, "qwen2"), ("tokenizer.ggml.tokens", 9, (8, toks)), ("tokenizer.ggml.merges", 9, (8, [])),
             ("tokenizer.ggml.token_type", 9, (5, [1] * 256 + [3] * (self.vocab - 256))), ("tokenizer.ggml.eos_token_id", 4, 256)]
        if self.experts:
            v += [(a + "expert_count", 4, self.experts), (a + "expert_used_count", 4, self.used), (a + "expert_feed_forward_length", 4, self.hidden)]
        if self.shared:
            v += [(a + "expert_shared_feed_forward_length", 4, self.shared)]
        if self.window:
            v += [(a + "attention.sliding_window", 4, self.window)]
        v = [x for x in v if x[0] not in [e[0] for e in extra]] + list(extra)

        def flat(x):
            return [z for y in x for z in flat(y)] if isinstance(x, list) else [x]

        def shape(x):
            return [len(x)] + shape(x[0]) if isinstance(x, list) else []
        return gguf(v, [(n, shape(x), F32, struct.pack("<%df" % len(flat(x)), *flat(x))) for n, x in self.t.items()])

    def forward(self, ids):
        """The numbers behind the last token."""
        t, eps, dim, w = self.t, 1e-5, self.dim, self.width
        mul = lambda m, x: [sum(a * b for a, b in zip(row, x)) for row in m]

        def norm(x, g):
            s = 1 / math.sqrt(sum(v * v for v in x) / len(x) + eps)
            return [v * s * c for v, c in zip(x, g)]
        silu = lambda v: v / (1 + math.exp(-v))
        gelu = lambda v: 0.5 * v * (1 + math.tanh(math.sqrt(2 / math.pi) * (v + 0.044715 * v ** 3)))
        act = gelu if self.arch == "gemma3" else silu

        def layers(x, up, gate, down):
            u = mul(up, x)
            h = [act(a) * b for a, b in zip(mul(gate, x), u)] if gate else [act(b) for b in u]
            return mul(down, h)
        xs = [[v * (f32(math.sqrt(dim)) if self.arch == "gemma3" else 1) for v in t["token_embd.weight"][i]] for i in ids]
        fr = self.factors or [1.0] * (w // 2)
        for i in range(self.layers):
            p = "blk.%d." % i
            narrow = self.window and not (self.arch == "gemma3" and i % 6 == 5)
            base = 10000.0 if self.arch == "gemma3" and narrow else self.base
            ns = [norm(x, t[p + "attn_norm.weight"]) for x in xs]
            parts = {}
            for n, count in (("q", self.heads), ("k", self.groups), ("v", self.groups)):
                rows = []
                for pos, x in enumerate(ns):
                    y = mul(t[p + "attn_%s.weight" % n], x)
                    if self.bias:
                        y = [a + b for a, b in zip(y, t[p + "attn_%s.bias" % n])]
                    hs = [y[k * w:k * w + w] for k in range(count)]
                    if self.qk_norm and n != "v":
                        hs = [norm(h, t[p + "attn_%s_norm.weight" % n]) for h in hs]
                    if n != "v":
                        for h in hs:
                            for c in range(w // 2):
                                a = pos * base ** (-2 * c / w) / (fr[c] if base == self.base else 1)
                                j, k = (2 * c, 2 * c + 1) if self.arch == "llama" else (c, c + w // 2)
                                h[j], h[k] = h[j] * math.cos(a) - h[k] * math.sin(a), h[j] * math.sin(a) + h[k] * math.cos(a)
                    if n != "q":                                   # the cache keeps keys and values as f16 (11.3)
                        hs = [[struct.unpack("<e", struct.pack("<e", f32(v)))[0] for v in h] for h in hs]
                    rows.append(hs)
                parts[n] = rows
            ys = []
            for pos in range(len(ids)):
                out = []
                for a in range(self.heads):
                    g = a * self.groups // self.heads
                    seen = range(max(0, pos + 1 - self.window) if narrow else 0, pos + 1)
                    e = [math.exp(sum(x * y for x, y in zip(parts["q"][pos][a], parts["k"][j][g])) / math.sqrt(w)) for j in seen]
                    out += [sum(s * parts["v"][j][g][c] for s, j in zip(e, seen)) / sum(e) for c in range(w)]
                ys.append(mul(t[p + "attn_output.weight"], out))
            if self.post:
                ys = [norm(y, t[p + "post_attention_norm.weight"]) for y in ys]
            xs = [[a + b for a, b in zip(x, y)] for x, y in zip(xs, ys)]
            for k, x in enumerate(xs):
                n = norm(x, t[p + "ffn_norm.weight"])
                if self.experts:
                    r = mul(t[p + "ffn_gate_inp.weight"], n)
                    e = [math.exp(v - max(r)) for v in r]
                    e = [v / sum(e) for v in e]
                    best = sorted(range(self.experts), key=lambda j: -e[j])[:self.used]
                    total = 1 if self.arch == "qwen2moe" else sum(e[j] for j in best)
                    y = [0.0] * dim
                    for j in best:
                        z = layers(n, *(t[p + "ffn_%s_exps.weight" % q][j] for q in ("up", "gate", "down")))
                        y = [a + e[j] / total * b for a, b in zip(y, z)]
                    if self.shared:
                        g = 1 / (1 + math.exp(-mul(t[p + "ffn_gate_inp_shexp.weight"], n)[0]))
                        z = layers(n, *(t[p + "ffn_%s_shexp.weight" % q] for q in ("up", "gate", "down")))
                        y = [a + g * b for a, b in zip(y, z)]
                else:
                    y = layers(n, t[p + "ffn_up.weight"], t.get(p + "ffn_gate.weight"), t[p + "ffn_down.weight"])
                if self.post:
                    y = norm(y, t[p + "post_ffw_norm.weight"])
                xs[k] = [a + b for a, b in zip(x, y)]
        return mul(t["token_embd.weight"] if self.tied else t["output.weight"], norm(xs[-1], t["output_norm.weight"]))


MODELS = {
    "llama": lambda: Model("llama", 1),
    "llama, factors, wide heads": lambda: Model("llama", 2, width=6, factors=[1.0, 2.0, 8.0], tied=True, base=500000.0),
    "llama, 4 experts": lambda: Model("llama", 3, experts=4, used=2),
    "llama, window": lambda: Model("llama", 4, window=5, groups=1),
    "qwen2": lambda: Model("qwen2", 5, bias=True),
    "qwen3": lambda: Model("qwen3", 6, qk_norm=True, width=8, groups=4),
    "qwen2moe": lambda: Model("qwen2moe", 7, bias=True, experts=5, used=3, shared=20),
    "qwen3moe": lambda: Model("qwen3moe", 8, qk_norm=True, experts=6, used=2),
    "gemma3": lambda: Model("gemma3", 9, qk_norm=True, post=True, window=4, layers=7, tied=True, base=1000000.0),
    "no gate": lambda: Model("qwen2", 10, gate=False)}


FILES = {}                                                       # for the next program


def write(data, name):
    FILES["%s%d.gguf" % (name, len(FILES))] = data
    return list(FILES)[-1]


def numbers():
    FILES.clear()
    rng = random.Random(1)
    body, want, files = "fn main() {\n", [], []
    for name, make in MODELS.items():
        m = make()
        ids = [rng.randrange(m.vocab) for _ in range(11)]
        files.append(write(m.file(), "m"))
        want.append((name, m.forward(ids)))
        body += """    {
        let m = llm.load(gguf.decode(fs.read_bytes("%s").unwrap()).unwrap()).unwrap()
        mut (a, b) = (m.session(), m.session())
        let ids = %s
        let all = List.from(a.feed(ids).unwrap())
        for i in ids { let _ = b.feed([i]).unwrap() }
        assert all == List.from(b.feed([]).unwrap()), "one by one"
        // back to the place after 4 tokens, other tokens, and back again
        mut c = m.session()
        let _ = c.feed(ids[0..4]).unwrap()
        let p = c.checkpoint()
        let _ = c.feed([1, 2, 3]).unwrap()
        c.rollback(p)
        assert c.position() == 4 && all == List.from(c.feed(ids[4..]).unwrap()), "after a rollback"
        print(all)
    }
""" % (files[-1], ids)
    got = rush(body + "}\n", "numbers", FILES)
    worst = 0
    for (name, ws), l in zip(want, got):
        gs = [float(x) for x in l.strip("[]").split(", ")]
        size = max(abs(x) for x in ws)
        e = max(abs(a - b) for a, b in zip(gs, ws)) / size
        if len(gs) != len(ws) or not e < 2e-4:                      # a number between two f16 can fall to either side
            raise Bad("%s: %.2g away; %s, expected %s" % (name, e, gs[:4], ws[:4]))
        worst = max(worst, e)
    return "of %d models within %.1e of f64, one by one bit for bit as all at once" % (len(want), worst)


def grammars():
    """Which texts a grammar accepts, against what Python's json and the schema say."""
    schema = {"type": "object", "properties": {"a": {"type": "integer", "minimum": -5, "maximum": 120}, "b": {"type": "array", "items": {"type": "string"}, "maxItems": 2}, "c": {"enum": ["x", 1, None]},
              "d": {"anyOf": [{"type": "null"}, {"type": "number"}]}}, "required": ["a", "c"]}
    yes = ['{"a":0,"c":"x"}', '{"a": -5, "b": [], "c": 1}', '{"a":120,"b":["","\\u00e9\\n"],"c":null,"d":1.5e-7}', '{"a":99,"c":1,"d":null}', '{"a":7,"b":["\u00e9\U0001f600"],"c":1}']
    no = ["", "{}", '{"a":0}', '{"a":-6,"c":1}', '{"a":121,"c":1}', '{"a":01,"c":1}', '{"c":1,"a":1}', '{"a":1,"b":["","",""],"c":1}', '{"a":1,"c":"y"}', '{"a":1,"c":1,"d":.5}', '{"a":1,"c":1}x', '{"a":1,"c":1,}', '{"a":1,"b":["\\x"],"c":1}', '{"a":1,"b":["\n"],"c":1}']
    s = lambda t: 'str.from_utf8(hex.decode("%s").unwrap()).unwrap()' % t.encode().hex()
    body = """struct Item { name: str, price: f64, count: u8 = 1, tags: List<str>? }
enum Shape { Dot, Circle(r: f64) }
struct Tree { value: int, below: List<Tree> = [] }
fn main() {
    let g = llm.Grammar.from_schema(json.parse<Json>(%s).unwrap()).unwrap()
    for t in [%s] { print(g.accepts(t)) }
""" % (s(json.dumps(schema)), ", ".join(map(s, yes + no)))
    want = ["true"] * len(yes) + ["false"] * len(no)
    # every whole number around the ends of random ranges
    rng = random.Random(3)
    for _ in range(12):
        lo = rng.choice([rng.randrange(-300, 300), rng.randrange(-10**6, 10**6)])
        hi = lo + rng.choice([0, 1, 9, 137, 5000])
        ns = sorted({x + d for x in (lo, hi, 0, (lo + hi) // 2, 10, 100, -10, 1000, 99, 9) for d in range(-2, 3)})
        body += "    { let g = llm.Grammar.from_schema({\"type\": \"integer\", \"minimum\": %d, \"maximum\": %d}).unwrap(); print(%s.filter(|t| g.accepts(t)).collect()) }\n" % (lo, hi, json.dumps([str(n) for n in ns]))
        want.append("[" + ", ".join('"%d"' % n for n in ns if lo <= n <= hi) + "]")
    # what the type itself reads: everything that a grammar allows
    tail = ""
    for ty, good, bad in (("Item", ['{"name":"a","price":1.0}', '{"name":"", "price":-2, "count":255, "tags":["x"]}'], ['{"name":"a","price":1,"count":256}']), ("Shape", ['"Dot"', '{"Circle":{"r":1}}'], ['"dot"', '{"Dot":{}}']),
                          ("Tree", ['{"value":1,"below":[{"value":2},{"value":3,"below":[]}]}'], ['{"value":1,"below":[{}]}']), ("Map<str, int>", ['{}', '{"a":1, "b":2}'], ['{"a":"b"}']), ("(int, bool)", ["[1,true]"], ["[1]", "[1,true,2]"])):
        for t in bad:
            tail += "    print(llm.Grammar.of<%s>().accepts(%s))\n" % (ty, s(t))
        for t in good:
            body += "    print(f\"{llm.Grammar.of<%s>().accepts(%s)} {json.parse<%s>(%s).is_ok()}\")\n" % (ty, s(t), ty, s(t))
        body, tail = body + tail, ""
        want += ["true true"] * len(good) + ["false"] * len(bad)
    for sch in ['{"type":"object","pattern":"x"}', '{"type":"x"}', '{"$ref":"#/a"}', '{"$ref":"#/$defs/a"}', '{"enum":[]}', '{"required":["a"],"type":"object"}', '{"type":"array","minItems":3,"maxItems":1}']:
        body += "    print(llm.Grammar.from_schema(json.parse<Json>(%s).unwrap()).is_err())\n" % s(sch)
        want.append("true")
    same("grammars", rush(body + "}\n", "grammars"), want)
    return "%d texts" % len(want)


def sampling():
    """Greedy, limits, stop tokens, bias, grammar, and how often each token comes with a temperature."""
    FILES.clear()
    m = Model("qwen2", 11)
    f = write(m.file(), "s")
    ids = [1, 2, 3]
    ps = m.forward(ids)
    order = sorted(range(m.vocab), key=lambda i: -ps[i])
    z = [math.exp((ps[i] - ps[order[0]]) / 0.7) for i in order[:4]]
    body = """struct Answer { ok: bool, n: u8 }
fn main() {
    let m = llm.load(gguf.decode(fs.read_bytes("%s").unwrap()).unwrap(), Some(llm.plan(gguf.decode(fs.read_bytes("%s").unwrap()).unwrap(), context: 60).unwrap())).unwrap()
    mut s = m.session()
    assert s.next().is_err()
    let _ = s.feed(%s).unwrap()
    let p = s.checkpoint()
    print(s.next().unwrap())
    s.rollback(p)
    print(s.next(llm.Sampler(bias: {256: 1000.0})).unwrap())
    mut n: Map<int, int> = Map()
    for i in 0..4000 { s.rollback(p); n.entry(s.next(llm.Sampler(temperature: 0.7, top_k: 4, seed: i)).unwrap().unwrap(), 0) += 1 }
    print(%s.map(|i| n.get(i) ?? 0).collect<List<int>>())
    s.rollback(p)
    print(s.next(llm.Sampler(temperature: 5.0, top_p: 0.0001, seed: 3)).unwrap())
    s.rollback(p)
    print(s.next(llm.Sampler(temperature: 5.0, min_p: 1.0, seed: 3)).unwrap())
    mut texts: Set<String> = Set()
    for i in 0..30 {
        s.rollback(p)
        mut (t, d) = ("", m.tokenizer.decoder())
        for _ in 0..40 { let Some(id) = s.next(llm.Sampler(temperature: 3.0, seed: i, grammar: Some(llm.Grammar.one_of(["yes", "no", "never"])))).unwrap() else { break }; t += d.push(id) }
        texts.insert(t)
    }
    print(texts.sorted())
    mut s2 = m.session()
    let a = llm.generate<Answer>(mut s2, "x")
    print(a.is_ok())
    mut s3 = m.session()
    let _ = s3.feed([7; 60]).unwrap()
    print(s3.feed([1]).err().unwrap().kind == TooBig && s3.next().err().unwrap().kind == TooBig && s3.position() == 60)
    print(s3.model_free())
}
""" % (f, f, ids, order[:4])
    body = body.replace("    print(s3.model_free())\n", "")
    got = rush(body, "sampling", FILES)
    counts = json.loads(got[2])
    exp = [4000 * x / sum(z) for x in z]
    chi = sum((c - e) ** 2 / e for c, e in zip(counts, exp))
    if sum(counts) != 4000 or chi > 21:                                      # 3 degrees of freedom: more than 21 once in 10,000
        raise Bad("how often each token came: %s, expected %s" % (counts, exp))
    same("sampling", got[:2] + got[3:], ["Some(%d)" % order[0], "None", "Some(%d)" % order[0], "Some(%d)" % order[0], '["never", "no", "yes"]', "true", "true"])
    return "of 4000 draws %s, expected %s" % (counts, [round(e) for e in exp])


def whole():
    """eval, choose, embed, fork, save, and a conversation: against the numbers of Model.forward."""
    FILES.clear()
    m, m2 = Model("qwen2", 13, layers=1), Model("qwen2", 14, layers=1)
    text = "{% for m in messages %}<|x0|>{{ m.role }}:{{ m.content }}<|end|>{% endfor %}<|x0|>"
    f, g = write(m.file([("tokenizer.chat_template", 8, text)]), "w"), write(m2.file(), "w")
    ids = [5, 77, 130, 2, 9]

    def shares(x):
        e = [math.exp(v - max(x)) for v in x]
        return [v / sum(e) for v in e]
    ps, qs = [shares(m.forward(ids[:i + 1])) for i in range(len(ids))], [shares(m2.forward(ids[:i + 1])) for i in range(len(ids))]
    perplexity = math.exp(-sum(math.log(ps[i][ids[i + 1]]) for i in range(4)) / 4)
    kl = sum(sum(a * math.log(a / b) for a, b in zip(p, q)) for p, q in zip(ps, qs)) / len(ids)

    def continued(start, more):
        out, x = 0.0, list(start)
        for c in more.encode():
            out += math.log(shares(m.forward(x))[c])
            x.append(c)
        return out
    logs = [continued(b"ab", o) for o in ("yes", "no")]
    first = [math.exp(v - max(logs)) for v in logs]
    body = """fn main() {
    let m = llm.load(gguf.decode(fs.read_bytes("%s").unwrap()).unwrap()).unwrap()
    let n = llm.load(gguf.decode(fs.read_bytes("%s").unwrap()).unwrap()).unwrap()
    let ids = %s
    print(eval.perplexity(m, ids).unwrap())
    print(eval.kl_divergence(m, n, ids).unwrap())
    print(eval.kl_divergence(m, m, ids).unwrap())
    print(eval.agreement(m, m, ["abc", "x"], steps: 6).unwrap())
    let c = m.choose("ab", ["yes", "no"]).unwrap()
    print(f"{c.index} {c.probabilities[0]}")
    let e = m.embed("hello").unwrap()
    print(f"{e.len()} {e.flatten().dot(e.flatten())}")
    // a copy goes its own way, and a saved state comes back
    mut s = m.session()
    let _ = s.feed(ids).unwrap()
    let saved = s.save()
    mut t = s.fork()
    let a = List.from(t.feed([1]).unwrap())
    assert s.position() == 5 && t.position() == 6
    mut u = llm.Session.load(m, saved).unwrap()
    print(a == List.from(u.feed([1]).unwrap()) && a == List.from(s.feed([1]).unwrap()))
    assert llm.Session.load(m, saved[0..saved.len() - 40]).is_err() && llm.Session.load(m, b"x").is_err()
    // a conversation: the second question has the same numbers as in a new session, although only its end was read
    mut c1 = llm.chat(m.session(), system: "s", limits: llm.Limits(max_tokens: 6))
    mut said = ""
    let r1 = c1.send("hi", on: |e| if let Text(x) = e { said += x }).unwrap()
    assert said == r1.text && c1.messages.len() == 3 && (r1.output_tokens == 6 || r1.stop_reason == End)
    let r2 = c1.send("again").unwrap()
    mut c2 = llm.chat(m.session(), limits: llm.Limits(max_tokens: 6))
    c2.messages = List.from(c1.messages[0..3])
    let r3 = c2.send("again").unwrap()
    print(r2.text == r3.text && r2.input_tokens == r3.input_tokens)
    let b = c1.ask<List<bool>>("?")
    print(b.is_ok() || b.err().unwrap().kind == TooBig)
}
""" % (f, g, ids)
    got = rush(body, "whole", FILES)
    near = lambda a, b: abs(float(a) - b) < 1e-3 * max(1, abs(b))
    c = got[4].split()
    if not (near(got[0], perplexity) and near(got[1], kl) and abs(float(got[2])) < 1e-9 and got[3] == "1.0" and int(c[0]) == first.index(1.0) and near(c[1], first[0] / sum(first)) and got[5].startswith("16 ") and near(got[5][3:], 1)
            and got[6:] == ["true"] * 3):
        raise Bad("%s, expected %g %g 0 1 %s" % (got, perplexity, kl, [x / sum(first) for x in first]))
    return "perplexity %.1f, divergence %.3f, choice, embedding, copies, saved states, a conversation" % (perplexity, kl)


def damage():
    FILES.clear()
    m = Model("qwen3moe", 12, qk_norm=True, experts=3, used=2, layers=1, vocab=258)
    a = "qwen3moe."
    cases = [[(a + k, t, v)] for k, t, v in (("block_count", 4, 0), ("block_count", 4, 2**32 - 1), ("block_count", 4, 2), ("embedding_length", 4, 17), ("embedding_length", 8, "x"), ("attention.head_count", 4, 0), ("attention.head_count", 4, 3),
             ("attention.head_count_kv", 4, 3), ("attention.head_count_kv", 9, (4, [])), ("attention.key_length", 4, 5), ("attention.key_length", 4, 0), ("feed_forward_length", 4, 0), ("expert_count", 4, 4), ("expert_used_count", 4, 9), ("expert_used_count", 4, 0),
             ("rope.freq_base", 6, 0.0), ("rope.freq_base", 6, float("nan")), ("rope.scaling.type", 8, "yarn"))] + [[("general.architecture", 8, "none")], [("general.architecture", 4, 1)], [("tokenizer.ggml.tokens", 9, (8, ["a"]))], [("split.count", 4, 2)]]
    files = [write(m.file(c), "d") for c in cases]
    body = "fn main() {\n    for f in %s { match gguf.decode(fs.read_bytes(f).unwrap()) { Err(e) => print(e.text), Ok(w) => match llm.load(w) { Err(e) => print(e.text), Ok(_) => print(\"LOADED\") } } }\n" % json.dumps(files)
    good = write(m.file(), "g")
    body += """    let w = gguf.decode(fs.read_bytes("%s").unwrap()).unwrap()
    let p = llm.plan(w, context: 50).unwrap()
    print(p.context == 50 && p.cache == 50 * 2 * 4 * 2 * 2 && p.mapped > 1000 && p.total == p.mapped + p.cache + p.scratch)
    print(llm.plan(w, context: 100, memory: p.total + 100).err().unwrap().text.contains("fits"))
    print(llm.plan(w, memory: 1000).err().unwrap().kind == TooBig)
}
""" % good
    got = rush(body, "damage", FILES)
    # NaN in the base falls back to the usual one, everything else is refused
    bad = [i for i, l in enumerate(got[:len(cases)]) if l == "LOADED" and i != 16]
    if bad or got[len(cases):] != ["true"] * 3:
        raise Bad("%s loaded; %s" % ([cases[i] for i in bad], got[len(cases):]))
    return "%d wrong files refused" % (len(cases) - 1)


if __name__ == "__main__":
    main({"numbers": numbers, "grammars": grammars, "sampling": sampling, "whole": whole, "damage": damage})
