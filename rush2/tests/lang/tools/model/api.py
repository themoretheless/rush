"""The names of the library: what spec/api declares for a type, the other names of spec/api/aliases.txt, and the names
under which the model knows the functions."""
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
DIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "..", "spec", "api"))


def lines(name):
    p = os.path.join(DIR, name)
    return open(p, encoding="utf-8").read().split("\n") if os.path.exists(p) else []


def read(name):
    """owner -> names of its functions, from the declarations of a part of the library."""
    out, own = {}, None
    for l in lines(name):
        code = l.split("//")[0]
        m = re.match(r"(?:impl(?:<[^>]*>)? (?:\w+ for )?|trait )(.+?) \{", code)
        if m:
            own = re.sub(r"<.*", "", m.group(1)).strip()
        elif re.match(r"(struct|enum|fn|const)\b", code):
            own = ""
        if own is not None:
            out.setdefault(own, set()).update(re.findall(r"\bfn (\w+)", code))
        if code.rstrip().endswith("}") and (m or not code.startswith(" ")):
            own = None
    return out


def read_aliases():
    out = {}
    for l in lines("aliases.txt"):
        m = re.match(r"([^#:]+?)\.(\w+): (.*)", l)
        if m:
            for a in m.group(3).split():
                out.setdefault((m.group(1), a), m.group(2))
    return out


API = read("0-core.rush")
ALIASES = read_aliases()
# impl<T: Num> T, impl<T: Int> T and impl<T: Float> T have the same owner in the text; the classes are taken apart here
NUMBERS = API.get("T", set())
FLOAT_ONLY = {"sqrt", "rsqrt", "cbrt", "hypot", "exp", "exp2", "exp_m1", "ln", "ln_1p", "log2", "log10", "sin", "cos", "sin_cos", "tan", "asin", "acos",
              "atan", "atan2", "sinh", "cosh", "tanh", "erf", "gamma", "sigmoid", "silu", "gelu", "softplus", "floor", "ceil", "trunc", "fract", "round",
              "round_ties_even", "signum", "copysign", "lerp", "is_nan", "is_finite", "is_infinite", "to_radians", "to_degrees"}
BOTH = {"parse", "from_bits", "abs", "min", "max", "clamp", "sign", "pow"}
EVERY = {"len", "is_empty", "clear"}                             # "Containers. All have new, from, len, is_empty, clear"
TENSOR = {"bytes", "matmul", "matvec", "transpose", "reshape", "permute", "flatten", "sum", "max", "min", "mean", "norm", "argmax", "len", "map"}
OLDER = {"text": "to_string", "bits": "from_bits", "mul_wide": "widening_mul", "fields": "fields_of", "variants": "variants_of"}

# new name -> name inside of the model
INT = {"mod_floor": "mod", "rotate_left": "rotl", "rotate_right": "rotr"}
FLT = {"round_ties_even": "round_even"}
CHAR = {"is_uppercase": "is_upper", "is_lowercase": "is_lower", "to_uppercase": "upper", "to_lowercase": "lower", "to_digit": "digit", "len_utf8": "len"}
STR = {"split_whitespace": "words", "to_uppercase": "upper", "to_lowercase": "lower", "slice": "cut", "byte_at": "byte", "writeln": "line", "write_spaces": "pad"}
RUN = {"split_at": "split", "rotate_left": "rotate", "flatten": "concat", "pair_mut": "get_two", "step_by": "step", "norm": "norm2"}
CHAIN = {"step_by": "step"}
TASK = {"join": "wait", "is_finished": "done"}
MUTEX = {"lock": "with"}
ATOMIC = {"fetch_add": "add", "fetch_sub": "sub", "fetch_max": "max", "fetch_min": "min", "compare_exchange": "cas"}
POOL = {"insert": "add"}
TENS = {"flatten": "flat", "norm": "norm2"}
SIMD = {"first_true": "first", "table_lookup": "table"}
STATIC = {"wrapping": "wrap", "saturating": "sat", "from_bits": "bits", "widening_mul": "mul_wide", "carrying_add": "add_carry"}


def declared(owners):
    """The names that stand in the declarations of these owners."""
    out = set()
    for o in owners:
        out |= {"Num": BOTH, "Int": NUMBERS - FLOAT_ONLY - BOTH, "Float": FLOAT_ONLY}.get(o) or API.get({"[]": "[T]", "Result": "Result"}.get(o, o), set())
    return out


def canonical(owners, name):
    """The declared name behind another one that people write, or None."""
    for o in owners:
        if (o, name) in ALIASES:
            return ALIASES[(o, name)]
    return None
