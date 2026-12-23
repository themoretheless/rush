"""Lexer and parser for the part of Rush 2 that the programs of the suite use, written from spec/01-syntax.md.

Where a program needs more than the literal grammar of section 1.2, the parser goes on and records an event
(line, kind, text): the list of places where the grammar has a gap.
"""

HARD = set("fn let mut const static struct enum trait impl if else match for in while loop break continue "
           "return true false None self Self pub as is defer".split())
OPS = ["..=", "<<=", ">>=", "->", "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "..", "+=", "-=", "*=", "/=", "%=",
       "&=", "|=", "^=", "<<", ">>", "+%=", "-%=", "*%=", "+|=", "-|=", "*|=", "+%", "-%", "*%", "+|", "-|", "*|",
       "+", "-", "*", "/", "%", "<", ">", "=", "!", "~", "&", "|", "^", ".", ",", ":", "?", "@", "(", ")", "[", "]",
       "{", "}"]
# Rule (c) of 1.1: a line that begins with one of these belongs to the line above
JOINS = {".", "?", "else", "&&", "||", "??", "|", "+", "/", "%", "==", "!=", "<", ">", "=", "as", "is", "->"}
CLAUSES = {"requires", "ensures", "uses", "invariant", "decreases", "where", "noalloc", "notrap", "total"}
ESCAPES = {"n": 10, "t": 9, "r": 13, "0": 0, "\\": 92, '"': 34, "'": 39}
ASSIGN = {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>=", "+%=", "-%=", "*%=", "+|=", "-|=", "*|="}
BINARY = [["&&"], None, ["??"], ["|"], ["^"], ["&"], ["<<", ">>"], ["+", "-", "+%", "-%", "+|", "-|"],
          ["*", "/", "%", "*%", "*|"]]
COMPARE = {"==", "!=", "<", "<=", ">", ">="}


class SyntaxProblem(Exception):
    pass


class Tok:
    __slots__ = ("kind", "text", "value", "line", "col", "nl", "space")

    def __init__(self, kind, text, value, line, col, nl, space):
        self.kind, self.text, self.value, self.line, self.col, self.nl, self.space = kind, text, value, line, col, nl, space

    def __repr__(self):
        return f"{self.text!r} at {self.line}:{self.col}"


class Node:
    __slots__ = ("kind", "line", "a", "b", "c", "d", "slot")

    def __init__(self, kind, line, a=None, b=None, c=None, d=None):
        self.kind, self.line, self.a, self.b, self.c, self.d, self.slot = kind, line, a, b, c, d, None

    def __repr__(self):
        return f"{self.kind}@{self.line}({self.a!r}, {self.b!r}, {self.c!r}, {self.d!r})"


def lex(src, name="", line=1):
    """Tokens of a source text, comments left out."""
    out, i, n, start, nl, space = [], 0, len(src), 0, True, True

    def fail(text):
        raise SyntaxProblem(f"{name}:{line}:{i - start + 1}: {text}")

    def escape(i):
        c = src[i]
        if c in ESCAPES:
            return bytes([ESCAPES[c]]), i + 1
        if c == "x":
            return bytes([int(src[i + 1:i + 3], 16)]), i + 3
        if c == "u":
            j = src.index("}", i)
            return chr(int(src[i + 2:j], 16)).encode(), j + 1
        fail(f"no such escape: \\{c}")

    def add(kind, text, value, at):
        nonlocal nl, space
        out.append(Tok(kind, text, value, line, at - start + 1, nl, space))
        nl = space = False

    while i < n:
        c = src[i]
        if c == "\n":
            line, start, nl, space, i = line + 1, i + 1, True, True, i + 1
        elif c in " \t\r":
            i, space = i + 1, True
        elif c == ";":
            i, nl = i + 1, True
        elif src.startswith("//", i):
            i = src.find("\n", i)
            i = n if i < 0 else i
        elif src.startswith("/*", i):
            depth, i = 1, i + 2
            while depth:
                if src.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                elif src.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                else:
                    if src[i] == "\n":
                        line, start = line + 1, i + 1
                    i += 1
        elif src[i:i + 2] in ('b"', 'f"', 'r"') or c == '"':
            at, prefix = i, c if c in "bfr" else ""
            i += 1 + len(prefix)
            parts, text = [], b""
            while src[i] != '"':
                c = src[i]
                if c == "\n":
                    fail("no closing quote")
                if c == "\\" and prefix != "r":
                    piece, i = escape(i + 1)
                    text += piece
                elif prefix == "f" and c in "{}" and src[i + 1] == c:
                    text, i = text + c.encode(), i + 2
                elif prefix == "f" and c == "{":
                    parts.append(text)
                    text, i = b"", i + 1
                    j, depth, quoted = i, 0, False
                    while quoted or depth or src[j] not in ":}":
                        if src[j] == '"' and src[j - 1] != "\\":
                            quoted = not quoted
                        elif not quoted:
                            depth += (src[j] in "([{") - (src[j] in ")]}")
                        j += 1
                    inner, i = src[i:j], j
                    form = ""
                    if src[i] == ":":
                        j = src.index("}", i)
                        form, i = src[i + 1:j], j
                    parts.append((lex(inner, name, line), form))
                    i += 1
                else:
                    text, i = text + c.encode(), i + 1
            i += 1
            if prefix == "f":
                parts.append(text)
            add({"b": "BYTES", "f": "FTEXT"}.get(prefix, "STR"), src[at:i], parts if prefix == "f" else text, at)
        elif c == "'":
            at = i
            if src[i + 1] == "\\":
                piece, j = escape(i + 2)
                value = ord(piece.decode())
            else:
                value, j = ord(src[i + 1]), i + 2
            if src[j] != "'":
                fail("a character has one letter")
            i = j + 1
            add("CHAR", src[at:i], value, at)
        elif c.isdigit():
            at, base = i, {"0x": 16, "0b": 2, "0o": 8}.get(src[i:i + 2], 10)
            if base != 10:
                i += 2
                while i < n and (src[i].isalnum() or src[i] == "_"):
                    i += 1
                add("INT", src[at:i], int(src[at + 2:i].replace("_", ""), base), at)
                continue
            while i < n and (src[i].isdigit() or src[i] == "_"):
                i += 1
            real = False
            if src[i:i + 1] == "." and src[i + 1:i + 2].isdigit():
                real, i = True, i + 1
                while i < n and (src[i].isdigit() or src[i] == "_"):
                    i += 1
            if src[i:i + 1] in ("e", "E"):
                j = i + 1 + (src[i + 1] in "+-")
                if src[j].isdigit():
                    real, i = True, j
                    while i < n and src[i].isdigit():
                        i += 1
            text = src[at:i].replace("_", "")
            add("FLOAT" if real else "INT", src[at:i], float(text) if real else int(text), at)
        elif c.isalpha() or c == "_":
            at = i
            while i < n and (src[i].isalnum() or src[i] == "_"):
                i += 1
            word = src[at:i]
            add("KEY" if word in HARD else "NAME", word, word, at)
        else:
            for op in OPS:
                if src.startswith(op, i):
                    at, i = i, i + len(op)
                    add("OP", op, op, at)
                    break
            else:
                fail(f"unexpected {c!r}")
    out.append(Tok("END", "", None, line, 1, True, True))
    return out


class Parser:
    def __init__(self, tokens, name=""):
        self.t, self.i, self.name, self.br, self.events = tokens, 0, name, ["{"], []

    # ---- tokens -------------------------------------------------------------------------------------
    def fail(self, text, tok=None):
        tok = tok or self.t[self.i]
        raise SyntaxProblem(f"{self.name}:{tok.line}:{tok.col}: {text}, found {tok.text!r}")

    def event(self, kind, text="", line=None):
        self.events.append((line or self.t[self.i].line, kind, text))

    @property
    def tok(self):
        return self.t[self.i]

    def fresh(self, tok=None):
        """Whether the token begins a line of its own (inside ( and [ line ends mean nothing)."""
        return (tok or self.t[self.i]).nl and self.br[-1] == "{"

    def at(self, *texts):
        tok = self.t[self.i]
        return tok.text in texts and tok.kind in ("OP", "KEY", "NAME")

    def word(self, *texts):
        return self.t[self.i].kind == "NAME" and self.t[self.i].text in texts

    def take(self, *texts):
        if self.at(*texts):
            self.i += 1
            return self.t[self.i - 1]
        return None

    def want(self, text):
        return self.take(text) or self.fail(f"expected {text!r}")

    def open(self, text):
        self.want(text)
        self.br.append(text)

    def close(self, text):
        self.want(text)
        self.br.pop()

    def name_(self):
        tok = self.t[self.i]
        if tok.kind != "NAME":
            self.fail("expected a name")
        self.i += 1
        return tok.text

    def items(self, end, one, lines=False):
        """X,* up to the closing bracket; with `lines` a line end separates as well."""
        out = []
        while not self.at(end):
            out.append(one())
            if not self.take(",") and not self.at(end) and not (lines and self.tok.nl):
                self.fail(f"expected ',' or {end!r}")
        return out

    def end_of_statement(self):
        if not (self.tok.nl or self.at("}") or self.tok.kind == "END"):
            self.fail("expected the end of the statement")

    # ---- declarations -------------------------------------------------------------------------------
    def file(self):
        out = []
        while self.tok.kind != "END":
            out.append(self.item())
        return out

    def item(self):
        attributes = []
        while self.take("@"):
            name = self.name_()
            arguments = []
            if self.at("(") and not self.tok.space:
                self.open("(")
                arguments = self.items(")", self.argument)
                self.close(")")
            attributes.append((name, arguments))
        self.take("pub")
        line = self.tok.line
        if self.at("fn"):
            return self.function(attributes)
        if self.take("struct"):
            name, gens = self.name_(), self.generics()
            fields, members, invariants = [], [], []
            if self.at("("):
                self.open("(")
                fields = [(str(i), y, None) for i, y in enumerate(self.items(")", self.type_))]
                self.close(")")
                return Node("struct", line, name, gens, fields, dict(tuple=True, members=[], invariants=[], attributes=attributes))
            self.open("{")

            def member():
                if self.at("fn"):
                    members.append(self.function([]))
                    return None
                if self.word("invariant"):
                    self.i += 1
                    self.clause_name()
                    invariants.append(self.expression())
                    return None
                field = self.name_()
                self.want(":")
                y = self.type_()
                return field, y, self.expression() if self.take("=") else None
            fields = [f for f in self.items("}", member, lines=True) if f]
            self.close("}")
            return Node("struct", line, name, gens, fields, dict(tuple=False, members=members, invariants=invariants, attributes=attributes))
        if self.take("enum"):
            name, gens = self.name_(), self.generics()
            base = self.type_() if self.take(":") else None
            self.open("{")

            def variant():
                word, fields, number = self.name_(), [], None
                if self.at("("):
                    self.open("(")

                    def part():
                        if self.tok.kind == "NAME" and self.t[self.i + 1].text == ":":
                            field = self.name_()
                            self.want(":")
                            return field, self.type_()
                        return None, self.type_()
                    fields = self.items(")", part)
                    self.close(")")
                if self.take("="):
                    number = self.expression()
                return word, fields, number
            variants = self.items("}", variant, lines=True)
            self.close("}")
            return Node("enum", line, name, gens, variants, base)
        if self.take("impl"):
            gens = self.generics()
            first, second = self.type_(), None
            if self.take("for"):
                second = self.type_()
            self.open("{")
            members = []
            while not self.at("}"):
                members.append(self.item())
            self.close("}")
            return Node("impl", line, first if second else None, second or first, members, gens)
        if self.at("const", "static"):
            self.i += 1
            name = self.name_()
            y = self.type_() if self.take(":") else None
            self.want("=")
            value = self.expression()
            self.end_of_statement()
            return Node("const", line, name, y, value)
        self.fail("expected a declaration")

    def generics(self):
        out = []
        if self.take("<"):
            while not self.take(">"):
                name, bounds = self.name_(), []
                if self.take(":"):
                    bounds.append(self.type_())
                    while self.take("+"):
                        bounds.append(self.type_())
                out.append((name, bounds))
                self.take(",")
        return out

    def function(self, attributes):
        line = self.want("fn").line
        name, gens = self.name_(), self.generics()
        self.open("(")

        def parameter():
            mut = bool(self.take("mut"))
            if self.take("self"):
                return "self", None, mut, None
            word = self.name_()
            self.want(":")
            y = self.type_()
            return word, y, mut, self.expression() if self.take("=") else None
        params = self.items(")", parameter)
        self.close(")")
        result = self.type_() if self.take("->") else None
        if self.take("!"):
            result = Node("yres", line, result or Node("ytuple", line, []), None if self.stop_of_type() else self.type_())
        clauses = []
        while self.word(*CLAUSES):
            word = self.name_()
            if word in ("requires", "ensures"):
                self.clause_name()
                label = None
                if self.tok.kind == "NAME" and self.t[self.i + 1].text == ":":
                    label = self.name_()
                    self.want(":")
                clauses.append((word, label, self.expression()))
            elif word in ("uses", "decreases", "where"):
                self.fail("clause not supported here")
        return Node("fn", line, name, params, result,
                    dict(gens=gens, clauses=clauses, body=self.block(), attributes=attributes))

    def stop_of_type(self):
        return self.at("{", ",", ")", "=", "]", ">") or self.word(*CLAUSES) or self.tok.kind == "END"

    # ---- types --------------------------------------------------------------------------------------
    def type_(self):
        y = self.base()
        line = self.tok.line
        while self.at("?", "??"):
            y = Node("yopt", line, y) if self.tok.text == "?" else Node("yopt", line, Node("yopt", line, y))
            self.i += 1
        if self.at("!") and not self.tok.nl:
            self.i += 1
            y = Node("yres", line, y, None if self.stop_of_type() else self.type_())
        return y

    def base(self):
        line = self.tok.line
        if self.at("["):
            self.open("[")
            y = self.type_()
            if self.take_semicolon():
                y = Node("yarr", line, y, self.expression())
            else:
                y = Node("yrun", line, y)
            self.close("]")
            return y
        if self.at("("):
            self.open("(")
            ys = self.items(")", self.type_)
            self.close(")")
            return ys[0] if len(ys) == 1 else Node("ytuple", line, ys)
        if self.take("mut"):
            return Node("ymut", line, self.base())
        if self.at("fn") or self.word("dyn"):
            dynamic = bool(self.word("dyn"))
            if dynamic:
                self.i += 1
                if not self.at("fn"):
                    return Node("ydyn", line, self.base())
            self.want("fn")
            self.open("(")
            ys = self.items(")", self.type_)
            self.close(")")
            return Node("yfn", line, ys, self.type_() if self.take("->") else None, dynamic)
        if self.take("Self"):
            return Node("yname", line, "Self", [])
        name = self.name_()
        while self.take("."):
            name += "." + self.name_()
        args = []
        if self.at("<"):
            args = self.type_args(name == "Tensor")
        return Node("yname", line, name, args)

    def take_semicolon(self):
        # `;` is a line end for the lexer; inside a type or a list it separates value and count
        return self.tok.nl and not self.at("]")

    def type_args(self, tensor=False):
        self.want("<")
        self.br.append("<")
        out = []
        while not self.at(">", ">>"):
            if self.at("[") and tensor and out:
                self.open("[")
                out.append(Node("ydims", self.tok.line, self.items("]", self.dimension)))
                self.close("]")
            elif self.tok.kind == "INT" or self.at("("):
                out.append(self.binary(7))
            else:
                out.append(self.type_())
            if not self.take(",") and not self.at(">", ">>"):
                self.fail("expected ',' or '>'")
        self.br.pop()
        if self.at(">>"):  # two brackets at once
            tok = self.t[self.i]
            self.t[self.i] = Tok("OP", ">", ">", tok.line, tok.col + 1, False, False)
        else:
            self.i += 1
        return out

    def dimension(self):
        if self.word("_"):
            self.i += 1
            return None
        return self.expression()

    # ---- statements ---------------------------------------------------------------------------------
    def block(self):
        line = self.tok.line
        self.open("{")
        out, last = [], None
        while not self.at("}"):
            node = self.statement()
            self.end_of_statement()
            out.append(node)
        self.close("}")
        if out and out[-1].kind == "do":
            last = out.pop().a
        return Node("block", line, out, last)

    def statement(self):
        tok, line = self.tok, self.tok.line
        nxt = self.t[self.i + 1]
        if self.at("let", "mut"):
            mut = self.t[self.i].text == "mut"
            if not mut and nxt.kind == "NAME" and self.t[self.i + 2].text == "[" and not self.t[self.i + 2].space:
                self.i += 1
                return self.tensor_let(line)
            self.i += 1
            pattern = self.pattern(mut)
            y = self.type_() if self.take(":") else None
            value = orelse = None
            if self.take("="):
                value = self.expression()
                if self.take("else"):
                    orelse = self.block()
            return Node("let", line, pattern, y, value, (mut, orelse))
        if tok.kind == "NAME" and nxt.text == ":" and self.t[self.i + 2].text in ("for", "while", "loop"):
            label = self.name_()
            self.want(":")
            node = self.statement()
            node.d = dict(node.d or {}, label=label)
            return node
        if self.word("par") and nxt.text in ("for", "(", "let"):
            self.i += 1
            arguments = []
            if self.at("("):
                self.open("(")
                arguments = self.items(")", self.argument)
                self.close(")")
            node = self.statement()
            node.d = dict(node.d or {}, par=arguments)
            return node
        strict = self.word("strict") and nxt.text == "for"
        if strict:
            self.i += 1
        if self.take("for"):
            pattern = self.pattern()
            self.want("in")
            source, invariants = self.expression(), self.loop_clauses()
            return Node("for", line, pattern, source, self.block(), dict(invariants=invariants, strict=strict))
        if self.take("while"):
            condition, invariants = self.condition(), self.loop_clauses()
            return Node("while", line, condition, None, self.block(), dict(invariants=invariants))
        if self.take("defer"):
            return Node("defer", line, self.expression())
        if self.word("assert"):
            self.i += 1
            value = self.expression()
            return Node("assert", line, value, self.expression() if self.take(",") else None)
        if self.at("break", "continue", "return"):
            return self.jump()
        node = self.expression()
        if self.tok.text in ASSIGN and self.tok.kind == "OP" and not (self.fresh() and self.tok.text != "="):
            op = self.t[self.i].text
            self.i += 1
            if node.kind in ("tuple", "list"):
                self.event("place", "a tuple stands on the left of an assignment", line)
            return Node("assign", line, node, op, self.expression())
        return Node("do", line, node)

    def clause_name(self):
        """`requires sorted: xs.is_sorted()`"""
        if self.tok.kind == "NAME" and self.t[self.i + 1].text == ":":
            self.i += 2

    def loop_clauses(self):
        out = []
        while self.word("invariant", "decreases"):
            word = self.name_()
            self.clause_name()
            value = self.expression()
            if word == "invariant":
                out.append(value)
        return out

    def jump(self):
        tok = self.t[self.i]
        self.i += 1
        value = label = None
        ends = self.tok.nl or self.at("}", ",", ")", "]") or self.tok.kind == "END"
        if tok.text == "return":
            if not ends:
                value = self.expression()
            return Node("return", tok.line, value)
        if not ends:
            label = self.name_()
        return Node(tok.text, tok.line, label)

    def tensor_let(self, line):
        name = self.name_()
        self.open("[")

        def index():
            word = self.name_()
            return word, self.expression() if self.take("in") else None
        indices = self.items("]", index)
        self.close("]")
        self.want("=")
        return Node("tlet", line, name, indices, self.expression())

    def condition(self):
        """'let' pattern '=' expr or an expression, joined by &&."""
        line, parts = self.tok.line, []
        while True:
            if self.take("let"):
                pattern = self.pattern()
                self.want("=")
                parts.append(Node("letcond", line, pattern, self.binary(2)))
            else:
                parts.append(self.binary(1) if not self.at("|", "||") else self.expression())
                if self.at("||"):  # a || b without let: an ordinary expression
                    self.fail("a condition with || needs parentheses beside let") if len(parts) > 1 else None
                    left = parts.pop()
                    while self.take("||"):
                        left = Node("or", line, left, self.and_())
                    parts.append(left)
            if not self.take("&&"):
                break
        return parts[0] if len(parts) == 1 else Node("allof", line, parts)

    # ---- expressions --------------------------------------------------------------------------------
    def expression(self):
        line = self.tok.line
        if self.at("|", "||"):
            return self.closure()
        if self.word("forall", "exists") and self.t[self.i + 1].kind == "NAME" and self.t[self.i + 2].text == "in":
            word, name = self.name_(), self.name_()
            self.want("in")
            source = self.expression()
            self.want(":")
            return Node("forall", line, word, name, source, self.expression())
        node = self.and_()
        while self.at("||") and self.goes_on():
            self.i += 1
            node = Node("or", line, node, self.and_())
        return node

    def goes_on(self):
        return not self.fresh() or self.tok.text in JOINS

    def and_(self):
        line = self.tok.line
        node = self.binary(1)
        while self.at("&&") and self.goes_on():
            self.i += 1
            node = Node("and", line, node, self.binary(1))
        return node

    def binary(self, level):
        line = self.tok.line
        if level == len(BINARY):
            return self.cast()
        if level == 1:
            first = self.range_()
            chain = [first]
            while self.tok.kind == "OP" and self.tok.text in COMPARE and self.goes_on():
                op = self.t[self.i].text
                self.i += 1
                chain += [op, self.range_()]
            if self.at("is") and self.goes_on():
                self.i += 1
                pattern = self.pattern()
                while self.at("|"):
                    self.event("is", "alternatives of a pattern after `is`")
                    self.i += 1
                    pattern = Node("por", line, [pattern, self.pattern()])
                return Node("is", line, first, pattern)
            return Node("compare", line, chain) if len(chain) > 1 else first
        node = self.binary(level + 1)
        while self.tok.kind == "OP" and self.tok.text in BINARY[level] and self.goes_on():
            op = self.t[self.i].text
            self.i += 1
            if op == "??" and self.at("return", "break", "continue"):
                self.event("jump", f"`?? {self.tok.text}`: a jump used as an expression")
                node = Node("else", line, node, self.jump())
                continue
            right = self.binary(level + 1)
            node = Node("else", line, node, right) if op == "??" else Node("binary", line, op, node, right)
        return node

    def range_(self):
        line = self.tok.line
        first = None
        if not self.at("..", "..="):
            first = self.binary(2)
        if self.at("..", "..=") and self.goes_on():
            closed = self.t[self.i].text == "..="
            self.i += 1
            last = None
            if not (self.at("]", ")", "{", ",") or self.fresh()):
                last = self.binary(2)
            return Node("range", line, first, last, closed)
        return first

    def cast(self):
        node = self.unary()
        while self.at("as") and self.goes_on():
            self.i += 1
            node = Node("as", self.tok.line, node, self.type_())
        return node

    def unary(self):
        tok = self.tok
        if tok.kind == "OP" and tok.text in ("-", "!", "~"):
            self.i += 1
            return Node("unary", tok.line, tok.text, self.unary())
        if self.take("mut"):
            return Node("mut", tok.line, self.postfix())
        return self.postfix()

    def argument(self):
        if self.at(".."):
            self.i += 1
            return "..", self.expression()
        if self.tok.kind == "NAME" and self.t[self.i + 1].text == ":":
            name = self.name_()
            self.want(":")
            return name, self.expression()
        return None, self.expression()

    def postfix(self):
        node = self.primary()
        while True:
            tok, line = self.tok, self.tok.line
            if self.at(".") :
                self.i += 1
                if self.tok.kind == "INT":
                    node = Node("field", line, node, self.tok.text)
                    self.i += 1
                elif self.tok.kind == "NAME" or self.at("None"):
                    node = Node("field", line, node, self.tok.text)
                    self.i += 1
                else:
                    self.fail("expected a name after '.'")
            elif self.fresh(tok) and not self.at("?"):
                return node
            elif self.at("("):
                self.open("(")
                arguments = self.items(")", self.argument)
                self.close(")")
                node = Node("call", line, node, arguments)
            elif self.at("["):
                self.open("[")
                node = Node("index", line, node, self.items("]", self.index))
                self.close("]")
            elif self.at("?"):
                self.i += 1
                node = Node("try", line, node)
            elif self.at("<") and node.kind in ("name", "field") and self.is_instance():
                node = Node("inst", line, node, self.type_args(node.kind == "name" and node.a == "Tensor"))
            else:
                return node

    def index(self):
        if self.at("^"):
            line = self.tok.line
            self.i += 1
            return Node("fromend", line, self.binary(4))
        if self.tok.kind == "NAME" and self.t[self.i + 1].text == "in":      # sum[s in 0..3](…)
            line, name = self.tok.line, self.name_()
            self.want("in")
            return Node("ranged", line, name, self.expression())
        return self.expression()

    def is_instance(self):
        """`f<int>(x)` or `List<int>.new()`: type arguments when ( or . follows the closing bracket."""
        i, brackets, tokens = self.i, list(self.br), list(self.t[self.i:self.i + 60])
        try:
            self.type_args(self.t[self.i - 1].text == "Tensor")
            found = self.at("(", ".") and not self.tok.nl
        except SyntaxProblem:
            found = False
        self.t[i:i + 60] = tokens
        self.i, self.br = i, brackets
        return found

    def closure(self):
        line, params = self.tok.line, []
        if not self.take("||"):
            self.want("|")
            self.br.append("|")
            while not self.at("|"):
                mut = bool(self.take("mut"))
                pattern = self.pattern(mut)
                params.append((pattern, self.type_() if self.take(":") else None, mut))
                self.take(",")
            self.br.pop()
            self.want("|")
        if self.at("{"):
            return Node("closure", line, params, self.block())
        body = self.expression()
        if self.tok.text in ASSIGN and self.tok.kind == "OP" and not self.fresh():
            self.event("assign", "an assignment is the body of a closure")
            op = self.t[self.i].text
            self.i += 1
            body = Node("block", line, [Node("assign", line, body, op, self.expression())], None)
        return Node("closure", line, params, body)

    def primary(self):
        tok, line = self.tok, self.tok.line
        kind = tok.kind
        if kind in ("INT", "FLOAT", "CHAR", "STR", "BYTES"):
            self.i += 1
            return Node(kind.lower(), line, tok.value)
        if kind == "FTEXT":
            self.i += 1
            parts = []
            for part in tok.value:
                if isinstance(part, tuple):
                    inner = Parser(part[0], self.name)
                    value = inner.expression()
                    if inner.tok.kind != "END":
                        inner.fail("the expression in braces ends too early")
                    self.events += inner.events
                    part = (value, part[1])
                parts.append(part)
            return Node("ftext", line, parts)
        if self.at("true", "false"):
            self.i += 1
            return Node("bool", line, tok.text == "true")
        if self.take("None"):
            return Node("none", line)
        if self.take("self"):
            return Node("name", line, "self")
        if self.take("Self"):
            return Node("name", line, "Self")
        if self.at("("):
            self.open("(")
            values = self.items(")", self.expression)
            comma = self.t[self.i - 1].text == ","
            self.close(")")
            return values[0] if len(values) == 1 and not comma else Node("tuple", line, values)
        if self.at("["):
            self.open("[")
            if self.at("]"):
                self.close("]")
                return Node("list", line, [])
            first = self.expression()
            if self.take_semicolon_in_list():
                node = Node("repeat", line, first, self.expression())
                self.close("]")
                return node
            values = [first]
            if self.take(","):
                values += self.items("]", self.expression)
            self.close("]")
            return Node("list", line, values)
        if self.at("{"):
            return self.block()
        if self.take("if"):
            condition, then, other = self.condition(), self.block(), None
            if self.at("else") :
                self.i += 1
                other = self.primary() if self.at("if") else self.block()
            return Node("if", line, condition, then, other)
        if self.take("match"):
            value = self.expression()
            self.open("{")
            arms = []
            while not self.at("}"):
                pattern = self.pattern()
                if self.at("|"):
                    pattern = Node("por", line, [pattern])
                    while self.take("|"):
                        pattern.a.append(self.pattern())
                guard = self.expression() if self.take("if") else None
                self.want("=>")
                arms.append((pattern, guard, self.arm_body()))
                if not self.take(",") and not self.tok.nl and not self.at("}"):
                    self.fail("expected ',' or a line end after an arm")
            self.close("}")
            return Node("match", line, value, arms)
        if self.take("loop"):
            return Node("loop", line, None, None, self.block(), {})
        if self.word("spawn", "attempt", "scope", "region") and self.t[self.i + 1].text == "{":
            word = self.name_()
            return Node(word, line, self.block())
        if self.word("spawn") and not self.t[self.i + 1].nl and self.t[self.i + 1].kind == "NAME":
            self.i += 1
            return Node("spawn", line, self.expression())
        if self.at("return", "break", "continue"):
            self.event("jump", f"`{tok.text}` used as an expression")
            return self.jump()
        if kind == "NAME":
            self.i += 1
            return Node("name", line, tok.text)
        self.fail("expected an expression")

    def take_semicolon_in_list(self):
        # The lexer turned `;` into a line end; a list element is otherwise followed by , or ]
        return not self.at(",", "]")

    def arm_body(self):
        if self.at("{"):
            return self.block()
        line = self.tok.line
        if self.at("return", "break", "continue"):
            self.event("jump", f"`=> {self.tok.text}`: a jump is the body of an arm")
            return self.jump()
        body = self.expression()
        if self.tok.text in ASSIGN and self.tok.kind == "OP" and not self.fresh():
            self.event("assign", "an assignment is the body of an arm")
            op = self.t[self.i].text
            self.i += 1
            return Node("block", line, [Node("assign", line, body, op, self.expression())], None)
        return body

    # ---- patterns -----------------------------------------------------------------------------------
    def pattern(self, mut=False):
        tok, line = self.tok, self.tok.line
        if self.take("mut"):
            return Node("pbind", line, self.name_(), None, True)
        if tok.kind in ("INT", "FLOAT", "CHAR", "STR") or self.at("-", "true", "false", "None"):
            low = self.literal()
            if self.at("..", "..="):
                closed = self.t[self.i].text == "..="
                self.i += 1
                return Node("prange", line, low, self.literal(), closed)
            return Node("plit", line, low)
        if self.at("("):
            self.open("(")
            parts = self.items(")", lambda: self.pattern(mut))
            self.close(")")
            return parts[0] if len(parts) == 1 else Node("ptuple", line, parts)
        if self.at("["):
            self.open("[")
            front, back, rest = [], [], False
            while not self.at("]"):
                if self.take(".."):
                    rest = self.name_() if self.tok.kind == "NAME" else True
                else:
                    (back if rest else front).append(self.pattern(mut))
                self.take(",")
            self.close("]")
            return Node("prun", line, front, back, rest)
        name = self.name_()
        if name == "_":
            return Node("pwild", line)
        path = [name]
        while self.at("."):
            self.i += 1
            path.append(self.name_())
        if self.at("(") and not self.fresh():
            self.open("(")

            def part():
                if self.tok.kind == "NAME" and self.t[self.i + 1].text == ":":
                    field = self.name_()
                    self.want(":")
                    return field, self.pattern(mut)
                return None, self.pattern(mut)
            parts = self.items(")", part)
            self.close(")")
            return Node("pctor", line, path, parts)
        if len(path) > 1:
            return Node("pctor", line, path, [])
        if self.take("@"):
            return Node("pbind", line, name, self.pattern(mut), mut)
        return Node("pbind", line, name, None, mut)

    def literal(self):
        if self.at("-"):
            line = self.tok.line
            self.i += 1
            return Node("unary", line, "-", self.primary())
        return self.primary()


def parse(source, name=""):
    parser = Parser(lex(source, name), name)
    return parser.file(), parser.events


if __name__ == "__main__":
    import sys
    from pathlib import Path
    for file in sys.argv[1:]:
        try:
            tree, events = parse(Path(file).read_text(), Path(file).name)
            print(f"{Path(file).name}: {len(tree)} declarations")
            for line, kind, text in events:
                print(f"  {line}: {kind}: {text}")
        except SyntaxProblem as problem:
            print(problem)
