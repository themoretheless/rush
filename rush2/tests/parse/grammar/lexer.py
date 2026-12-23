"""Tokens of Rush 2, for checking the grammar.

A token: kind, text, nl (a line end stands before it), sp (white space stands before it), pos.
Kinds: NAME INT FLOAT CHAR STRING BYTES FSTRING LIFE P (punctuation and keywords: text is the kind) END
FSTRING carries parts: list of str or (tokens of the hole, echo '=', spec text or None).
"""

HARD = set("""fn let mut const static struct enum trait impl if else match for in while loop break continue return true
false None self Self pub as is defer""".split())

# longest match; spec section 1.2 plus foreign ones
PUNCT = sorted("""( ) [ ] { } , ; : . .. ..= -> => ? ?? @ = == != ! < <= > >= << >> && || & | ^ ~ + - * / % +% -% *% +| -| *|
+= -= *= /= %= &= |= ^= <<= >>= # $ ::""".split(), key=lambda s: -len(s))


class Tok:
    __slots__ = ("k", "t", "nl", "sp", "pos", "parts")

    def __init__(self, k, t, nl, sp, pos, parts=None):
        self.k, self.t, self.nl, self.sp, self.pos, self.parts = k, t, nl, sp, pos, parts

    def __repr__(self):
        return ("⏎" if self.nl else "") + self.t


class LexError(Exception):
    pass


def lex(s, hard=HARD, punct=PUNCT, start=0, hole=False, int_after_dot=True, no_split=True):
    """Tokens of s from start. hole: stop at the } or : or = that ends a hole of an f-string (depth 0)."""
    out = []
    i = start
    nl, sp = (not hole), True
    depth = 0
    n = len(s)

    def add(k, t, pos, parts=None):
        nonlocal nl, sp
        out.append(Tok(k, t, nl and not hole, sp, pos, parts))
        nl = sp = False

    while True:
        if i >= n:
            if hole:
                raise LexError("f-string not closed")
            break
        c = s[i]
        if c == "\n":
            nl = sp = True
            i += 1
            continue
        if c in " \t\r":
            sp = True
            i += 1
            continue
        if s.startswith("//", i):
            while i < n and s[i] != "\n":
                i += 1
            sp = True
            continue
        if s.startswith("/*", i):
            d = 1
            i += 2
            while i < n and d:
                if s.startswith("/*", i):
                    d += 1
                    i += 2
                elif s.startswith("*/", i):
                    d -= 1
                    i += 2
                else:
                    i += 1
            sp = True
            continue
        if hole and depth == 0:
            if c == "}":
                return out, i, None, None
            if c == ":" and not s.startswith("::", i):
                j = i + 1
                d = 0
                while not (s[j] == "}" and d == 0):
                    if s[j] == "{":
                        d += 1
                    if s[j] == "}":
                        d -= 1
                    j += 1
                return out, j, None, s[i + 1:j]
            if c == "=" and s[i + 1:].lstrip()[:1] in ("}", ":") and s[i + 1] != "=":
                j = i + 1
                while s[j] in " ":
                    j += 1
                if s[j] == "}":
                    return out, j, True, None
                e = s.index("}", j)
                return out, e, True, s[j + 1:e]
        # texts; 1.1: a \" inside a placeholder is read as "
        if hole and s.startswith('\\"', i):
            j = i + 2
            while not s.startswith('\\"', j):
                j += 1
            add("STRING", s[i:j + 2], i, [s[i + 2:j]])
            i = j + 2
            continue
        m = None
        for p in ("f", "b", "r", ""):
            if s.startswith(p + '"', i):
                m = p
                break
        if m is not None:
            j = i + len(m)
            q = '"""' if s.startswith('"""', j) else '"'
            j += len(q)
            parts, buf = [], ""
            while not s.startswith(q, j):
                if j >= n or (s[j] == "\n" and q == '"'):
                    raise LexError("text not closed at %d: %r" % (i, s[i:i + 30]))
                if s[j] == "\\" and m != "r":
                    buf += s[j:j + 2]
                    j += 2
                    continue
                if m == "f" and s.startswith("{{", j):
                    buf += "{"
                    j += 2
                    continue
                if m == "f" and s.startswith("}}", j):
                    buf += "}"
                    j += 2
                    continue
                if m == "f" and s[j] == "{":
                    if buf:
                        parts.append(buf)
                    buf = ""
                    toks, e, echo, spec = lex(s, hard, punct, j + 1, True)
                    if s[e] != "}":
                        raise LexError("hole not closed")
                    parts.append((toks, echo, spec))
                    j = e + 1
                    continue
                buf += s[j]
                j += 1
            if buf:
                parts.append(buf)
            j += len(q)
            add({"f": "FSTRING", "b": "BYTES", "r": "STRING", "": "STRING"}[m], s[i:j], i, parts)
            i = j
            continue
        if c == "'":
            j = i + 1
            if s[j] == "\\":
                j += 2
                if s[j - 1] == "u":
                    j = s.index("}", j) + 1
                elif s[j - 1] == "x":
                    j += 2
            else:
                j += 1
            if j < n and s[j] == "'":
                add("CHAR", s[i:j + 1], i)
                i = j + 1
                continue
            e = i + 1
            while e < n and (s[e].isalnum() or s[e] == "_"):
                e += 1
            if e < n and s[e] == "'":
                add("STRING", s[i:e + 1], i)
                i = e + 1
                continue
            add("LIFE", s[i:e], i)
            i = e
            continue
        if c.isdigit():
            j = i
            if s[i] == "0" and i + 1 < n and s[i + 1] in "xbo":
                j = i + 2
                while j < n and (s[j].isalnum() or s[j] == "_"):
                    j += 1
                add("INT", s[i:j], i)
                i = j
                continue
            while j < n and (s[j].isdigit() or s[j] == "_"):
                j += 1
            k = "INT"
            after_dot = int_after_dot and out and out[-1].t == "." and not sp
            if not after_dot:
                if j + 1 < n and s[j] == "." and s[j + 1].isdigit():
                    k = "FLOAT"
                    j += 1
                    while j < n and (s[j].isdigit() or s[j] == "_"):
                        j += 1
                if j < n and s[j] in "eE":
                    e = j + 1
                    if e < n and s[e] in "+-":
                        e += 1
                    if e < n and s[e].isdigit():
                        k = "FLOAT"
                        while e < n and s[e].isdigit():
                            e += 1
                        j = e
            add(k, s[i:j], i)
            i = j
            continue
        if c.isalpha() or c == "_":
            j = i
            while j < n and (s[j].isalnum() or s[j] == "_"):
                j += 1
            w = s[i:j]
            add("P" if w in hard or w == "_" else "NAME", w, i)
            i = j
            continue
        if c == "…":  # the placeholder of the documents: read as a hole
            add("P", "?", i)
            i += 1
            continue
        for p in punct:
            if s.startswith(p, i):
                if p in "([{":
                    depth += 1
                if p in ")]}":
                    depth -= 1
                add("P", p, i)
                i += len(p)
                break
        else:
            raise LexError("no token at %r" % s[i:i + 10])
    out.append(Tok("END", "<end>", True, True, n))
    return out
