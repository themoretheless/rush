#!/usr/bin/env python3
"""llm.remote against a service that runs here on 127.0.0.1: it keeps what it was asked and answers with recorded streams in pieces of random length.
Checked are the requests as they arrive (headers, roles, tools, schema, thoughts that go back), the order of events, asking again after
429 and 529 with retry-after, no second try for 400, an error inside of a stream, and a connection that ends in the middle."""
import json
import random
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from common import Bad, main, rush


def sse(events, named=True):
    out = ""
    for e in events:
        out += ("event: %s\n" % e["type"] if named and isinstance(e, dict) else "") + "data: %s\n\n" % (e if isinstance(e, str) else json.dumps(e, ensure_ascii=False))
    return out.encode()


def messages(blocks, why, usage=5):
    ev = [{"type": "message_start", "message": {"usage": {"input_tokens": 10, "output_tokens": 1}}}]
    for i, b in enumerate(blocks):
        if b["type"] == "text":
            ev += [{"type": "content_block_start", "index": i, "content_block": {"type": "text", "text": ""}}] + [{"type": "content_block_delta", "index": i, "delta": {"type": "text_delta", "text": c}} for c in b["text"]]
        elif b["type"] == "thinking":
            ev += [{"type": "content_block_start", "index": i, "content_block": {"type": "thinking", "thinking": "", "signature": ""}}, {"type": "content_block_delta", "index": i, "delta": {"type": "thinking_delta", "thinking": b["thinking"]}},
                   {"type": "content_block_delta", "index": i, "delta": {"type": "signature_delta", "signature": b["signature"]}}]
        else:
            ev += [{"type": "content_block_start", "index": i, "content_block": dict(b, input={})}, {"type": "content_block_delta", "index": i, "delta": {"type": "input_json_delta", "partial_json": json.dumps(b["input"])}}]
        ev += [{"type": "content_block_stop", "index": i}, {"type": "ping"}]
    return sse(ev + [{"type": "message_delta", "delta": {"stop_reason": why}, "usage": {"output_tokens": usage}}, {"type": "message_stop"}])


def chunks(deltas, why):
    return sse([{"choices": [{"index": 0, "delta": d}]} for d in deltas] + [{"choices": [{"index": 0, "delta": {}, "finish_reason": why}]}, {"choices": [], "usage": {"prompt_tokens": 10, "completion_tokens": 5}}, "[DONE]"], False)


THOUGHT = {"type": "thinking", "thinking": "hm", "signature": "sig"}
USE = {"type": "tool_use", "id": "t1", "name": "weather", "input": {"city": "Par\u00eds"}}
ANSWERS = {                                                     # path: status, headers, body for each request in turn
    "/tools": [(200, {}, messages([THOUGHT, {"type": "text", "text": "Let me see"}, USE], "tool_use")), (200, {}, messages([{"type": "text", "text": "Rain \u2602"}], "end_turn"))],
    "/again": [(429, {"retry-after": "1"}, b'{"type":"error","error":{"type":"rate_limit_error","message":"slow down"}}'), (529, {"retry-after": "0"}, b"busy"), (200, {}, messages([{"type": "text", "text": "yes"}], "end_turn"))],
    "/wrong": [(400, {}, b'{"error":{"message":"no such model"}}')],
    "/inside": [(200, {}, sse([{"type": "message_start", "message": {}}, {"type": "error", "error": {"type": "overloaded_error", "message": "Overloaded"}}]))],
    "/cut": [(200, {}, messages([{"type": "text", "text": "half"}], "end_turn")[:-60])],
    "/ask": [(200, {}, messages([{"type": "text", "text": '{"number":"17","total":120.5,"note":null}'}], "end_turn"))],
    "/chat": [(200, {}, chunks([{"role": "assistant", "content": ""}, {"tool_calls": [{"index": 0, "id": "c1", "type": "function", "function": {"name": "weather", "arguments": ""}}]},
                                {"tool_calls": [{"index": 0, "function": {"arguments": '{"city":"Rome"}'}}]}], "tool_calls")), (200, {}, chunks([{"content": "Sun"}, {"content": "!"}], "stop"))],
    "/responses": [(200, {}, sse([{"type": "response.output_item.done", "output_index": 0, "item": {"type": "function_call", "call_id": "r1", "name": "weather", "arguments": '{"city":"Oslo"}'}},
                                  {"type": "response.completed", "response": {"usage": {"input_tokens": 10, "output_tokens": 5}}}])),
                   (200, {}, sse([{"type": "response.output_text.delta", "output_index": 0, "delta": "Snow"}, {"type": "response.completed", "response": {"usage": {"input_tokens": 10, "output_tokens": 5}}}]))]}

PROGRAM = r"""
struct Invoice { number: str, total: f64, note: str? }
/// The weather in a city, now
fn weather(city: str) -> String { f"rain in {city}" }

fn speaker(api: llm.Api, path: str) -> llm.Remote { llm.remote(api, "m-1", crypto.Secret.from_text("key-123"), url: f"http://127.0.0.1:PORT{path}") }
fn ask(path: str, api: llm.Api = Messages) -> String {
    let t = tools.Tool(name: "weather", doc: "The weather in a city, now", input: json.schema<Place>(), call: |j| Ok(json.Json.from(weather(json.parse<Place>(json.stringify(j))?.city))))
    mut c = llm.chat(speaker(api, path), system: "Be brief.", tools: [t])
    mut seen = ""
    let r = c.send("How is it?", on: |e| match e { Text(t) => seen += t, Thinking(t) => seen += f"<{t}>", Called(x) => seen += f"[{x.name}]", Answered(x) => seen += f"[{x.text}]", Stopped(w) => seen += f" {w}" })
    match r { Ok(r) => f"{seen} | {r.text} {r.input_tokens} {r.output_tokens} {c.messages.len()}", Err(e) => f"{e.kind} {e.text} {c.messages.len()}" }
}
struct Place { city: str }
fn main() {
    for p in ["/tools", "/again", "/wrong", "/inside", "/cut"] { print(ask(p)) }
    print(ask("/chat", Completions))
    print(ask("/responses", Responses))
    mut c = llm.chat(speaker(Messages, "/ask"))
    let i = c.ask<Invoice>("copy").unwrap()
    print(f"{i.number} {i.total} {i.note is None}")
}
"""


def service():
    asked, rng = {}, random.Random(1)

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["content-length"])))
            mine = asked.setdefault(self.path, [])
            mine.append((dict((k.lower(), v) for k, v in self.headers.items()), body, time.time()))
            status, headers, data = ANSWERS[self.path][len(mine) - 1]
            self.send_response(status)
            for k, v in headers.items():
                self.send_header(k, v)
            self.send_header("transfer-encoding", "chunked")
            self.end_headers()
            i = 0
            while i < len(data):
                n = rng.choice([40, 100, 400, 1500])
                self.wfile.write(b"%x\r\n%s\r\n" % (len(data[i:i + n]), data[i:i + n]))
                self.wfile.flush()
                i += n
            self.wfile.write(b"0\r\n\r\n")
            self.close_connection = True

        def log_message(self, *a):
            pass
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        got = rush(PROGRAM.replace("PORT", str(server.server_port)), "hosted", allow=["net:127.0.0.1:%d" % server.server_port])
    finally:
        server.shutdown()
    want = ["<hm>Let me see[weather][rain in Par\u00eds]Rain \u2602 End | Rain \u2602 20 10 5", "yes End | yes 10 5 3", "Status(400) the service answers 400: no such model 1", "Status(529) the service reports overloaded_error: Overloaded 1",
            "Closed the service ended the answer in the middle 1", "[weather][rain in Rome]Sun! End | Sun! 20 10 5", "[weather][rain in Oslo]Snow End | Snow 20 10 5", "17 120.5 true"]
    if got != want:
        raise Bad("\n".join("%s\n   expected %s" % x for x in zip(got, want) if x[0] != x[1]) or got)

    def check(what, yes):
        if not yes:
            raise Bad("request: " + what)
    h, b, _ = asked["/tools"][0]
    check("headers", h["x-api-key"] == "key-123" and h["content-type"] == "application/json" and "anthropic-version" in h)
    check("body", b["model"] == "m-1" and b["stream"] is True and b["system"] == "Be brief." and b["max_tokens"] == 4096 and b["messages"] == [{"role": "user", "content": [{"type": "text", "text": "How is it?"}]}] and "temperature" not in b)
    check("tools", b["tools"] == [{"name": "weather", "description": "The weather in a city, now", "input_schema": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}])
    b = asked["/tools"][1][1]
    check("what goes back", b["messages"][1] == {"role": "assistant", "content": [THOUGHT, {"type": "text", "text": "Let me see"}, USE]} and b["messages"][2] == {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "t1", "content": "rain in Par\u00eds"}]})
    t = [x[2] for x in asked["/again"]]
    check("the time between tries", t[1] - t[0] >= 1 and len(t) == 3)
    check("no second try", len(asked["/wrong"]) == 1)
    f = asked["/ask"][0][1]["output_config"]["format"]
    check("schema %s" % f, f["schema"]["required"] == ["number", "total", "note"] and f["schema"]["additionalProperties"] is False and "tools" not in asked["/ask"][0][1])
    h, b, _ = asked["/chat"][1]
    check("chat", h["authorization"] == "Bearer key-123" and [m["role"] for m in b["messages"]] == ["system", "user", "assistant", "tool"] and b["messages"][2]["tool_calls"][0]["function"] == {"name": "weather", "arguments": '{"city":"Rome"}'})
    b = asked["/responses"][1][1]
    check("responses", b["instructions"] == "Be brief." and [x.get("type") for x in b["input"]] == [None, "function_call", "function_call_output"] and b["input"][2]["output"] == "rain in Oslo")
    return "%d requests of three kinds, answers in pieces of random length" % sum(map(len, asked.values()))


if __name__ == "__main__":
    main({"service": service})
