"""Numerical and session tests for Rush cells, using the actual stdio MCP server.

Run from rush2 with RUSH="$PWD/build/rush" python3 -B tests/llm_integration/test_mcp_training.py -v.
Only temporary projects are used. No external services or model files are needed.
"""
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[2]
RUSH = Path(os.environ.get("RUSH", ROOT / "build/rush")).resolve()
VERSION = "2025-11-25"

MODEL = """mut rng = Rng(seed: 7)
mut net = nn.Decoder<4, 8>.init<16>(1, 2, mut rng)
let ids = [0, 1, 2, 3, 0]
mut opt = nn.AdamW<nn.Decoder<4, 8>>(lr: 0.01)"""

STEP = """let (loss, grad) = nn.value_and_grad(|m| m.loss(ids), net)
opt.step(mut net, grad)
loss"""

PROJECT = """pub fn eval(s: f32) -> f32 {
    let w = Tensor<f32, [_]>.from([s], [1])
    let g = nn.grad(|x| (x*x).sum(), w)
    g.flatten()[0]
}
test "gradient" { assert eval(5.0) == 10.0 }
test "second" { assert eval(-7.0) == -14.0 }
"""


SUMS = """pub fn total(xs: [f32]) -> f32 {
    mut s = f32(0)
    for x in xs { s += x * 2.0 }
    s
}
pub fn walk(xs: [int], key: int) -> int {
    for i in 0..xs.len() { if xs[i] == key { return i } }
    0
}
"""

NESTED = """fn main() {
    let w = Tensor<f32, [_]>.from([3.0], [1])
    let oops = nn.grad(|x| nn.grad(|y| y.sum(), x).sum(), w)
    print(oops.flatten())
}"""


class MCP(unittest.TestCase):
    extra = {}

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.project = root / "project"
        self.project.mkdir()
        (self.project / "squares.rush").write_text(PROJECT)
        (self.project / "sums.rush").write_text(SUMS)
        for name, code in self.extra.items():
            (self.project / name).write_text(code)
        (self.project / "checkme.rush").write_text(
            "pub fn at(xs: [int], i: int) -> int { xs[i] }\n")
        env = dict(os.environ, HOME=str(root), RUSH_CONFIG=str(root / "config"))
        env.pop("RUSH_HOME", None)
        self.stderr = tempfile.TemporaryFile()
        self.addCleanup(self.stderr.close)
        self.child = subprocess.Popen([RUSH, "mcp"], cwd=self.project, env=env,
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=self.stderr)
        self.addCleanup(self.finish)
        self.pending = bytearray()
        self.number = 0
        reply = self.send("initialize", dict(protocolVersion=VERSION, capabilities={},
                                             clientInfo=dict(name="training", version="1")))
        self.assertEqual(reply["protocolVersion"], VERSION)
        self.send("notifications/initialized", None, notify=True)

    def finish(self):
        try:
            self.child.stdin.close()
            self.child.wait(timeout=15)
        finally:
            if self.child.poll() is None:
                self.child.kill()
                self.child.wait()
            self.child.stdout.close()
        self.stderr.seek(0)
        self.assertEqual((self.child.returncode, self.stderr.read()), (0, b""))
        self.assertEqual((self.project / "squares.rush").read_text(), PROJECT)
        self.assertEqual((self.project / "sums.rush").read_text(), SUMS)
        for name, code in self.extra.items():
            self.assertEqual((self.project / name).read_text(), code)

    def send(self, method, params, notify=False):
        message = dict(jsonrpc="2.0", method=method)
        if params is not None:
            message["params"] = params
        if not notify:
            self.number += 1
            message["id"] = self.number
        self.child.stdin.write((json.dumps(message) + "\n").encode())
        self.child.stdin.flush()
        if notify:
            return
        deadline = time.monotonic() + 95
        while True:
            while b"\n" not in self.pending:
                ready = select.select([self.child.stdout], [], [], max(0, deadline - time.monotonic()))[0]
                self.assertTrue(ready, f"timeout for {method}")
                chunk = os.read(self.child.stdout.fileno(), 65536)
                self.assertTrue(chunk, f"server ended during {method}")
                self.pending.extend(chunk)
            line, _, self.pending = self.pending.partition(b"\n")
            reply = json.loads(line)
            self.assertEqual(reply["jsonrpc"], "2.0")
            if "method" in reply and "id" not in reply:
                self.assertTrue(reply["method"].startswith("notifications/"), reply)
                continue
            self.assertEqual(reply["id"], self.number)
            self.assertNotIn("error", reply)
            return reply["result"]

    def tool(self, name, **args):
        reply = self.send("tools/call", dict(name=name, arguments=args))
        self.assertIn("structuredContent", reply)
        return reply["structuredContent"]

    def cell(self, code, session=None, expect="ok"):
        args = dict(code=code, wait_ms=80000)
        if session is not None:
            args["session"] = session
        reply = self.tool("run", **args)
        self.assertEqual(reply.get("status"), expect, reply)
        self.assertNotIn("fixed", reply)
        self.assertTrue(reply["session"])
        if session is not None:
            self.assertEqual(reply["session"], session)
        return reply

    def check_rejection(self, result, at):
        self.assertIs(result["ok"], False)
        self.assertEqual(result["errors"], 1)
        self.assertNotIn("fixed", result)
        self.assertEqual([(e["code"], e["at"]) for e in result["diags"]], [("E0350", at)])


class InvalidProject(MCP):
    extra = {"bad.rush": NESTED}

    def test_project(self):
        self.check_rejection(self.tool("check"), "bad.rush:3:28")
        self.check_rejection(self.tool("check", target="bad.rush"), "bad.rush:3:28")


class Training(MCP):
    def test_check_rejects_unrecordable_draft(self):
        self.check_rejection(self.tool("check", code=NESTED), "code:3:28")
        rejected = self.cell(NESTED, expect="rejected")
        self.assertEqual([(e["code"], e["at"]) for e in rejected["diags"]],
                         [("E0350", "cell:3:28")])
        source = NESTED.replace("nn.grad(|y| y.sum(), x).sum()", "(x*x).sum()")
        valid = self.tool("check", code=source)
        self.assertEqual((valid["ok"], valid["errors"], valid["diags"]), (True, 0, []))
        self.assertNotIn("fixed", valid)
        draft = NESTED.replace("main()", "check_test()")
        self.check_rejection(self.tool("check", target="squares.rush", code=draft),
                             "squares.rush:11:28")
        reply = self.tool("check", tries=[NESTED, source])
        self.assertEqual((reply["ok"], reply["errors"]), (True, 1))
        self.assertEqual([(t["i"], t["ok"], t["errors"]) for t in reply["tries"]],
                         [(0, False, 1), (1, True, 0)])
        self.assertTrue(reply["tries"][0]["first"].startswith("E0350 "))
        self.assertEqual(self.tool("check")["errors"], 0)
        self.assertEqual(self.cell("squares.eval(7.0)")["value"], 14.0)

    def test_vector_loop_explanations(self):
        walk = self.cell('dev.why("sums.walk")?')["value"]
        self.assertIn("(sums.rush:7): vectors,", walk)
        self.assertIn("one round after the other", walk)
        total = self.cell('dev.why("sums.total")?')["value"]
        self.assertIn("(sums.rush:3): vectors,", total)
        self.assertNotIn("early exit", total)
        self.assertEqual(self.cell("sums.walk([4, 1, 2, 2, 3, 6, 7, 8, 2, 0, 2], 2)")["value"], 2)

    def test_training_then_inference(self):
        # No loss or gradient call in the constructor cell. All later calls
        # must work with the original method tables, including after rollback.
        session = self.cell(MODEL)["session"]

        def value(code):
            return self.cell(code, session)["value"]

        count = value("nn.parameter_count(net)")
        self.assertEqual(count, 696)
        initial = value("net.loss(ids)")
        self.assertAlmostEqual(initial, 1.3452265, places=5)
        self.assertEqual(value(STEP), initial)
        self.assertEqual(value("opt.steps_done()"), 1)
        trained = value("net.loss(ids)")
        self.assertTrue(0 < trained < initial)
        failure = self.cell("""let (now, g) = nn.value_and_grad(|m| m.loss(ids), net)
opt.step(mut net, g)
assert now < 0.0""", session, "trap")
        self.assertEqual((failure["trap"]["kind"], failure["trap"]["at"]), ("assert", "cell:3:1"))
        self.assertEqual(value("opt.steps_done()"), 1)
        self.assertEqual(value("net.loss(ids)"), trained)
        for dims in ("4, 8", "8, 4"):
            error = self.cell(f"let _ = net.blocks.replace(0, nn.Linear<{dims}>.init(mut rng))",
                              session, "rejected")
            diag, = error["diags"]
            self.assertEqual((diag["code"], diag["at"]), ("E0308", "cell:1:31"))
            self.assertEqual((diag["want"], diag["got"]),
                             ("dyn Layer<[_, 8], [_, 8]>", f"Linear<{dims}>"))
        self.assertEqual(value("net.loss(ids)"), trained)

        self.assertEqual(value("""let backup = net.blocks.replace(0, nn.Identity())
opt.reset()
nn.parameter_count(net)"""), 40)
        self.assertNotEqual(value("net.loss(ids)"), trained)
        self.assertIs(value("opt.try_step(mut net, grad).is_err()"), True)
        self.assertEqual(value("opt.steps_done()"), 0)
        restored = value("let _ = net.blocks.replace(0, backup)\nnet.loss(ids)")
        self.assertEqual(restored, trained)
        self.assertEqual(value("""let again = nn.grad(|m| m.loss(ids), net)
opt.step(mut net, again)
opt.steps_done()"""), 1)
        self.assertTrue(0 < value("net.loss(ids)") < trained)

    def test_gated_adapter_across_cells(self):
        # Keep the GGUF graph, the original dense model and its trainable
        # typed view alive together. Only the typed view should be updated.
        first = self.cell("""mut rng = Rng(seed: 23)
mut w = weights.Weights()
w.add("up", nn.Mat<8,2>.randn([8,2], mut rng, scale: 0.4))
w.add("gate", nn.Mat<8,2>.randn([8,2], mut rng, scale: 0.4))
w.add("down", nn.Mat<2,8>.randn([2,8], mut rng, scale: 0.4))
let program = gguf.Network(2, [
    gguf.GraphOp.Linear(0, "up", None), Linear(0, "gate", None),
    Activate(2, Silu), Mul(1, 3), Linear(4, "down", None), Add(0, 5)
])
let base = gguf.decode(gguf.encode(program.attach(w)?))?
let job = finetune.dense(base, finetune.Config(method: QLoRA, rank: 2, alpha: 4))?
let up = job.adapter_layer<2,8>(0)?
let gate = job.adapter_layer<2,8>(1)?
let down = job.adapter_layer<8,2>(2)?
mut layer: nn.Stage<2> = up.gated_by(gate.then(nn.SiLU())).then(down).residual()
let x = nn.Mat<_,2>.from([0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.5, -1.0], [4,2])
let target = x * 0.75
mut opt = nn.AdamW<nn.Stage<2>>(lr: 0.02)
nn.parameter_count(layer)""")
        self.assertEqual(first["value"], 60)

        def value(code):
            return self.cell(code, first["session"])["value"]

        self.assertIs(value("layer(x) == job.predict(x)?"), True)
        initial = value("job.loss(x, target)?")
        self.assertAlmostEqual(initial, 0.13231157, places=6)
        self.assertEqual(value("""for _ in 0..32 {
    let grad = nn.grad(|m| { let e = m(x) - target; (e * e).mean() }, layer)
    opt.try_step(mut layer, grad)?
}
opt.steps_done()"""), 32)
        trained = value("let updated = job.with_adapters(layer)?\nupdated.loss(x, target)?")
        self.assertAlmostEqual(trained, 0.006950097, places=6)
        self.assertLess(trained, initial)
        self.assertIs(value("layer(x) == updated.predict(x)?"), True)
        self.assertEqual(value("job.loss(x, target)?"), initial)

    def test_layer_and_parent_methods(self):
        session = self.cell("""trait BaseRule { fn offset(self) -> int }
trait Shift: BaseRule { fn call(self, x: int) -> int }
struct Bias { n: int }
impl BaseRule for Bias { fn offset(self) -> int { self.n } }
impl Shift for Bias { fn call(self, x: int) -> int { x + self.n } }
let op: dyn Shift = Bias(5)""")["session"]
        self.assertEqual(self.cell("op(7)", session)["value"], 12)
        self.assertEqual(self.cell("op.offset()", session)["value"], 5)

    def test_custom_objective(self):
        session = self.cell("""@differentiable trait Score<s> {
    fn call(self, data: Tensor<f32, s>) -> f32
}
struct Energy { offset: f32 }
impl Score<[2]> for Energy {
    fn call(self, x: nn.Vector<2>) -> f32 { (x * x).sum() + self.offset }
}
let score: dyn Score<[2]> = Energy(1.0)
let sample = nn.Vector<2>.from([3.0, -2.0], [2])""")["session"]
        self.assertEqual(self.cell("score(sample)", session)["value"], 14.0)
        self.assertEqual(self.cell("nn.grad(score, sample).flatten()", session)["value"], [6., -4.])
        difference = self.cell("nn.check_grad(score, sample, 0.01)", session)["value"]
        self.assertTrue(0 <= difference < 0.001)
        result = self.cell("let (answer, dx) = nn.value_and_grad(score, sample)\ndx.flatten()", session)
        self.assertEqual(result["value"], [6., -4.])
        self.assertEqual(self.cell("answer", session)["value"], 14.)
        self.assertEqual(self.cell("1 + 2")["value"], 3)

    def test_sources_and_tests(self):
        self.assertEqual(self.cell("squares.eval(6.0)")["value"], 12.0)
        for pattern in ("all", "squares.*"):
            got = self.tool("test", only=pattern)
            self.assertEqual((got["status"], got["passed"], got["failed"], got["skipped"], got["fails"]),
                             ("pass", 2, 0, 0, []))
        reply = self.cell("""test "derivative" {
    let w = Tensor<f32, [_]>.from([3.0], [1])
    let (loss, grad) = nn.value_and_grad(|x| (x*x).sum(), w)
    assert loss == 9.0 && grad.flatten()[0] == 6.0
}
test "control" { assert 7 == 7 }""")
        self.assertEqual(reply["tests"], dict(passed=2, failed=0))
        result = self.cell("""let w = Tensor<f32, [_]>.from([3.0], [1])
let oops = nn.grad(|x| nn.grad(|y| y.sum(), x).sum(), w)
oops.flatten()""", expect="rejected")
        diag, = result["diags"]
        self.assertEqual((diag["code"], diag["at"]), ("E0350", "cell:2:24"))
        proof = self.tool("prove", target="checkme.at", mode="auto")
        self.assertEqual(proof["verdict"], "open")
        goal, = proof["goals"]
        self.assertEqual(goal, dict(id="index xs[i]", at="checkme.rush:1:39",
                                    want="0 <= i && i < xs.len()", hint="requires 0 <= i", facts=[]))
        self.assertEqual(self.cell("squares.eval(-3.0)")["value"], -6.0)


if __name__ == "__main__":
    unittest.main()
