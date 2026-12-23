#!/usr/bin/env python3
"""talk.py PROGRAM   complete conversations in both revisions of the protocol, message by message. The numbers are those of the checklist of the
protocol: one line per message, versions, codes of errors, lists, pages, progress, cancellation, subscriptions, questions, both forms of results."""
import json
import os
import re
import sys

from world import NEW, OLD, ROOT, World, write

P = "io.modelcontextprotocol/"
INFO = {P + "serverInfo": {"name": "rush", "title": "Rush toolchain", "version": "2.0.0"}}


def raw(s, text):
    """A line as it is; returns the next answer."""
    s.answers.clear()
    s.raw(text if isinstance(text, bytes) else text.encode() + b"\n")
    while not s.answers:
        s.pump(5)
    return s.answers.popitem()[1]


def facts(w, s):
    """What both revisions have to say about themselves."""
    tools = s.request("tools/list")
    names = [t["name"] for t in tools["tools"]]
    w.ok("10 the tools, in a fixed order", names == ["search", "run", "check", "edit", "test", "prove"] and s.request("tools/list") == tools, names)
    for t in tools["tools"]:
        n = t["name"]
        w.ok(f"13 {n}: name, title and description", re.fullmatch(r"[A-Za-z0-9_.-]{1,128}", n) and t["title"] and 100 < len(t["description"]) <= 4096, len(t["description"]))
        w.ok(f"13 {n}: schemas", t["inputSchema"]["type"] == "object" and t["inputSchema"]["additionalProperties"] is False and t["outputSchema"]["type"] == "object" and "$ref" not in json.dumps(t))
        w.ok(f"{n}: what it does", set(t["annotations"]) == {"readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint"} and t["annotations"]["readOnlyHint"] is (n in ("search", "check", "test", "prove")), t["annotations"])
    return tools["tools"]


def card(w, text, tools):
    """The card stands in the places a host shows by itself, each cut at 4,096 characters: every part once."""
    everything = "\n".join([text] + [t["description"] for t in tools]) + "\n"
    w.ok("the instructions fit", 1000 < len(text) <= 4096, len(text))
    lines = [x for x in open(f"{ROOT}/spec/card.md").read().splitlines() if len(x) > 6 and not x.startswith("# ") and not x.startswith("| ---") and "| write |" not in x and "is not sure" not in x]
    lost = [x[:60] for x in lines[:-1] if everything.count(x + "\n") != 1]
    w.ok("every part of the card once", not lost, lost)


def newer(w):
    s = w.start()
    d = s.request("server/discover")
    w.ok("6 discover", d["supportedVersions"] == [NEW, OLD] and d["capabilities"] == {"tools": {}, "resources": {"subscribe": True}, "prompts": {}, "completions": {}} and d["_meta"] == INFO, {**d, "instructions": 0})
    w.ok("7 12 every result", d["resultType"] == "complete" and d["ttlMs"] > 0 and d["cacheScope"] == "public")
    tools = facts(w, s)
    card(w, d["instructions"], tools)
    for m in ("tools/list", "resources/list", "resources/templates/list", "prompts/list"):
        r = s.request(m)
        w.ok(f"12 {m}", r["resultType"] == "complete" and r["ttlMs"] >= 0 and r["cacheScope"] in ("public", "private") and r["_meta"] == INFO, r)
        # 11: pages
        seen, cursor = [], None
        key = m.split("/")[-2] if not m.endswith("templates/list") else "resourceTemplates"
        for _ in range(100):
            page = s.request(m, {"cursor": cursor} if cursor is not None else {})
            seen += page[key]
            cursor = page.get("nextCursor")
            if cursor is None:
                break
        w.ok(f"11 {m}: pages", cursor is None and seen == r[key] if "nextCursor" not in r else len(seen) > len(r[key]))
        w.ok(f"11 {m}: a cursor that is none", s.error(m, {"cursor": "no-such-place"})["code"] == -32602 and s.error(m, {"cursor": 7})["code"] == -32602)

    # Requests that are not right
    e = raw(s, '{"jsonrpc": "2.0", "id": 900, "method": "tools/list", "params": {}}')
    w.ok("4 without the facts of a request", e["error"]["code"] in (-32602, -32600) and e["id"] == 900, e)
    e = raw(s, json.dumps({"jsonrpc": "2.0", "id": 901, "method": "tools/list", "params": {"_meta": {P + "protocolVersion": NEW}}}))
    w.ok("4 without the abilities", e["error"]["code"] == -32602, e)
    e = raw(s, json.dumps({"jsonrpc": "2.0", "id": 902, "method": "server/discover", "params": {"_meta": {P + "protocolVersion": "2027-03-30", P + "clientCapabilities": {}}}}))
    w.ok("5 a version we do not speak", e["error"]["code"] == -32022 and e["error"]["data"] == {"supported": [NEW, OLD], "requested": "2027-03-30"}, e)
    for text, code, rid in (('{"jsonrpc": "2.0", "id": 1', -32700, None), ("[]", -32600, None), ('[{"jsonrpc": "2.0", "id": 1, "method": "ping"}]', -32600, None), ("17", -32600, None), ('{"id": 903, "method": "ping"}', -32600, 903),
                            ('{"jsonrpc": "2.0", "id": 904}', -32600, 904), ('{"jsonrpc": "2.0", "id": 905, "method": 5}', -32600, 905), (b'{"jsonrpc": "2.0", "id": 906, "method": "\xff"}\n', -32700, None),
                            ('{"jsonrpc": "1.0", "id": 907, "method": "ping"}', -32600, 907), ('{"jsonrpc": "2.0", "id": {"a": 1}, "method": "ping"}', -32600, None)):
        e = raw(s, text)
        w.ok(f"1 {text!r}", e.get("error", {}).get("code") == code and e["id"] == rid, e)
    w.ok("unknown method", s.error("nothing/here")["code"] == -32601)
    e = s.error("tools/call", {"name": "compile", "arguments": {}})
    w.ok("14 unknown tool", e == {"code": -32602, "message": "Unknown tool: compile"}, e)
    for args, word in (({}, "code"), ({"code": 5}, "text"), ({"code": "1", "sesion": "x"}, "session"), ({"code": "1", "session": "s_0000000000"}, "s_0000000000"), ({"code": "1", "wait_ms": "soon"}, "wait_ms"), ({"code": "1", "allow": "x"}, "allow")):
        r = s.tool("run", args)
        w.ok(f"14 bad arguments {args}", word in r.get("error", ""), r)
    w.ok("ids may be texts", s.end(s.begin("prompts/list", rid="p-1"))["id"] == "p-1")

    # A call: both forms of the result, progress only for those who want it
    del s.notes[:]
    r = s.run("let xs = [1, 2, 3]\nxs.len() * 2")
    sid = r["session"]
    w.ok("a result", r["status"] == "ok" and r["value"] == 6 and r["type"] == "int" and re.fullmatch(r"s_[a-z0-9]{10}", sid) and r["cost"]["compile_us"] >= 0, r)
    w.ok("its text says the same", s.text.startswith("ok 6 : int\n") and f"session {sid}" in s.text, s.text)
    w.ok("16 no progress", not s.notes, s.notes)
    m = s.end(s.begin("tools/call", {"name": "run", "arguments": {"code": "1"}}, meta={"progressToken": "p2"}))
    steps = [n["params"]["progress"] for n in s.notes if n["method"] == "notifications/progress" and n["params"]["progressToken"] == "p2"]
    w.ok("16 progress grows", steps and steps == sorted(set(steps)) and "result" in m, s.notes)
    w.ok("15 a mistake is a result", s.run("1 +")["status"] == "rejected" and s.run("let zs = [1]\nzs[5]")["status"] == "trap")
    w.ok("24 long numbers are texts", s.run("9007199254740993")["value"] in ("9007199254740993", 9007199254740993))
    s.note("notifications/cancelled", {"requestId": 12345, "reason": "too late"})
    s.note("notifications/cancelled", {})
    s.note("notifications/nothing", {"x": 1})
    w.ok("17 late and strange notifications are passed over", s.run("2")["value"] == 2)

    # Resources
    listed = s.request("resources/list")["resources"]
    for x in listed:
        r = s.end(s.begin("resources/read", {"uri": x["uri"]}))
        c = r.get("result", {}).get("contents", [{}])[0]
        w.ok(f"resource {x['uri']}", c.get("uri") == x["uri"] and c.get("mimeType") and len(c.get("text", "")) > 40 and x["title"] and x["name"], str(r)[:200])
    e = s.error("resources/read", {"uri": "rush://diag/E9999"})
    w.ok("no such resource", e == {"code": -32602, "message": "Resource not found", "data": {"uri": "rush://diag/E9999"}}, e)
    for uri in ("", "rush://", "rush://std/../../rush.toml", "file:///etc/hosts", "rush://def/", "rush://std/" + "a" * 5000, "rush://session/x", "rush://run/x/out", "rush://run//", 5, None):
        w.ok(f"no resource {str(uri)[:40]}", s.error("resources/read", {"uri": uri})["code"] == -32602)
    text = s.request("resources/read", {"uri": f"rush://session/{sid}"})["contents"][0]["text"]
    w.ok("the cells of a session", "let xs = [1, 2, 3]" in text, text)
    r = s.request("resources/read", {"uri": "rush://std/fs"})
    w.ok("a module of the library", "fn read_text" in r["contents"][0]["text"])
    r = s.tool("search", {"query": "geo.area", "detail": "body"})
    res = [c["resource"] for c in s.content if c["type"] == "resource"]
    w.ok("source comes as a resource", r["hits"][0]["src"] == "rush://def/geo.area" and res[0]["uri"] == "rush://def/geo.area" and "pub fn area" in res[0]["text"] and re.fullmatch(r"[0-9a-f]{12}", r["hits"][0]["hash"]), [r, res])
    w.ok("and can be read again", s.request("resources/read", {"uri": "rush://def/geo.area"})["contents"][0]["text"] == res[0]["text"])

    # Prompts and completion
    for p in s.request("prompts/list")["prompts"]:
        need = {a["name"]: "geo.area" for a in p.get("arguments", []) if a["required"]}
        r = s.request("prompts/get", {"name": p["name"], "arguments": need})
        w.ok(f"prompt {p['name']}", r["messages"][0]["role"] == "user" and r["messages"][0]["content"]["type"] == "text" and (not need or "geo.area" in r["messages"][0]["content"]["text"]), r)
        if need:
            w.ok(f"prompt {p['name']} without arguments", s.error("prompts/get", {"name": p["name"]})["code"] == -32602)
    w.ok("no such prompt", s.error("prompts/get", {"name": "x"})["code"] == -32602)
    ref = {"type": "ref/resource", "uri": "rush://std/{module}"}
    r = s.request("completion/complete", {"ref": ref, "argument": {"name": "module", "value": "te"}, "context": {"arguments": {}}})
    w.ok("23 completion", r["completion"] == {"values": ["tensor", "term"], "total": 2, "hasMore": False}, r)
    for q, some in (({"ref": {"type": "ref/resource", "uri": "rush://def/{name}"}, "argument": {"name": "name", "value": "geo."}}, "geo.area"), ({"ref": {"type": "ref/prompt", "name": "port"}, "argument": {"name": "from", "value": "c"}}, "cuda"),
                    ({"ref": {"type": "ref/resource", "uri": "rush://session/{id}"}, "argument": {"name": "id", "value": "s_"}}, sid)):
        c = s.request("completion/complete", q)["completion"]
        w.ok(f"23 completion of {q['argument']}", some in c["values"] and len(c["values"]) <= 100 and c["total"] >= len(c["values"]) and isinstance(c["hasMore"], bool), c)
    for q in ({}, {"ref": {"type": "x"}, "argument": {"name": "a", "value": ""}}, {"ref": ref}, {"ref": ref, "argument": {"name": "module"}}, {"ref": ref, "argument": {"name": "module", "value": 5}}):
        m = s.end(s.begin("completion/complete", q))
        w.ok(f"no completion {q}", m.get("error", {}).get("code") == -32602 or m["result"]["completion"]["values"] == [], m)

    # Subscriptions
    del s.notes[:]
    lid = s.begin("subscriptions/listen", {"notifications": {"toolsListChanged": True, "resourcesListChanged": True, "promptsListChanged": False, "resourceSubscriptions": ["rush://project", "rush://nothing/at/all"]}}, rid="listen-1")
    s.run("1")
    first = s.notes[0] if s.notes else {}
    w.ok("18 the first message agrees", first.get("method") == "notifications/subscriptions/acknowledged" and first["params"]["_meta"] == {P + "subscriptionId": "listen-1"} and "rush://project" in first["params"]["notifications"]["resourceSubscriptions"], s.notes)
    s.grant = "once"
    r = s.tool("edit", {"edits": [{"op": "insert", "target": "geo.rush", "text": "fn twice(n: int) -> int { n * 2 }"}]})
    w.ok("an edit", r["status"] == "applied", r)
    s.grant = "no"
    s.run("1")
    told = [n for n in s.notes[1:] if n["method"] == "notifications/resources/updated"]
    w.ok("18 the project has changed", told and told[0]["params"] == {"uri": "rush://project", "_meta": {P + "subscriptionId": "listen-1"}} and not [n for n in s.notes[1:] if n["method"] not in ("notifications/resources/updated", "notifications/resources/list_changed")], s.notes)
    s.note("notifications/cancelled", {"requestId": lid})
    s.run("1")
    w.ok("17 18 nothing for a subscription that was ended", lid not in s.answers, s.answers)
    n = len(s.notes)
    write(f"{w.proj}/geo.rush", "/// The area of a square.\npub fn area(s: int) -> int { s * s }\n\ntest \"area\" { assert area(3) == 9 }\n")
    s.run("1")
    w.ok("18 nothing more after it", len(s.notes) == n, s.notes[n:])

    # 19: a question and its answer, field by field
    code = 'fs.write_text("note.txt", "x")'
    q = s.request("tools/call", {"name": "run", "arguments": {"code": code}})
    ask = q["inputRequests"]["grant"]
    w.ok("19 a question", q["resultType"] == "input_required" and "ttlMs" not in q and ask["method"] == "elicitation/create" and ask["params"]["mode"] == "form" and "note.txt" in ask["params"]["message"], q)
    prop = ask["params"]["requestedSchema"]["properties"]["grant"]
    w.ok("20 it asks for a choice, never for a secret", ask["params"]["requestedSchema"]["required"] == ["grant"] and prop["enum"][0] == "no" and prop["default"] == "no" and set(prop) <= {"type", "title", "enum", "default", "description"}, prop)
    r = s.request("tools/call", {"name": "run", "arguments": {"code": code}, "inputResponses": {"grant": {"action": "accept", "content": {"grant": "once"}}}, "requestState": q["requestState"]})
    w.ok("19 the answer", r["structuredContent"]["status"] == "ok" and r["structuredContent"]["did"] == ["wrote note.txt (1 bytes)"] and os.path.exists(f"{w.proj}/note.txt"), r)
    s.ask = False
    r = s.request("tools/call", {"name": "run", "arguments": {"code": code}})
    w.ok("9 a client that cannot ask", r["structuredContent"]["status"] == "denied" and r["structuredContent"]["needs"] == ["fs.write:note.txt"] and "rush allow fs.write:note.txt" in r["content"][0]["text"], r)
    s.ask = True
    w.ok("3 no request to the host", all("id" not in n for n in s.notes))
    status, _ = s.close()
    w.ok("2 the end", status == 0)


def older(w):
    s = w.start(era=OLD)
    h = s.hello
    w.ok("25 the handshake", h["protocolVersion"] == OLD and h["serverInfo"] == INFO[P + "serverInfo"] and h["capabilities"] == {"tools": {}, "resources": {"subscribe": True}, "prompts": {}, "completions": {}, "logging": {}}, {**h, "instructions": 0})
    tools = facts(w, s)
    card(w, h["instructions"], tools)
    w.ok("ping", s.request("ping") == {})
    w.ok("the kind of log", s.request("logging/setLevel", {"level": "warning"}) == {} and s.error("logging/setLevel", {"level": "loud"})["code"] == -32602)
    for m in ("tools/list", "resources/list", "resources/templates/list", "prompts/list"):
        r = s.request(m)
        w.ok(f"no fields of the newer revision in {m}", not {"resultType", "ttlMs", "cacheScope"} & set(r), r)
    r = s.request("tools/call", {"name": "run", "arguments": {"code": "1 + 1"}})
    w.ok("a call", r["structuredContent"]["value"] == 2 and r["isError"] is False and "resultType" not in r, r)
    w.ok("resources, prompts, completion", s.request("resources/read", {"uri": "rush://card"})["contents"][0]["text"] and s.request("prompts/get", {"name": "debug", "arguments": {"problem": "x"}})["messages"]
         and s.request("completion/complete", {"ref": {"type": "ref/resource", "uri": "rush://std/{module}"}, "argument": {"name": "module", "value": "te"}})["completion"]["total"] == 2)
    # The question is a request of the server here
    s.grant = "once"
    r = s.run('fs.write_text("old.txt", "x")')
    q = s.asked[-1]
    w.ok("a question", r["status"] == "ok" and q["method"] == "elicitation/create" and q["params"]["mode"] == "form" and "old.txt" in q["params"]["message"] and isinstance(q["id"], (str, int)), [r, q])
    s.grant = "no"
    r = s.run('fs.write_text("old2.txt", "x")')
    w.ok("no", r["status"] == "denied" and not os.path.exists(f"{w.proj}/old2.txt"), r)
    # Resources that are watched
    w.ok("watch", s.request("resources/subscribe", {"uri": "rush://project"}) == {})
    del s.notes[:]
    s.grant = "once"
    s.tool("edit", {"edits": [{"op": "insert", "target": "geo.rush", "text": "fn thrice(n: int) -> int { n * 3 }"}]})
    s.grant = "no"
    s.request("ping")
    w.ok("the project has changed", [n["params"] for n in s.notes if n["method"] == "notifications/resources/updated"] == [{"uri": "rush://project"}], s.notes)
    w.ok("not any more", s.request("resources/unsubscribe", {"uri": "rush://project"}) == {})
    r = s.begin("tools/call", {"name": "run", "arguments": {"code": "1"}}, meta={"progressToken": 7})
    s.end(r)
    steps = [n["params"]["progress"] for n in s.notes if n["method"] == "notifications/progress"]
    w.ok("progress", steps == sorted(set(steps)) and steps, s.notes)
    w.ok("the end", s.close()[0] == 0)
    # A client that asks for a version nobody knows, and one that cannot be asked
    for v, caps in (("1999-01-01", {}), ("2025-06-18", {"elicitation": {}})):
        s = w.start()
        r = s.end(s.begin("initialize", {"protocolVersion": v, "capabilities": caps, "clientInfo": {"name": "x", "version": "0"}}))["result"]
        w.ok(f"25 {v}", r["protocolVersion"] == (v if v == "2025-06-18" else OLD), r)
        s.era = OLD
        s.note("notifications/initialized")
        r = s.run('fs.write_text("old3.txt", "x")')
        w.ok(f"questions for {caps}", r["status"] == "denied" and bool(s.asked) == bool(caps), [r, s.asked])
        s.close()


def main():
    w = World(sys.argv[1], "talk")
    try:
        newer(w)
        older(w)
    finally:
        bad = w.end()
    return bad


sys.exit(main())
