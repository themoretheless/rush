"""Compares compiler/schema.r with the validator of the client on values made from agent/tools.json, good and damaged, in both builds."""
import copy, json, os, random, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import client

BUILD, TOOLS = sys.argv[1], sys.argv[2]
rnd = random.Random(5)
tools = json.load(open(TOOLS))
defs = tools["$defs"]

def whole(s):
    """The schema with its references replaced"""
    if isinstance(s, dict): return whole(defs[s["$ref"].split("/")[-1]]) if "$ref" in s else {k: whole(v) for k, v in s.items()}
    return [whole(x) for x in s] if isinstance(s, list) else s

def value(s, depth=0):
    """A value that the schema allows"""
    if "enum" in s: return rnd.choice(s["enum"])
    if "anyOf" in s: return value(rnd.choice(s["anyOf"]), depth)
    t = s.get("type")
    if isinstance(t, list): t = rnd.choice(t)
    if t == "object":
        must, p = s.get("required", []), s.get("properties", {})
        return {k: value(v, depth + 1) for k, v in p.items() if k in must or rnd.random() < 0.5 / (1 + depth / 3)}
    if t == "array": return [value(s.get("items", {}), depth + 1) for _ in range(rnd.randrange(3))]
    if t == "string": return rnd.choice(["", "a", "geo.area", "x\ny", "\u00e9\u20ac", "0" * 40])
    if t == "integer": return rnd.choice([0, 1, 10000, 2**53 - 1, -1])
    if t == "number": return rnd.choice([0, 1.5, -2e9])
    if t == "boolean": return rnd.random() < 0.5
    return rnd.choice([None, 1, "a", [1, {"b": 2}], {"a": [True]}])

def damage(v):
    """One place of the value becomes something else"""
    v = copy.deepcopy(v)
    spots = []
    def walk(x):
        for k in (list(x) if isinstance(x, dict) else range(len(x)) if isinstance(x, list) else []):
            spots.append((x, k))
            walk(x[k])
    walk(v)
    if not spots: return {"zz": 1}
    x, k = rnd.choice(spots)
    how = rnd.randrange(3)
    if how == 0: x[k] = rnd.choice([None, 1, "nix", [], {}, True, 1.5, [1]])
    elif how == 1: del x[k]
    elif isinstance(x, dict): x[rnd.choice(["zz", str(k) + "x"])] = 1
    else: x.append(rnd.choice([1, None, "a"]))
    return v

def main():
    lines, want = [], []
    for t in tools["tools"]:
        for side, s in (("in", whole(t["inputSchema"])), ("out", whole(t["outputSchema"]))):
            for n in range(150):
                v = value(s)
                if n % 3: v = damage(v)
                try: client.check(s, v); ok = True
                except client.Fail: ok = False
                lines.append(f"{t['name']}\t{side}\t{json.dumps(v)}")
                want.append((ok, v))
    path = os.path.join(BUILD, "schema_lines.txt")
    open(path, "w").write("\n".join(lines) + "\n")
    bad = 0
    for exe in ("schematest", "schematest.dbg"):
        r = subprocess.run([os.path.join(BUILD, exe), TOOLS, path], stdin=subprocess.DEVNULL, capture_output=True)
        got = r.stdout.decode().split("\n")[:-1]
        if r.returncode or len(got) != len(want): sys.exit(f"{exe}: status {r.returncode}, {len(got)} answers for {len(want)} lines {r.stderr[-500:]!r}")
        for l, (ok, v), g in zip(lines, want, got):
            if g.startswith("ok ") != ok or (ok and json.loads(g[3:]) != v):
                bad += 1
                if bad < 8: print(exe, "expected", ok, l[:300], "|", g[:300])
    print(f"schema: {len(want)} values, {sum(1 for w in want if w[0])} good ones, {bad} differences")
    return 1 if bad else 0

sys.exit(main())
