#!/usr/bin/env python3
"""check_html.py [COUNT] [SEED]   std/html.rush, read by Python's html.parser: whatever the values are, the tags are those of the template, texts and
attributes give the values back, and a value in a script is JSON that cannot end it"""
import json
import sys
from html.parser import HTMLParser

from common import arguments, quote, run

PIECES = ["<", ">", '"', "'", "&", "</script>", "<script>", "-->", "<!--", "javascript:", "a", " ", "\n", "=", "/", "http://a.org/?a=1&b=2", "é", "&lt;", "&amp", "\\", "\u2028", "]]>", "onerror=x"]
HEAD = """fn page(a: str, b: str, c: str, d: str) {
    print(json.stringify(html.format(f"<h1 title=\\"{a}\\" class='x {b}'>{c}</h1><a href=\\"{d}\\" onclick='go({a})'>{b}</a><script>let v = [{c}, {d}];</script><p>{a}</p>").text))
}"""


class Reader(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.seen = []

    def handle_starttag(self, tag, attrs):
        self.seen.append((tag, attrs))

    def handle_endtag(self, tag):
        self.seen.append("/" + tag)

    def handle_data(self, data):
        if self.seen and isinstance(self.seen[-1], list):
            self.seen[-1][0] += data
        else:
            self.seen.append([data])

    def handle_comment(self, data):
        self.seen.append("comment")


def main():
    n, rnd = arguments(100)
    cases = [tuple("".join(rnd.choice(PIECES) for _ in range(rnd.randrange(5))) for _ in range(4)) for _ in range(n)]
    got, err = run(HEAD + "\nfn main() {\n    " + "\n    ".join("page(%s)" % ", ".join(quote(x) for x in c) for c in cases) + "\n}\n")
    wrong = abs(len(got) - n)
    if wrong:
        print(err[-500:])
    for (a, b, c, d), g in zip(cases, got):
        r = Reader()
        r.feed(json.loads(g))
        r.close()
        s = [x for x in r.seen if x != [""]]
        text = lambda t: [[t]] if t else []
        tags = [x for x in s if not isinstance(x, list)]
        ok = [t if isinstance(t, str) else t[0] for t in tags] == ["h1", "/h1", "a", "/a", "script", "/script", "p", "/p"]
        if ok:
            address = "".join(x for x in d if x > " ")
            harmless = ":" not in address or min([address.find(x) for x in "/?#&" if x in address] + [10 ** 9]) < address.index(":") or address.split(":")[0].lower() in ("http", "https", "mailto", "tel")
            at = {x[0]: i for i, x in enumerate(s) if isinstance(x, tuple)}
            script = s[at["script"] + 1][0]
            ok = (s[0][1] == [("title", a), ("class", "x " + b)] and s[1:1 + len(text(c))] == text(c) and tags[2][1] == [("href", d if harmless else "#"), ("onclick", "go(%s)" % json.loads('"x"').replace("x", tags[2][1][1][1][3:-1]))]
                  and json.loads(tags[2][1][1][1][3:-1]) == a and json.loads(script[len("let v = "):-1]) == [c, d] and "\u2028" not in script and s[at["p"] + 1:-1] == text(a))
        if not ok:
            wrong += 1
            if wrong < 6:
                print("page%r\n   gave %s" % ((a, b, c, d), g))
    print("html: %d cases, %d wrong" % (n, wrong))
    return bool(wrong)


sys.exit(main())
