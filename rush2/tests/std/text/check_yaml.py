#!/usr/bin/env python3
"""check_yaml.py [COUNT] [SEED]   std/yaml.rush against the YAML reader of the system (libyaml in /usr/bin/ruby)

Ruby gives the tree with every text as it is and says which ones stood in quotes; what a plain text means is decided here by the core schema of
YAML 1.2. Random documents in all styles, half of them damaged: what both read must be equal, and nothing that Ruby refuses may be read, except for the
things of the list ALLOWED. What we refuse and Ruby reads is counted; for texts that are not damaged it has to be on the list REFUSED. The way back:
what we write is read by Ruby as the same value"""
import json
import re
import subprocess
import sys

from common import arguments, damaged, quote, run

RUBY = r"""
require 'yaml'; require 'json'
def tree(n, names)
  r = case n
  when Psych::Nodes::Scalar then n.quoted || n.style > 1 || (n.tag && n.tag =~ /str\z/) ? ["s", n.value] : ["p", n.value]
  when Psych::Nodes::Sequence then ["l", n.children.map { |c| tree(c, names) }]
  when Psych::Nodes::Mapping then ["m", n.children.each_slice(2).map { |k, v| [tree(k, names), tree(v, names)] }]
  when Psych::Nodes::Alias then names[n.anchor] || raise("no name")
  end
  names[n.anchor] = r if !n.is_a?(Psych::Nodes::Alias) && n.anchor
  r
end
puts JSON.dump(JSON.parse(STDIN.read).map { |t|
  begin
    s = Psych.parse_stream(t)
    s.children.size > 1 ? "many" : s.children.empty? ? ["p", ""] : tree(s.children[0].children[0], {})
  rescue Exception => e
    "Err " + e.message[0, 200]
  end
})
"""


class Bad(ValueError):
    pass


def plain(s):
    if s in ("", "~", "null", "Null", "NULL") or re.fullmatch(r"[-+]?\.(inf|Inf|INF)|\.(nan|NaN|NAN)", s):
        return None
    if s in ("true", "True", "TRUE", "false", "False", "FALSE"):
        return s.lower() == "true"
    if re.fullmatch(r"[-+]?[0-9]+", s, re.ASCII):
        return int(s)
    if re.fullmatch(r"0x[0-9a-fA-F]+", s) or re.fullmatch("0o[0-7]+", s):
        return int(s, 0) if int(s, 0) < 2 ** 64 else s
    if re.fullmatch(r"[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?", s, re.ASCII):
        return float(s)
    return s


def value(n):
    if n[0] == "s":
        return n[1]
    if n[0] == "p":
        return plain(n[1])
    if n[0] == "l":
        return [value(x) for x in n[1]]
    out = {}
    for k, v in n[1]:
        if k[0] not in "sp" or k[1] in out:
            raise Bad
        out[k[1]] = value(v)
    return out


WORDS = ["a", "b c", "yes", "12", "-3", "1.5", "0x1F", "null", "~", "true", "x:y", "a#b", "http://a.org", "-x", "1e3", "é ü", "2026-05-17", "?x", "v1.2.3", "a, b", "it's", "[x", "-"]


def scalar(rnd, d, flow=False):
    k = rnd.randrange(8)
    w = rnd.choice(WORDS[:-3] if flow else WORDS[:-2])
    if flow and k < 5:
        w = rnd.choice(["a", "b c", "12", "1.5", "true", "x-y", "http://a"])
    pad = "\n" + " " * (d + rnd.choice([1, 2, 4]))
    if k == 5:
        return "'" + w.replace("'", "''") + rnd.choice(["", pad + "more", " "]) + "'"
    if k == 6:
        return '"' + w + rnd.choice(["", "\\n", "\\u00e9", pad + "more", "\\" + pad + "x", "\n" + pad + "y"]) + '"'
    if k == 7 and not flow:
        return w + pad + "and more"
    return w


def flow(rnd, d, deep=0):
    k = rnd.randrange(4 if deep < 2 else 2)
    if k < 2:
        return scalar(rnd, d, True)
    gap = rnd.choice(["", " ", "\n" + " " * (d + 2), " # c\n" + " " * (d + 1)])
    if k == 2:
        return "[" + gap + ("," + rnd.choice([" ", gap or " "])).join(flow(rnd, d, deep + 1) for _ in range(rnd.randrange(4))) + gap + "]"
    return "{" + gap + ", ".join(rnd.choice(["%s: ", '"%s": ', '"%s":']) % x + flow(rnd, d, deep + 1) for x in "xyz"[:rnd.randrange(4)]) + gap + "}"


def block(rnd, d):
    lines = [rnd.choice(["one", "two  ", "", "  deep", "# no", "a: b", "\ttab" if rnd.random() < .2 else "t"]) for _ in range(rnd.randrange(5))]
    lines = [rnd.choice(["first", "x"])] + lines
    pad = " " * (d + rnd.choice([1, 2, 3]))
    return rnd.choice("|>") + rnd.choice(["", "", "-", "+"]) + rnd.choice(["", " # c"]) + "\n" + "\n".join(pad + l if l else rnd.choice(["", " "]) for l in lines)


def node(rnd, d, deep):
    """Gives the text of a value whose first line begins behind `key:` or `-`; d: the column of that key"""
    k = rnd.randrange(12 if deep < 3 else 7)
    mark = rnd.choice(["&n ", "!!str ", ""]) if rnd.random() < .1 else ""
    if k < 4:
        return " " + mark + scalar(rnd, d) + rnd.choice(["", "", " # note"]) + "\n"
    if k == 4:
        return rnd.choice(["", " # nothing"]) + "\n"
    if k == 5:
        return " " + flow(rnd, d) + "\n"
    if k == 6:
        return " " + block(rnd, d) + "\n"
    c = d + rnd.choice([1, 2, 4])
    return rnd.choice(["", " # c", " &m" if rnd.random() < .2 else ""]) + "\n" + rnd.choice(["", "\n", " " * c + "# c\n"]) + many(rnd, c, deep + 1)


def many(rnd, c, deep):
    out = ""
    if rnd.random() < .4:
        for _ in range(rnd.randrange(1, 4)):
            if rnd.random() < .2 and deep < 3:
                out += " " * c + "- " + many(rnd, c + 2, deep + 1)[c + 2:]
            else:
                out += " " * c + "-" + node(rnd, c, deep)
        return out
    for key in rnd.sample(["a", "key", "b c", '"q"', "'s'", "x-1", "7", "é", "u:v"], rnd.randrange(1, 4)):
        out += " " * c + key + rnd.choice(["", "", " "]) + ":" + node(rnd, c, deep)
    return out


REFUSED = r"tab|inside of brackets|one document|not known|begin with|with `\?`|anchors|key and a colon|, or `|expected|too far|twice|list behind|second key|behind the end|unknown character|nothing closes|an empty line with|control character"


def main():
    n, rnd = arguments(150)
    texts = [rnd.choice(["", "", "---\n", "# head\n"]) + many(rnd, 0, 0) for _ in range(2 * n)]
    texts = [t if i % 2 == 0 else damaged(t.encode(), rnd).decode("utf-8", "replace").replace("\0", "") for i, t in enumerate(texts)]
    trees = json.loads(subprocess.run(["/usr/bin/ruby", "-E", "UTF-8", "-e", RUBY], input=json.dumps(texts), capture_output=True, text=True, check=True).stdout)

    def some(d=0):
        k = rnd.randrange(8 if d < 4 else 5)
        if k > 6:
            return [some(d + 1) for _ in range(rnd.randrange(4))]
        if k > 4:
            return {rnd.choice(["a", "b c", "yes", "1", "x: y", "", "#"]): some(d + 1) for _ in range(rnd.randrange(4))}
        return rnd.choice(["", " a", "a ", "no", "12", "x\ny", "- a", "a: b", "ü", "\t", "/a/b c", 5, -2.5, True, None, "null", "'"])
    values = [some() for _ in range(n)]
    calls = ["read(%s)" % quote(t) for t in texts] + ["write(%s)" % quote(json.dumps(v)) for v in values]
    got, err = run("""fn read(t: str) { print(match yaml.parse(t) { Ok(j) => json.stringify(j), Err(e) => f"Err {e.text}" }) }
fn write(t: str) { print(json.stringify(yaml.stringify(json.parse(t).unwrap()))) }
fn main() {
    """ + "\n    ".join(calls) + "\n}\n")
    wrong = int(len(got) != len(calls))
    if wrong:
        print(len(got), len(calls), calls[min(len(got), len(calls) - 1)][:400], err[-500:])
    read = strict = 0
    back = json.loads(subprocess.run(["/usr/bin/ruby", "-E", "UTF-8", "-e", RUBY], input=json.dumps([json.loads(g) for g in got[2 * n:]]), capture_output=True, text=True, check=True).stdout)
    for i, (c, g) in enumerate(zip(calls, got)):
        try:
            t = trees[i] if i < 2 * n else back[i - 2 * n]
            want = t if isinstance(t, str) else value(t)
        except Bad:
            want = "Err"
        if i >= 2 * n:
            ok = want == values[i - 2 * n]
        elif g.startswith("Err"):
            ok = isinstance(t, str) or want == "Err" or bool(re.search(REFUSED, g)) and (i % 2 == 1 or re.search("begin with `[?:]`", g))
            strict += not isinstance(t, str) and want != "Err"
        else:
            read += 1
            # libyaml reads no colon inside of a plain text between brackets, YAML 1.2 does; it wants no blank in front of the colon of a long key
            ok = json.loads(g) == want and not isinstance(t, str) or isinstance(t, str) and "unexpected ':'" in t
        if not ok:
            wrong += 1
            if wrong < 7:
                print("%s\n   gave %s\n   not  %s" % (c[:600], g[:400], json.dumps(want, ensure_ascii=False)[:400]))
    print("yaml: %d cases, %d texts read, %d that only Ruby reads, %d wrong" % (len(calls), read, strict, wrong))
    return bool(wrong)


sys.exit(main())
