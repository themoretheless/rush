#!/usr/bin/env python3
"""check_url.py [COUNT] [SEED]   std/url.rush against Python's quote and unquote, and against the URL class of node (WHATWG)

Addresses that node refuses must be refused; of those that we take, node must see the same scheme, host, port, path, pairs and fragment."""
import ipaddress
import json
import re
import subprocess
import sys
import urllib.parse

from common import arguments, damaged, quote, run

NODE = """
const out = JSON.parse(require("fs").readFileSync(0, "utf8")).map(t => {
  try { const u = new URL(t); return [u.protocol.slice(0, -1), u.hostname, u.port, u.pathname, [...u.searchParams], u.hash.slice(1), u.username + u.password] } catch { return null }
});
console.log(JSON.stringify(out))"""
USUAL = {"http": 80, "ws": 80, "https": 443, "wss": 443}
HEAD = """
fn there(t: str) { print(f"<{url.percent_encode(t)}>") }
fn back(t: str) { print(match url.percent_decode(t) { Ok(s) => f"<{hex.encode(s.bytes())}>", Err(_) => "Err" }) }
fn parts(t: str) {
    let u = match Url.parse(t) { Ok(u) => u, Err(_) => { print("Err"); return } }
    let again = Url.parse(f"{u}").unwrap()
    assert again == u, f"{u}"
    print(f"{u.scheme} {u.host} {u.port} {u.path} {u.query.map(|(k, v)| f"{hex.encode(k.bytes())}={hex.encode(v.bytes())}").collect().join("&")} {u.fragment}")
}"""


def plain(p):
    """A path as written: node takes `.` and `..` away and leaves some characters that we write with %, so both are decoded"""
    return urllib.parse.unquote_to_bytes(p.replace("%2F", "%252F").replace("%2f", "%252F"))


def strict(t):
    """Only texts whose meaning nobody can read in another way: the rules in the head of std/url.rush"""
    if any(c <= " " or c in "\x7f\\" for c in t) or "://" not in t:
        return False
    place = t.split("://", 1)[1]
    for c in "#?/":
        place = place.split(c)[0]
    host = place[:place.index("]") + 1] if "]" in place else place.split(":")[0]
    rest = t.replace("%", "", 0)
    escapes = all(rest[i + 1:i + 3].strip("0123456789abcdefABCDEF") == "" and len(rest[i + 1:i + 3]) == 2 for i, c in enumerate(rest) if c == "%")
    return re.fullmatch(r"[A-Za-z0-9._-]+|\[.*\]", host) and not place.endswith(":0") and "@" not in place and "%" not in host and host.isascii() and escapes and not place.endswith(":")


def main():
    n, rnd = arguments(150)
    cases = []
    letters = "abzAZ09-._~!*'();:@&=+$,/?#[]% \"<>\\^`{|}\n\0é€\U0001f600"
    for i in range(n):
        t = "".join(rnd.choice(letters) for _ in range(rnd.randrange(12)))
        cases.append(("there(%s)" % quote(t), "<%s>" % urllib.parse.quote(t, safe="")))
        for t in (urllib.parse.quote(t, safe=""), "".join(rnd.choice(["%", "a", "4", "%41", "%c3%A9", "%ff", "+", "é"]) for _ in range(rnd.randrange(6)))):
            b = urllib.parse.unquote_to_bytes(t)
            good = all(len(t[k + 1:k + 3]) == 2 and not t[k + 1:k + 3].strip("0123456789abcdefABCDEF") for k, c in enumerate(t) if c == "%")
            try:
                b.decode()
            except UnicodeDecodeError:
                good = False
            cases.append(("back(%s)" % quote(t), "<%s>" % b.hex() if good else "Err"))
    texts = []
    for i in range(3 * n):
        host = rnd.choice(["a.org", "Example.COM", "x-y.z1.net", "localhost", "127.0.0.1", "[::1]", "[2001:db8::a:1]", "1.2.3", "0x10", "8.8.8.8", "[1:2:3:4:5:6:7:8]", "a.org."])
        t = rnd.choice(["http", "https", "HTTPS", "ws", "wss"]) + "://" + host + rnd.choice(["", "", ":80", ":443", ":8080", ":0", ":70000"])
        t += rnd.choice(["", "/", "/a/b", "/a%20b/%C3%A9;x=1", "/~u/$(1)", "/é", "/a//b"]) + rnd.choice(["", "?", "?a=1&b=2", "?q=a+b%26c&&d", "?x==1&%C3%A9=ü", "?a=/?:@"]) + rnd.choice(["", "#", "#top", "#a?b/c", "#%41"])
        if rnd.random() < .6:
            t = "".join(chr(c & 127) for c in damaged(t.encode(), rnd))
        if t.split(":")[0].lower() in USUAL or "://" not in t:                      # node reads the hosts of unknown schemes by other rules
            texts.append(t)
    seen = json.loads(subprocess.run(["node", "-e", NODE], input=json.dumps(texts), capture_output=True, text=True, check=True).stdout)
    taken = 0
    for t, u in zip(texts, seen):
        want = "Err"
        if u and u[0] in USUAL and not u[6] and strict(t):
            host = t.split("://", 1)[1]
            for c in "#?/":
                host = host.split(c)[0]
            host = (host[:host.index("]") + 1] if "]" in host else host.split(":")[0]).lower()
            pairs = "&".join("%s=%s" % (k.encode().hex(), v.encode().hex()) for k, v in u[4])
            # Node writes addresses in another way (127.1 as 127.0.0.1): then ours must have been refused. Bytes that are no UTF-8 become U+FFFD there
            if host[0] == "[" and u[1][0] == "[" and ipaddress.ip_address(host[1:-1]) == ipaddress.ip_address(u[1][1:-1]):
                u[1] = host                                                         # node writes the shortest form
            if host.strip(".") and ".." not in host and host == u[1] and "\ufffd" not in json.dumps(u[4], ensure_ascii=False):
                want = [u[0], u[1], str(int(u[2] or USUAL[u[0]])), u[3], pairs, u[5]]
        cases.append(("parts(%s)" % quote(t), want))
        taken += want != "Err"
    # Paths and fragments may differ in what is written with %; everything else is compared as text
    fixed = []
    for s, want in cases:
        fixed.append((s, want if isinstance(want, str) else None, want))
    got, err = run(HEAD + "\nfn main() {\n    " + "\n    ".join(c[0] for c in fixed) + "\n}\n")
    wrong = 0
    for (s, text, want), g in zip(fixed, got):
        if text is None:
            p = g.split(" ")
            ok = len(p) == 6 and p[:3] == want[:3] and p[4] == want[4] and plain(p[5]) == plain(want[5]) and (plain(p[3]) == plain(want[3]) or "." in p[3] or "%2e" in p[3].lower())
        else:
            ok = g == text
        if not ok:
            wrong += 1
            if wrong < 12:
                print("%s\n   gave %s\n   not  %s" % (s, g, want))
    if len(got) != len(fixed):
        print("url: %d answers of %d %s" % (len(got), len(fixed), err[-500:]))
        wrong += 1
    print("url: %d cases, %d addresses taken, %d wrong" % (len(fixed), taken, wrong))
    return bool(wrong)


sys.exit(main())
