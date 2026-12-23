#!/usr/bin/env python3
"""check_base64.py [COUNT] [SEED]   std/base64.rush against Python's base64; a text is right when encoding what it means gives it back"""
import base64
import re
import sys

from common import arguments, bytes_of, compare, damaged, quote


def meaning(t):
    """The bytes of a text that one of the two encoders can have written, with or without its `=`; else None"""
    if not re.fullmatch(r"[A-Za-z0-9+/_-]*={0,2}", t):
        return None
    plain, fill = t.rstrip("="), len(t) - len(t.rstrip("="))
    if len(plain) % 4 == 1 or fill and len(t) % 4:
        return None
    plain = plain.replace("-", "+").replace("_", "/")
    b = base64.b64decode(plain + "=" * (-len(plain) % 4))
    return b if base64.b64encode(b).decode().rstrip("=") == plain else None


def main():
    n, rnd = arguments(300)
    cases = []
    for i in range(n):
        b = rnd.randbytes(i if i < 40 else rnd.randrange(80))
        usual, url = base64.b64encode(b).decode(), base64.urlsafe_b64encode(b).decode().rstrip("=")
        cases.append(("both(%s)" % bytes_of(b), "<%s> <%s>" % (usual, url)))
        t = damaged(rnd.choice([usual, url]).encode(), rnd)
        for t in (usual, url, t.decode("latin-1") if rnd.random() < .3 else "".join(chr(c & 127) for c in t)):
            m = meaning(t)
            cases.append(("back(%s)" % quote(t), "Err" if m is None else "<%s>" % m.hex()))
    head = """
fn both(b: [u8]) { print(f"<{base64.encode(b)}> <{base64.encode(b, url: true)}>") }
fn back(t: str) { print(match base64.decode(t) { Ok(b) => f"<{hex.encode(b)}>", Err(_) => "Err" }) }"""
    return bool(compare("base64", head, cases))


sys.exit(main())
