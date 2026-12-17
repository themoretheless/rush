"""Build the offline Rush reference from the same declarations as the compiler."""
import argparse
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
DEPS = {"math": [], "gfx2d": ["math"], "gfx3d": ["gfx2d"], "llm": ["math"]}
EXAMPLES = {"math": "math", "gfx2d": "orbits", "gfx3d": "wave", "llm": "attention"}


PARTS = {"math": ["tensor", "pipe"], "gfx3d": ["transform3", "mesh"], "llm": ["kv", "gguf"]}


def describe(name):
    sources = [f"std/{n}.r" for n in [name, *PARTS.get(name, [])]]
    declarations = "\n".join((ROOT / filename).read_text() for filename in sources)
    signatures = re.findall(r"^(?:pub )?fn (\w+)\(([^)]*)\) -> ((?:readonly )?\w+(?:\[\])?) \{", declarations, re.M)
    structs = re.findall(r"^(?:pub )?(readonly )?struct (\w+) \{([^}]+)\}", declarations, re.M)
    assert len(signatures) == len(re.findall(r"^(?:pub )?fn ", declarations, re.M)), name
    assert len(structs) == len(re.findall(r"^(?:pub )?(?:readonly )?struct ", declarations, re.M)), name
    if name == "math":
        native = (ROOT / "src/math_functions.inc").read_text()
        for fn, arity in re.findall(r"RUSH_MATH (\w+), ([12])", native):
            signatures.append((fn, "x:float" if arity == "1" else "x:float,y:float", "float"))
    return {
        "imports": DEPS[name],
        "sources": sources,
        "example": "examples/" + EXAMPLES[name] + ".r",
        "structs": {
            n: ("readonly " if is_ro else "") + re.sub(r"\s*,\s*", ",", " ".join(fields.split()))
            for is_ro, n, fields in structs
        },
        "functions": {fn: f"({args}) -> {result}" for fn, args, result in sorted(signatures)},
        "requires_io": [fn for fn, _, _ in signatures if fn == "save_png"],
    }


def generate():
    modules = {name: describe(name) for name in DEPS}
    return json.dumps({
        "schema": 1,
        "version": (ROOT / "VERSION").read_text().strip(),
        "vector_operators": "Vec2/3/4 of equal dimension support +, -, unary -, scalar * v, v * scalar, v / scalar. Compound assignment to locals rebinds the result.",
        "platform": "Darwin arm64",
        "import": "use NAME at file start, separated by newlines or semicolons",
        "numbers": "int is signed i64, float is binary64, integer arguments widen to float",
        "buffers": "zero-based, f64_buf(n), i64_buf(n), u8_buf(n), len(data)",
        "ownership": "structs and buffers alias on assignment. matrix() borrows its data.",
        "check": "build/rush-asm --check file.r",
        "modules": modules,
    }, ensure_ascii=False, indent=2) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    check = parser.parse_args().check
    target = ROOT / "docs/stdlib.json"
    text = generate()
    if check:
        if target.read_text() != text:
            raise SystemExit("Stale stdlib.json. Run python3 -B tools/std_api.py")
    else:
        target.write_text(text)
