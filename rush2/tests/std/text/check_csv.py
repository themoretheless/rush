#!/usr/bin/env python3
"""check_csv.py [COUNT] [SEED]   std/csv.rush against Python's csv

Tables that Python has written are read, and structures that we write are read by Python. Python takes every text; ours refuses rows of
different lengths, quotes inside of a cell and text behind a closing quote, so those are found here with a small machine of their own."""
import csv
import io
import sys

from common import arguments, compare, damaged, quote


def strict(t, sep):
    """The rows, or None: a state for each character, as RFC 4180 has it"""
    rows, row, cell, state, i = [], [], "", "start", 0
    while i <= len(t):
        c = t[i] if i < len(t) else "end"
        end = c in ("end", "\n") or t[i:i + 2] == "\r\n"
        if state == "quoted":
            if c == "end":
                return None
            if c == '"' and t[i + 1:i + 2] == '"':
                cell += '"'
                i += 1
            elif c == '"':
                state = "closed"
            else:
                cell += c
        elif end or c == sep:
            if c == "end" and state == "start" and not row:
                break
            row.append(cell)
            cell, was, state = "", state, "start"
            if end:
                if not (row == [""] and was == "start" and (not rows or len(rows[0]) != 1) ):
                    rows.append(row)
                row = []
                i += c == "\r"
            if c == "end":
                break
        elif state == "closed" or c == '"' and state == "plain":
            return None
        elif c == '"':
            state = "quoted"
        else:
            cell += c
            state = "plain"
        i += 1
    return rows if all(len(r) == len(rows[0]) for r in rows) else None


HEAD = """
struct Line { id: int, word: str, ratio: f64?, on: bool = true }
fn read(t: str, sep: char) { print(match csv.rows(t, sep) { Ok(r) => json.stringify(r), Err(_) => "Err" }) }
fn write(xs: [Line], sep: char) { print(json.stringify(csv.stringify(xs, sep))) }"""


def main():
    import json
    n, rnd = arguments(150)
    cells = ["", "a", "12", "a b", "x,y", "x;y", 'say "hi"', '"', "two\nlines", "cr\r\nlf", "é", " blank ", "a\rb"]
    cases = []
    for i in range(3 * n):
        sep, k = rnd.choice(",;\t"), rnd.choice([1, 2, 2, 3, 5])
        f = io.StringIO()
        csv.writer(f, delimiter=sep, lineterminator=rnd.choice(["\n", "\r\n"])).writerows([[rnd.choice(cells) for _ in range(k)] for _ in range(rnd.randrange(5))])
        t = f.getvalue()
        if i % 3 == 2:
            t = "".join(chr(c & 127) for c in damaged(t.encode(), rnd))
        elif i % 3 == 1:
            t = "".join(rnd.choice([sep, sep, '"', '"', "\n", "a", "b", "\r\n"]) for _ in range(rnd.randrange(12)))
        want = strict(t, sep)
        if i % 3 == 0:                                            # the machine agrees with Python where nothing is wrong
            theirs = [r for r in csv.reader(io.StringIO(t, newline=""), delimiter=sep)]
            assert want == [r for r in theirs if r] or "\r" in t.replace("\r\n", ""), (t, want, theirs)
        cases.append(("read(%s, %s)" % (quote(t), "'\\t'" if sep == "\t" else "'%s'" % sep), "Err" if want is None else json.dumps(want, ensure_ascii=False, separators=(",", ":"))))
    for i in range(n):
        rows = [(rnd.randrange(-9, 99), rnd.choice(cells), rnd.choice([None, 0.5, 1e20, 3.0]), rnd.random() < .5) for _ in range(rnd.randrange(4))]
        sep = rnd.choice(",;")
        lit = ", ".join("Line(%d, %s, %s, %s)" % (a, quote(b), "None" if c is None else "Some(%s)" % repr(c).replace("+", ""), str(d).lower()) for a, b, c, d in rows)
        f = io.StringIO()
        w = csv.writer(f, delimiter=sep, lineterminator="\n")
        w.writerow(["id", "word", "ratio", "on"])
        w.writerows([a, b, "" if c is None else repr(c).replace("+", ""), str(d).lower()] for a, b, c, d in rows)
        cases.append(("write([%s], '%s')" % (lit, sep), json.dumps(f.getvalue(), ensure_ascii=False)))
    return bool(compare("csv", HEAD, cases))


sys.exit(main())
