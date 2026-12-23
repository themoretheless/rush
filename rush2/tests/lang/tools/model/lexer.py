"""Tokens of Rush 2, from spec/01-syntax.md section 1.1. Part of the reference model of the tests.

The model is written from the text of the specification only. It is slow and simple on purpose; it exists to
check the expected results of the tests, not to compile anything.
"""

KEYWORDS = set("""fn let mut const static struct enum trait impl if else match for in while loop break continue
return true false self Self pub as is""".split())

OPS = sorted("""+%= -%= *%= +|= -|= *|= <<= >>= ..= -> => == != <= >= && || ?? << >> += -= *= /= %= &= |= ^= +% -% *% +| -| *| ..
( ) [ ] { } , ; : . ? @ = ! < > & | ^ ~ + - * / %""".split(), key=len, reverse=True)


class Reject(Exception):
    """The program must be rejected: family of the code (E01...), line, column, text."""

    def __init__(self, code, line, col, msg):
        super().__init__(msg)
        self.code, self.line, self.col, self.msg = code, line, col, msg


class Ask(Exception):
    """The specification does not say what happens here; a test must not depend on it."""

    def __init__(self, line, msg):
        super().__init__("line %s: the specification does not decide: %s" % (line, msg))
        self.line = line


# 1.1: characters that change the direction of text are errors, like control characters except line ends and tabs
DIRECTION = set(range(0x202A, 0x202F)) | set(range(0x2066, 0x206A)) | {0x200E, 0x200F, 0x061C}


def clean(text):
    """Raises for a character that may not stand in a source text."""
    line, bol = 1, 0
    for i, c in enumerate(text):
        o = ord(c)
        if c == "\n":
            line, bol = line + 1, i + 1
        elif o < 32 and c != "\t" and not (c == "\r" and text[i + 1:i + 2] == "\n") or 127 <= o < 160 or o in DIRECTION:
            raise Reject("E01", line, i - bol + 1, "the character \\u{%X} is written as an escape" % o)


class Tok:
    __slots__ = ("k", "v", "line", "col", "nl", "nla", "sp", "end", "doc")

    def __init__(self, k, v, line, col, nl, nla, sp):
        self.k, self.v, self.line, self.col, self.nl, self.nla, self.sp = k, v, line, col, nl, nla, sp
        self.end = 0
        self.doc = None                     # the text of the lines `/// …` in front of it

    def __repr__(self):
        return "%s:%r@%d:%d" % (self.k, self.v, self.line, self.col)


def is_name_start(c):
    return c.isascii() and (c.isalpha() or c == "_")


def is_name_char(c):
    return c.isascii() and (c.isalnum() or c == "_")


class Lexer:
    def __init__(self, text, line=1, col=1):
        self.s, self.p, self.line, self.bol = text, 0, line, 0
        self.col0 = col                     # column of the first character of the first line
        self.toks = []
        self.stack = []
        self.docs = []

    def col(self, p=None):
        p = self.p if p is None else p
        return p - self.bol + (self.col0 if self.bol == 0 else 1)

    def fail(self, msg, p=None):
        raise Reject("E01", self.line, self.col(p), msg)

    def blank(self):
        """Skips blanks and comments. Returns (line end seen, blank seen)."""
        s, nl, start = self.s, False, self.p
        while self.p < len(s):
            c = s[self.p]
            if c == "\n":
                nl = True
                self.p += 1
                self.line += 1
                self.bol = self.p
            elif c in " \t\r":
                self.p += 1
            elif s.startswith("//", self.p):
                q = self.p
                while self.p < len(s) and s[self.p] != "\n":
                    self.p += 1
                if s.startswith("///", q) and not s.startswith("////", q):
                    self.docs.append(s[q + 3:self.p].strip())
            elif s.startswith("/*", self.p):
                line, col, depth = self.line, self.col(), 1
                self.p += 2
                while depth:
                    if self.p >= len(s):
                        raise Reject("E01", line, col, "comment without an end")
                    if s.startswith("/*", self.p):
                        depth += 1
                        self.p += 2
                    elif s.startswith("*/", self.p):
                        depth -= 1
                        self.p += 2
                    else:
                        if s[self.p] == "\n":
                            nl = True
                            self.line += 1
                            self.bol = self.p + 1
                        self.p += 1
            else:
                break
        return nl, self.p > start

    def run(self):
        s = self.s
        while True:
            nla, sp = self.blank()
            nl = nla and not (self.stack and self.stack[-1] in "([")
            if self.p >= len(s):
                self.toks.append(Tok("end", "", self.line, self.col(), True, True, True))
                return self.toks
            line, col = self.line, self.col()
            k, v = self.one()
            t = Tok(k, v, line, col, nl, nla, sp)
            if self.docs:
                t.doc, self.docs = "\n".join(self.docs), []
            t.end = self.p
            self.toks.append(t)

    def one(self):
        s, p = self.s, self.p
        c = s[p]
        if c == "r" and s.startswith('r"', p):
            q = s.find('"', p + 2)
            if q < 0 or "\n" in s[p + 2:q]:
                self.fail("text without an end")
            self.p = q + 1
            return "str", s[p + 2:q]
        if c == "b" and s.startswith('b"', p):
            self.p = p + 2
            out = bytearray()
            while True:
                if self.p >= len(s) or s[self.p] == "\n":
                    self.fail("text without an end", p)
                if s[self.p] == '"':
                    self.p += 1
                    return "bytes", bytes(out)
                if s[self.p] == "\\":
                    out += self.escape(True)
                else:
                    out += s[self.p].encode()
                    self.p += 1
        if c == "f" and s.startswith('f"', p):
            return self.fstring()
        if is_name_start(c):
            q = p
            while q < len(s) and is_name_char(s[q]):
                q += 1
            if q < len(s) and not s[q].isascii() and s[q].isalpha():
                self.fail("letter outside of ASCII in a name", q)
            self.p = q
            w = s[p:q]
            if len(w) > 255:
                self.fail("a name has at most 255 bytes", p)
            return ("kw", w) if w in KEYWORDS else ("name", w)
        if c.isdigit():
            return self.number()
        if c == '"':
            return "str", self.string()
        if c == "'":
            return "char", self.char()
        for o in OPS:
            if s.startswith(o, p):
                self.p += len(o)
                if o in "([{":
                    self.stack.append(o)
                elif o in ")]}":
                    if self.stack:
                        self.stack.pop()
                return "op", o
        self.fail("character that does not belong here")

    def number(self):
        s, p = self.s, self.p
        for pre, base, digs in (("0x", 16, "0123456789abcdefABCDEF"), ("0b", 2, "01"), ("0o", 8, "01234567")):
            if s.startswith(pre, p):
                q = p + 2
                while q < len(s) and (s[q] in digs or s[q] == "_"):
                    q += 1
                d = s[p + 2:q].replace("_", "")
                if not d or q < len(s) and is_name_char(s[q]):
                    self.fail("number without digits, or with a wrong digit")
                if len(d) > 1000:
                    self.fail("a number has at most 1,000 digits", p)
                self.p = q
                return "int", int(d, base)
        q = p
        while q < len(s) and (s[q].isdigit() or s[q] == "_"):
            q += 1
        after_dot = self.toks and self.toks[-1].k == "op" and self.toks[-1].v == "."
        isf = False
        if not after_dot:
            if q + 1 < len(s) and s[q] == "." and s[q + 1].isdigit():
                isf = True
                q += 1
                while q < len(s) and (s[q].isdigit() or s[q] == "_"):
                    q += 1
            if q < len(s) and s[q] in "eE":
                r = q + 1
                if r < len(s) and s[r] in "+-":
                    r += 1
                if r < len(s) and s[r].isdigit():
                    isf = True
                    q = r
                    while q < len(s) and (s[q].isdigit() or s[q] == "_"):
                        q += 1
        if q < len(s) and is_name_char(s[q]):
            self.fail("letters behind a number")
        self.p = q
        d = s[p:q].replace("_", "")
        if sum(x.isdigit() for x in d) > 1000:
            self.fail("a number has at most 1,000 digits", p)
        return ("float", float(d)) if isf else ("int", int(d))

    def escape(self, raw=False):
        """At a backslash; returns the character, or bytes when raw."""
        s, p = self.s, self.p
        c = s[p + 1:p + 2]
        simple = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}
        if c in simple and c:
            self.p = p + 2
            return simple[c].encode() if raw else simple[c]
        if c == "x":
            h = s[p + 2:p + 4]
            if len(h) == 2 and all(x in "0123456789abcdefABCDEF" for x in h):
                self.p = p + 4
                if raw:
                    return bytes([int(h, 16)])
                if int(h, 16) > 127:
                    self.fail(r"\xHH goes up to \x7f in a text; write \u{…} or b\"…\"", p)
                return chr(int(h, 16))
        if c == "u" and s[p + 2:p + 3] == "{" and not raw:
            q = s.find("}", p)
            h = s[p + 3:q]
            if q > 0 and h and all(x in "0123456789abcdefABCDEF" for x in h):
                v = int(h, 16)
                if v < 0x110000 and not 0xD800 <= v < 0xE000:
                    self.p = q + 1
                    return chr(v)
        self.fail("this escape does not exist")

    def string(self):
        s, p = self.s, self.p
        if s.startswith('"""', p):
            return self.long_string()
        self.p = p + 1
        out = []
        while True:
            if self.p >= len(s) or s[self.p] == "\n":
                self.fail("text without an end", p)
            if s[self.p] == '"':
                self.p += 1
                return "".join(out)
            if s[self.p] == "\\":
                out.append(self.escape())
            else:
                out.append(s[self.p])
                self.p += 1

    def long_string(self):
        s, p, line, col = self.s, self.p, self.line, self.col()
        q = s.find('"""', p + 3)
        if q < 0:
            raise Reject("E01", line, col, "text without an end")
        body = s[p + 3:q]
        last = body.rfind("\n")
        lines = body.split("\n")
        indent = lines[-1] if last >= 0 and lines[-1].strip() == "" else ""
        out = [lines[0]] + [x[len(indent):] if x.startswith(indent) else x.lstrip() for x in lines[1:]]
        if out[0].strip() == "" and len(out) > 1:       # the line end behind the opening quotes does not count, the last one does
            out = out[1:]
        for ch in body:
            if ch == "\n":
                self.line += 1
        if last >= 0:
            self.bol = p + 3 + last + 1
        self.p = q + 3
        text = "\n".join(out)
        sub = Lexer("", self.line)
        res, i = [], 0
        while i < len(text):
            if text[i] == "\\":
                sub.s, sub.p = text, i
                res.append(sub.escape())
                i = sub.p
            else:
                res.append(text[i])
                i += 1
        return "".join(res)

    def char(self):
        s, p = self.s, self.p
        self.p = p + 1
        if self.p >= len(s) or s[self.p] in "\n'":
            self.fail("empty character", p)
        if s[self.p] == "\\":
            c = self.escape()
        else:
            c = s[self.p]
            self.p += 1
        if s[self.p:self.p + 1] != "'":
            q = s.find("'", self.p)
            if 0 <= q and "\n" not in s[p:q]:
                raise Reject("E0fix", self.line, self.col(p), 'write "%s"' % s[p + 1:q])
            self.fail("a character constant holds one character", p)
        self.p += 1
        return ord(c)

    def fstring(self):
        """f"...": list of ("text", s) and ("expr", source, line, column, echo, format or None)."""
        s, p = self.s, self.p
        self.p = p + 2
        parts, buf = [], []
        while True:
            if self.p >= len(s) or s[self.p] == "\n":
                self.fail("text without an end", p)
            c = s[self.p]
            if c == '"':
                self.p += 1
                if buf:
                    parts.append(("text", "".join(buf)))
                return "fstr", parts
            if c == "\\":
                buf.append(self.escape())
            elif s.startswith("{{", self.p) or s.startswith("}}", self.p):
                buf.append(c)
                self.p += 2
            elif c == "}":
                self.fail("a single } in a text; write }}")
            elif c == "{":
                if buf:
                    parts.append(("text", "".join(buf)))
                    buf = []
                parts.append(self.fexpr())
            else:
                buf.append(c)
                self.p += 1

    def fexpr(self):
        """{ expression =? (: format)? }: quotes inside are ordinary, \\" is read as "; the format begins at the first
        colon outside of brackets and quotes and may hold {name}."""
        s, open_at = self.s, self.p
        self.p += 1
        depth, src = 0, []
        line, col = self.line, self.col()

        def lost():
            return self.p >= len(s) or s[self.p] == "\n"
        while True:
            if lost():
                self.fail("{ without }", open_at)
            c, at = s[self.p], self.p
            if s.startswith('\\"', at):
                q = s.find('\\"', at + 2)
                if q < 0:
                    self.fail("text without an end")
                src.append('"' + s[at + 2:q] + '"')
                self.p = q + 2
                continue
            if c == '"' or c == "'":
                self.string() if c == '"' else self.char()
                src.append(s[at:self.p])
                continue
            if c in "([{":
                depth += 1
            elif c in ")]}":
                if c == "}" and depth == 0:
                    break
                depth -= 1
            elif c == ":" and depth == 0:
                break
            src.append(c)
            self.p += 1
        src, echo = "".join(src), False
        r = src.rstrip()
        if r.endswith("=") and not r.endswith(("==", "!=", "<=", ">=")):
            src, echo = r[:-1], True
        if not src.strip():
            self.fail("{} without an expression", open_at)
        fmt = None
        if s[self.p] == ":":
            q, d = self.p + 1, 0
            while q < len(s) and s[q] != "\n" and not (s[q] == "}" and d == 0):
                d += (s[q] == "{") - (s[q] == "}")
                q += 1
            if q >= len(s) or s[q] == "\n":
                self.fail("{ without }", open_at)
            fmt = s[self.p + 1:q]
            self.p = q
        self.p += 1
        return ("expr", src, line, col, echo, fmt)


def lex(text, line=1, col=1):
    return Lexer(text, line, col).run()
