"""Build the offline Rush reference from the same declarations as the compiler."""
import argparse
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
DEPS = {"math": [], "gfx2d": ["math"], "gfx3d": ["gfx2d"], "llm": ["math"]}
EXAMPLES = {"math": "math", "gfx2d": "orbits", "gfx3d": "wave", "llm": "attention"}


PARTS = {"math": ["tensor", "pipe"], "gfx3d": ["transform3", "mesh"], "llm": ["kv", "gguf"]}


def _expand_derive_builders(declarations, structs):
    struct_fields = {}
    for _, sname, fields_raw in structs:
        parsed = []
        for item in fields_raw.split(","):
            item = item.strip()
            if not item or ":" not in item:
                continue
            lhs, rhs = item.split(":", 1)
            tokens = lhs.strip().split()
            if tokens:
                parsed.append((tokens[-1], rhs.strip()))
        struct_fields[sname] = parsed

    generated = []
    for kind, args_raw in re.findall(r"^derive_builder(_with|_as|_default)?!\(([^)]+)\)", declarations, re.M):
        parts = [p.strip() for p in args_raw.split(",") if p.strip()]
        if not parts:
            continue
        tname = parts[0]
        fields = struct_fields.get(tname)
        assert fields is not None, (kind, args_raw)
        if not kind:
            prefix, ret, ctor, has_seed = tname, tname, f"{tname}_builder", True
        elif kind == "_as":
            prefix, ret, ctor, has_seed = parts[1], tname, f"{parts[1]}_builder", True
        elif kind == "_default":
            prefix, ret, ctor, has_seed = parts[1], tname, f"{parts[1]}_builder", False
        else:
            prefix, ret, ctor, has_seed = parts[1], parts[2], f"{parts[1]}_from", True
        generated.append((ctor, f"seed: {tname}" if has_seed else "", tname))
        for fname, fty in fields:
            generated.append((f"{prefix}_with_{fname}", f"mut b: {tname}, v: {fty}", tname))
        generated.append((f"{prefix}_build", f"mut b: {tname}", ret))
    return generated


def describe(name):
    sources = [f"std/{n}.r" for n in [name, *PARTS.get(name, [])]]
    declarations = "\n".join((ROOT / filename).read_text() for filename in sources)
    signatures = re.findall(r"^(?:pub )?fn (\w+)\(([^)]*)\) -> ((?:readonly )?\w+(?:\[\])?) \{", declarations, re.M)
    structs = re.findall(r"^(?:pub )?(readonly )?struct (\w+) \{([^}]+)\}", declarations, re.M)
    assert len(signatures) == len(re.findall(r"^(?:pub )?fn ", declarations, re.M)), name
    assert len(structs) == len(re.findall(r"^(?:pub )?(?:readonly )?struct ", declarations, re.M)), name
    signatures.extend(_expand_derive_builders(declarations, structs))
    if name == "math":
        native = (ROOT / "src/kernels/math_functions.inc").read_text()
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
        "functions": {fn: f"({args}) -> {result}" for fn, args, result in sorted(signatures) if not fn.startswith("_")},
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
