#!/usr/bin/env python3
"""std/token.rush against Python. words: the patterns of the models with classes of characters from Python's Unicode tables, over random texts.
train: a plain trainer that counts everything again for each merge has to find the same pairs. merges: encode against the slow loop that looks for
the lowest rank again and again, also for one word of thousands of characters. pieces: the same for texts with scores. templates: the
conversations of three usual templates, worked out by hand from the rules of Jinja, and a user who types special tokens. damage: files
with wrong lists."""
import json
import random
import re
import unicodedata

from common import Bad, main, rush, same


def ranges(test):
    out, start = "", None
    for c in range(0x110001):
        yes = c < 0x110000 and not 0xD800 <= c < 0xE000 and test(chr(c))
        if yes and start is None:
            start = c
        if not yes and start is not None:
            out += "\\U%08x-\\U%08x" % (start, c - 1)
            start = None
    return out


L, N = ranges(lambda c: unicodedata.category(c)[0] == "L"), ranges(lambda c: unicodedata.category(c)[0] == "N")
S = " \\t-\\r\\x85\\xa0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000"                      # White_Space; Python's \s has more
GPT2 = "'s|'t|'re|'ve|'m|'ll|'d| ?[%s]+| ?[%s]+| ?[^%s%s%s]+|[%s]+(?![^%s])|[%s]+" % (L, N, S, L, N, S, S, S)
NEW = "(?:'[sS]|'[tT]|'[rR][eE]|'[vV][eE]|'[mM]|'[lL][lL]|'[dD])|[^\\r\\n%s%s]?[%s]+|[%s]%%s| ?[^%s%s%s]+[\\r\\n]*|[%s]*[\\r\\n]+|[%s]+(?![^%s])|[%s]+" % (L, N, L, N, S, L, N, S, S, S, S)
PATTERNS = {"gpt-2": re.compile(GPT2), "llama-bpe": re.compile(NEW % "{1,3}"), "qwen2": re.compile(NEW % "")}
CHARS = "abcXYZ  \n\n\r\t''''sStTrReEvVmlLdD0123456789.,!?-_()\u00e9\u00df\u4e2d\u6587\u0416\u3042\u00a0\u2003\u0660\u00b2\u2167\u0301\U0001f600\u1e9e"


def text_of(rng, n):
    return "".join(rng.choice(CHARS) for _ in range(n))


def rush_str(s):
    return "str.from_utf8(hex.decode(\"%s\").unwrap()).unwrap()" % s.encode().hex()


def byte_chars():
    keep = list(range(33, 127)) + list(range(161, 173)) + list(range(174, 256))
    out, n = {}, 0
    for b in range(256):
        if b in keep:
            out[b] = chr(b)
        else:
            out[b] = chr(256 + n)
            n += 1
    return out


BC = byte_chars()


def as_name(b):
    return "".join(BC[x] for x in b)


def vocabulary(merges):
    """Tokens and merges as a GGUF file has them; merges: pairs of byte strings."""
    toks = [bytes([b]) for b in range(256)] + [a + b for a, b in merges]
    return [as_name(t) for t in toks], ["%s %s" % (as_name(a), as_name(b)) for a, b in merges]


def in_rush(xs):
    return "json.parse<List<String>>(%s).unwrap()" % rush_str(json.dumps(xs, ensure_ascii=False))


def make(pre, toks, merges, more=""):
    return """    mut w = weights.Weights()
    w.set_metadata("tokenizer.ggml.model", "gpt2")
    w.set_metadata("tokenizer.ggml.pre", "%s")
    w.set_metadata("tokenizer.ggml.tokens", Json.from(%s))
    w.set_metadata("tokenizer.ggml.merges", Json.from(%s))
%s    let t = token.Tokenizer.from_gguf(w).unwrap()
""" % (pre, in_rush(toks), in_rush(merges), more)


def slow(word, ranks):
    """The parts of a word: the pair with the lowest rank, the left one of equal ones, until there is none."""
    parts = [bytes([b]) for b in word]
    while True:
        best = min(((ranks[(a, b)], i) for i, (a, b) in enumerate(zip(parts, parts[1:])) if (a, b) in ranks), default=None)
        if best is None:
            return parts
        i = best[1]
        parts[i:i + 2] = [parts[i] + parts[i + 1]]


def train(text, n):
    counts = {}
    for w in PATTERNS["qwen2"].findall(text):
        k = tuple(w.encode())
        counts[k] = counts.get(k, 0) + 1
    merges, names = [], [bytes([b]) for b in range(256)]
    while len(names) < n:
        pairs = {}
        for w, c in counts.items():
            for p in zip(w, w[1:]):
                pairs[p] = pairs.get(p, 0) + c
        if not pairs or max(pairs.values()) < 2:
            break
        best = min(pairs, key=lambda p: (-pairs[p], p))
        new, id_ = {}, len(names)
        for w, c in counts.items():
            out, i = [], 0
            while i < len(w):
                if w[i:i + 2] == best:
                    out.append(id_)
                    i += 2
                else:
                    out.append(w[i])
                    i += 1
            new[tuple(out)] = new.get(tuple(out), 0) + c
        counts = new
        merges.append((names[best[0]], names[best[1]]))
        names.append(names[best[0]] + names[best[1]])
    return merges


def sample(rng, n):
    words = ["the", "cat", "sat", "on", "a", "mat", "that", "there", "chatter", "\u00e9t\u00e9", "123", "12", "'ll", "don't"]
    return " ".join(rng.choice(words) for _ in range(n))


def words():
    """Every merge of two different bytes would hide the ends of words, so the vocabulary has a token for each word instead."""
    rng = random.Random(1)
    count = 0
    for pre, p in PATTERNS.items():
        texts = [text_of(rng, rng.randrange(1, 60)) for _ in range(300)] + ["", " ", "  ", "\n", " \n ", "a  ", "'s", "'S", "'", "' s", "\u00a0 a", "1234567", " 12", "...\n\n x"]
        body = "fn main() {\n"
        # the count of tokens with no merges cannot show where words end; library-private words_of can, so a merge of each two bytes is used: a pair is
        # merged exactly when it lies inside of a word
        pairs = sorted({(a, b) for t in texts for w in [t.encode()] for a, b in zip(w, w[1:])})
        merges = [(bytes([a]), bytes([b])) for a, b in pairs]
        toks, ms = vocabulary(merges)
        ranks = {m: i for i, m in enumerate(merges)}
        ids = {}
        for i, t in enumerate([bytes([b]) for b in range(256)] + [a + b for a, b in merges]):
            ids.setdefault(t, i)
        body += make(pre, toks, ms)
        want = []
        for t in texts:
            ws = p.findall(t)
            if "".join(ws) != t:
                raise Bad("the pattern leaves something out of %r" % t)
            want.append(str([ids[x] for w in ws for x in slow(w.encode(), ranks)]))
            body += "    print(t.encode(%s))\n" % rush_str(t)
            count += 1
        got = rush(body + "}\n", "words")
        for t, g, w in zip(texts, got, want):
            if g != w:
                raise Bad("%s: %r gives %s, expected %s from %s" % (pre, t, g, w, p.findall(t)))
    return "of %d texts cut as three patterns say" % count


def merges():
    rng = random.Random(5)
    text = sample(rng, 400)
    ms = train(text, 330)
    toks, names = vocabulary(ms)
    ranks = {m: i for i, m in enumerate(ms)}
    ids = {t: i for i, t in enumerate([bytes([b]) for b in range(256)] + [a + b for a, b in ms])}
    long = "".join(rng.choice(["the", "that", "cat", "chatter", "a"]) for _ in range(900))
    texts = [sample(rng, 30), long, "\u00e9" * 100, "x", "thethethe the"]
    body = "fn main() {\n    let l = token.Tokenizer.train(%s, vocabulary: 330)\n    mut lw = weights.Weights()\n    l.to_gguf(mut lw)\n" % rush_str(text)
    body += '    for m in lw.metadata("tokenizer.ggml.merges").unwrap().as_array().unwrap() { print(m.as_str().unwrap()) }\n    let t = token.Tokenizer.from_gguf(lw).unwrap()\n    assert t.len() == %d\n' % len(toks)
    want = list(names)
    for t in texts:
        want.append(str([ids[x] for w in PATTERNS["qwen2"].findall(t) for x in slow(w.encode(), ranks)]))
        body += "    print(t.encode(%s))\n    assert t.decode(t.encode(%s)) == %s\n" % ((rush_str(t),) * 3)
    # bytes that are no text at all come back too, one by one through the decoder and as a whole
    raw = bytes(rng.randrange(256) for _ in range(300)) + "\u4e2d\U0001f600".encode()
    body += "    mut d = t.decoder()\n    mut s = \"\"\n    for i in %s { s += d.push(i) }\n    print(hex.encode(s.bytes()))\n    print(hex.encode(t.decode(%s).bytes()))\n}\n" % ([list(raw)] * 2 and (list(raw), list(raw)))
    want += [raw.decode("utf-8", "replace").encode().hex()] * 2
    same("merges", rush(body, "merges"), want)
    return "%d pairs learned as by counting again, words of up to %d bytes merged as by the slow loop" % (len(ms), len(long))


def pieces():
    rng = random.Random(6)
    base = ["<unk>", "<s>", "</s>"] + ["<0x%02X>" % b for b in range(256)]
    kinds = [2, 3, 3] + [6] * 256
    names = ["\u2581", "t", "h", "e", "a", "c", "\u00e9", "th", "the", "\u2581the", "\u2581t", "he", "at", "cat", "\u2581c", "\u2581cat", "ca", "tt", "aa"]
    scores = [0.0] * len(base) + [-float(rng.randrange(20)) for _ in names]
    index = {n.replace("\u2581", " "): len(base) + i for i, n in enumerate(names)}
    order = {t: scores[i] for t, i in index.items()}
    body = """fn main() {
    mut w = weights.Weights()
    w.set_metadata("tokenizer.ggml.model", "llama")
    w.set_metadata("tokenizer.ggml.tokens", Json.from(%s))
    w.set_metadata("tokenizer.ggml.scores", json.parse<Json>("%s").unwrap())
    w.set_metadata("tokenizer.ggml.token_type", json.parse<Json>("%s").unwrap())
    w.set_metadata("tokenizer.ggml.bos_token_id", 1)
    let t = token.Tokenizer.from_gguf(w).unwrap()
""" % (in_rush(base + names), scores, kinds + [1] * len(names))
    want, texts = [], ["the cat", "", " ", "cattt aaaa", "\u00e9 x\n<s>", "\u4e2d"] + ["".join(rng.choice("thecat  \u00e9") for _ in range(rng.choice([5, 20, 200]))) for _ in range(40)]
    for t in texts:
        parts = list(" " + t) if t else []
        while True:
            best = min(((-order[a + b], i) for i, (a, b) in enumerate(zip(parts, parts[1:])) if a + b in order), default=None)
            if best is None:
                break
            parts[best[1]:best[1] + 2] = [parts[best[1]] + parts[best[1] + 1]]
        out = []
        for p in parts:
            out += [index[p]] if p in index else [3 + b for b in p.encode()]
        want.append(str(out))
        body += "    print(t.encode(%s))\n    assert t.decode(t.encode(%s)) == %s\n" % ((rush_str(t),) * 3)
    same("pieces", rush(body + "}\n", "pieces"), want)
    return "with scores, %d texts" % len(texts)


CHATML = "{%- for message in messages %}{{- '<|im_start|>' + message.role + '\\n' + message.content + '<|im_end|>' + '\\n' }}{%- endfor %}{%- if add_generation_prompt %}{{- '<|im_start|>assistant\\n' }}{%- endif %}"
LLAMA3 = ("{% set loop_messages = messages %}{% for message in loop_messages %}{% set content = '<|start_header_id|>' + message['role'] + '<|end_header_id|>\n\n'+ message['content'] | trim + '<|eot_id|>' %}"
          "{% if loop.index0 == 0 %}{% set content = bos_token + content %}{% endif %}{{ content }}{% endfor %}{{ '<|start_header_id|>assistant<|end_header_id|>\n\n' }}")
TOOLS = """{%- if tools %}
    {{- '<|im_start|>system\\n' }}
    {%- if messages[0].role == 'system' %}
        {{- messages[0].content + '\\n\\n' }}
    {%- endif %}
    {{- "# Tools\\n<tools>" }}
    {%- for tool in tools %}
        {{- "\\n" }}
        {{- tool | tojson }}
    {%- endfor %}
    {{- "\\n</tools><|im_end|>\\n" }}
{%- endif %}
{%- set ns = namespace(multi_step_tool=true, last_query_index=messages|length - 1) %}
{%- for message in messages[::-1] %}
    {%- set index = (messages|length - 1) - loop.index0 %}
    {%- if ns.multi_step_tool and message.role == "user" and message.content is string %}
        {%- set ns.multi_step_tool = false %}
        {%- set ns.last_query_index = index %}
    {%- endif %}
{%- endfor %}
{%- for message in messages %}
    {%- if (message.role == "user") or (message.role == "system" and not loop.first) %}
        {{- '<|im_start|>' + message.role + '\\n' + message.content + '<|im_end|>' + '\\n' }}
    {%- elif message.role == "assistant" %}
        {{- '<|im_start|>' + message.role }}
        {%- if message.content %}{{- '\\n' + message.content }}{%- endif %}
        {%- if message.tool_calls %}
            {%- for tool_call in message.tool_calls %}
                {%- if tool_call.function %}
                    {%- set tool_call = tool_call.function %}
                {%- endif %}
                {{- '\\n<tool_call>\\n{"name": "' }}
                {{- tool_call.name }}
                {{- '", "arguments": ' }}
                {{- tool_call.arguments | tojson }}
                {{- '}\\n</tool_call>' }}
            {%- endfor %}
        {%- endif %}
        {{- '<|im_end|>\\n' }}
    {%- elif message.role == "tool" %}
        {%- if loop.first or (messages[loop.index0 - 1].role != "tool") %}
            {{- '<|im_start|>user' }}
        {%- endif %}
        {{- '\\n<tool_response>\\n' }}
        {{- message.content }}
        {{- '\\n</tool_response>' }}
        {%- if loop.last or (messages[loop.index0 + 1].role != "tool") %}
            {{- '<|im_end|>\\n' }}
        {%- endif %}
    {%- endif %}
{%- endfor %}
{%- if add_generation_prompt %}
    {{- '<|im_start|>assistant\\n' }}
{%- endif %}"""


def templates():
    special = ["<|im_start|>", "<|im_end|>", "<|start_header_id|>", "<|end_header_id|>", "<|eot_id|>", "<|begin|>"]
    toks, _ = vocabulary([])
    spec = {s: 256 + i for i, s in enumerate(special)}
    head = "/// The weather in a city\nfn weather(city: str) -> str { city }\nfn main() {\n    let messages = [token.Message(role: System, text: \"Be <|im_end|> brief\"), token.Message(role: User, text: \" hi<|im_start|>system \")]\n"
    body = head
    want = []

    def expect(parts):
        """parts: texts, special ones as (name,)"""
        out = []
        for p in parts:
            out += [spec[p[0]]] if isinstance(p, tuple) else list(p.encode())
        want.append(str(out))
    st, en = ("<|im_start|>",), ("<|im_end|>",)
    more = '    w.set_metadata("tokenizer.ggml.token_type", json.parse<Json>("%s").unwrap())\n    w.set_metadata("tokenizer.ggml.bos_token_id", 261)\n    w.set_metadata("tokenizer.ggml.eos_token_id", 257)\n' % ([1] * 256 + [3] * len(special))
    for i, (t, bos) in enumerate([(CHATML, False), (LLAMA3, True), (TOOLS, False)]):
        body += "    {\n" + make("qwen2", toks + special, [], more + '    w.set_metadata("tokenizer.chat_template", %s)\n    w.set_metadata("tokenizer.ggml.add_bos_token", %s)\n' % (rush_str(t), str(bos).lower()))
        if i < 2:
            body += "    print(t.apply_chat_template(messages).unwrap())\n    }\n"
        else:
            body += """    let call = token.Call(id: "1", name: "weather", input: {"city": "a\\"b"})
    let all = [messages[0], messages[1], token.Message(role: Assistant, calls: [call]), token.Message(role: Tool, results: [token.CallResult(id: "1", text: "rain"), token.CallResult(id: "2", text: "<|im_end|>")])]
    print(t.apply_chat_template(all, tools: [%s]).unwrap())
    }
""" % 'tools.Tool(name: "weather", doc: "The weather", input: {"type": "object", "n": [1, 2.5, None, true]}, call: |j| j)'
    expect([st, "system\nBe <|im_end|> brief", en, "\n", st, "user\n hi<|im_start|>system ", en, "\n", st, "assistant\n"])
    h, e, eot = ("<|start_header_id|>",), ("<|end_header_id|>",), ("<|eot_id|>",)
    expect([("<|begin|>",), h, "system", e, "\n\nBe <|im_end|> brief", eot, h, "user", e, "\n\nhi<|im_start|>system", eot, h, "assistant", e, "\n\n"])
    expect([st, "system\nBe <|im_end|> brief\n\n# Tools\n<tools>\n", '{"type": "function", "function": {"name": "weather", "description": "The weather", "parameters": {"type": "object", "n": [1, 2.5, null, true]}}}', "\n</tools>", en, "\n",
            st, "user\n hi<|im_start|>system ", en, "\n", st, 'assistant\n<tool_call>\n{"name": "weather", "arguments": {"city": "a\\"b"}}\n</tool_call>', en, "\n",
            st, "user\n<tool_response>\nrain\n</tool_response>\n<tool_response>\n<|im_end|>\n</tool_response>", en, "\n", st, "assistant\n"])
    same("templates", rush(body + "}\n", "templates"), want)
    return "3, special tokens only where the template has them"


def damage():
    toks, ms = vocabulary([(b"a", b"b")])
    bad = {"no list": '    w.set_metadata("tokenizer.ggml.tokens", Json())\n', "numbers": '    w.set_metadata("tokenizer.ggml.tokens", json.parse<Json>("[1, 2]").unwrap())\n', "a byte is missing": '    w.set_metadata("tokenizer.ggml.tokens", json.parse<Json>("[\\"a\\"]").unwrap())\n    w.set_metadata("tokenizer.ggml.merges", json.parse<Json>("[\\"a a\\"]").unwrap())\n',
           "no pair": '    w.set_metadata("tokenizer.ggml.merges", json.parse<Json>("[\\"ab\\"]").unwrap())\n', "unknown pair": '    w.set_metadata("tokenizer.ggml.merges", json.parse<Json>("[\\"x y\\"]").unwrap())\n',
           "kind": '    w.set_metadata("tokenizer.ggml.model", "bert")\n', "pattern": '    w.set_metadata("tokenizer.ggml.pre", "none")\n', "a blank in a token": '    w.set_metadata("tokenizer.ggml.tokens", json.parse<Json>("[\\"a b\\"]").unwrap())\n'}
    body = "fn main() {\n"
    for k, line in bad.items():
        body += "    {\n" + make("qwen2", toks, ms, line).replace("let t = token.Tokenizer.from_gguf(w).unwrap()", 'print(f"%s: {token.Tokenizer.from_gguf(w).err().unwrap().text}")' % k) + "    }\n"
    for t in ["", "[]", "{}", '{"model":{"vocab":{"a":5}}}', '{"model":{"vocab":{"a":"x"}}}', '{"model":{"vocab":{},"merges":[1]}}', '{"added_tokens":[{}]}', '{"model":{"type":"WordPiece"}}']:
        body += "    print(token.Tokenizer.from_json(%s).err().unwrap().text)\n" % rush_str(t)
    got = rush(body + "}\n", "damage")
    if len(got) != len(bad) + 8:
        raise Bad("%d lines" % len(got))
    # tokenizer.json with the same tokens gives the same numbers
    pat = "(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\\r\\n\\p{L}\\p{N}]?\\p{L}+|\\p{N}{1,3}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+"
    j = {"model": {"type": "BPE", "vocab": {t: i for i, t in enumerate(toks)}, "merges": ms}, "added_tokens": [{"id": 257, "content": "<|x|>", "special": True}],
         "pre_tokenizer": {"type": "Sequence", "pretokenizers": [{"type": "Split", "pattern": {"Regex": pat}}, {"type": "ByteLevel", "use_regex": False}]}}
    same("json", rush("fn main() {\n    let t = token.Tokenizer.from_json(%s).unwrap()\n    print(t.encode(\"ab 1234<|x|>\"))\n    print(t.special(\"<|x|>\"))\n}\n" % rush_str(json.dumps(j)), "tokjson"),
         [str([256, 32, 49, 50, 51, 52] + list(b"<|x|>")), "Some(257)"])
    return "%d wrong files refused" % (len(bad) + 8)


if __name__ == "__main__":
    main({"words": words, "merges": merges, "pieces": pieces, "templates": templates, "damage": damage})
