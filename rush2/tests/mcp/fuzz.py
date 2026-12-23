#!/usr/bin/env python3
"""fuzz.py PROGRAM [SEED] [LINES]   damaged messages of a host: bytes changed, cut, doubled, exchanged between messages. The server has to stay,
to answer the next good call, and to write nothing but messages."""
import json
import random
import sys

from world import World


def main():
    seed, lines = int(sys.argv[2]) if len(sys.argv) > 2 else 7, int(sys.argv[3]) if len(sys.argv) > 3 else 1500
    random.seed(seed)
    w = World(sys.argv[1], "fuzz")
    try:
        s = w.start(ask=False, limit=30)
        s.schemas()
        s.loose = True
        P = "io.modelcontextprotocol/"
        meta = {P + "protocolVersion": "2026-07-28", P + "clientCapabilities": {}}
        good = []
        for m, p in (("tools/list", {}), ("tools/call", {"name": "run", "arguments": {"code": "let a = [1, 2]\na", "wait_ms": 100}}), ("tools/call", {"name": "search", "arguments": {"query": "geo | (int) -> int", "limit": 3}}),
                     ("tools/call", {"name": "check", "arguments": {"code": "fn f( { ?x", "tries": ["a", "1 +"]}}), ("tools/call", {"name": "edit", "arguments": {"dry": True, "edits": [{"op": "within", "target": "geo.area", "old": "s", "text": "t"}]}}),
                     ("resources/read", {"uri": "rush://std/fs"}), ("resources/list", {"cursor": ""}), ("completion/complete", {"ref": {"type": "ref/resource", "uri": "rush://std/{module}"}, "argument": {"name": "module", "value": "t"}}),
                     ("prompts/get", {"name": "port", "arguments": {"from": "c", "code": "\u00e9\u2028"}}), ("notifications/cancelled", {"requestId": 3}), ("subscriptions/listen", {"notifications": {"resourceSubscriptions": ["rush://project"]}})):
            good.append(json.dumps({"jsonrpc": "2.0", "id": 1000000 + len(good), "method": m, "params": dict(p, _meta=meta)}, ensure_ascii=False).encode())
        words = [b"null", b"{}", b"[]", b"-1", b"1e999", b"99999999999999999999", b'"\\ud800"', b'"\\u0000"', b"[" * 300, b'{"a":' * 80, b"\xff\xfe", b"true", b'""', b" " * 50, b"\\", b'"']
        for i in range(lines):
            t = bytearray(random.choice(good))
            for _ in range(random.randint(1, 4)):
                how, at = random.randint(0, 5), random.randrange(len(t))
                if how == 0:
                    t[at] = random.randrange(256)
                elif how == 1:
                    del t[at:at + random.randint(1, 30)]
                elif how == 2:
                    t[at:at] = random.choice(words)
                elif how == 3:
                    t[at:at + random.randint(1, 8)] = random.choice(words)
                elif how == 4:
                    o = random.choice(good)
                    k = random.randrange(len(o))
                    t[at:at + 20] = o[k:k + random.randint(1, 60)]
                else:
                    t += t[at:]
                if not t:
                    t = bytearray(b"x")
            # An id that comes twice is no mistake of the server
            s.raw(bytes(t).replace(b"\n", b" ") + b"\n")
            s.answers.clear()
            if i % 100 == 99:
                try:
                    s.pump(0)
                    s.answers.clear()
                    r = s.run("20 + 1")
                    if not w.ok(f"a good call after {i + 1} damaged ones", r.get("value") == 21, r):
                        break
                except Exception as e:
                    w.ok(f"line {i}, seed {seed}", False, repr(e))
                    raise
        s.raw(b'{"jsonrpc": "2.0", "id": 5, "method": "' + b"a" * 20000000 + b'"}\n')
        w.ok("a line of 20 MB", s.run("20 + 1")["value"] == 21)
        w.ok("the end", s.close(15)[0] == 0)
    finally:
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
