#!/usr/bin/env python3
"""onmodel.py [--test] [--rights TEXT] [--allow RIGHT]... FILE.rush [argument...]   runs a program that uses the system layer without a compiler.

The meaning of the program comes from the reference model of the language (tests/lang/tools/model). The modules of the
layer, std/*.rush, are loaded beside the program as they are written. `extern fn` calls the real assembly, built as a
library (RUSH_SYSLIB). Added here, because the model does not know it: Ptr and the builtins of std/sys.rush, resources
(closed when the function that has them ends), tasks that go on while another one waits for the system.
"""
import ctypes
import os
import re
import sys
import threading
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tests/lang/tools/model"))
import interp  # noqa: E402
import lib  # noqa: E402
import values  # noqa: E402
from interp import Env, Frame, Interp, Return, TmpP, walk  # noqa: E402
from lexer import Ask, Reject  # noqa: E402
from parser import N  # noqa: E402
from values import (INTS, KINDS, UNIT, Char, EnumV, ErrorV, Flt, Int, ListV, MapV, OptV, PyFn, ResV, Shared, Str, StructV, Trap,  # noqa: E402
                    TupV, TypeV, say, typeof)

M64 = (1 << 64) - 1
BYTE = [Int(i, "u8") for i in range(256)]
ETIMEDOUT = -60
EAGAIN = 35


def load_syslib():
    path = os.environ.get("RUSH_SYSLIB", os.path.join(ROOT, "build/libsys.dylib"))
    return ctypes.CDLL(path)


SYS = load_syslib()


def native(name):
    f = getattr(SYS, name)
    f.restype = ctypes.c_int64
    return f


def rt(name, *args):
    return native(name)(*[ctypes.c_uint64(a & M64) for a in args])


# ---- faster copies: the model copies every value it touches ------------------------------------------------------
slow_copy = values.copyv
FLAT = (Int, Flt, Char, bool)


class OwnV(StructV):
    """A resource: exists once."""
    __slots__ = ("closed", "kept")

    def __init__(self, d, targs, f):
        super().__init__(d, targs, f)
        self.closed, self.kept = False, False


def copyv(v):
    if isinstance(v, OwnV):
        return v
    if isinstance(v, ListV) and v.items and type(v.items) is list and isinstance(v.items[0], FLAT) and isinstance(v.items[-1], FLAT):
        return ListV(list(v.items), v.t, "run" if v.k == "mrun" else v.k, v.lit)
    return slow_copy(v)


values.copyv = interp.copyv = lib.copyv = copyv


def owned(v, out, seen=None):
    """All resources inside of a value."""
    if isinstance(v, OwnV):
        out.append(v)
    elif isinstance(v, StructV):
        for x in v.f.values():
            owned(x, out)
    elif isinstance(v, EnumV):
        for x in v.p:
            owned(x, out)
    elif isinstance(v, (ListV, TupV)):
        if v.items and not isinstance(v.items[0], FLAT) or isinstance(v, TupV):
            for x in v.items:
                owned(x, out)
    elif isinstance(v, (OptV, ResV)):
        owned(v.v, out)
    elif isinstance(v, MapV):
        for p in v.d.values():
            owned(p[1], out)
    elif isinstance(v, Shared) and v.k == "Mutex":
        owned(v.v, out)
    elif isinstance(v, Shared) and v.k == "Channel":
        for x in v.q:
            owned(x, out)
    return out


# ---- memory --------------------------------------------------------------------------------------------------------

class PtrV(Shared):
    """An address: a number, bytes that are only read, a place that is written back, the spare room of a list."""

    def __init__(self, how, x, n=0):
        super().__init__("Ptr")
        self.how, self.x, self.n = how, x, n

    def open(self, keep, after):
        if self.how == "address":
            return self.x + self.n
        if self.how == "bytes":
            b = ctypes.create_string_buffer(self.x, max(1, len(self.x)))
            keep.append(b)
            return ctypes.addressof(b)
        if self.how == "texts":
            words = []
            for t in self.x:
                b = ctypes.create_string_buffer(t.b, max(1, len(t.b)))
                keep.append(b)
                words += [ctypes.addressof(b), len(t.b)]
            a = (ctypes.c_uint64 * max(1, len(words)))(*words)
            keep.append(a)
            return ctypes.addressof(a)
        if self.how == "spare":
            keep.append(self.x)
            return ctypes.addressof(self.x)
        v = self.x.get()
        raw = bytes(pack(v, keep, after))
        b = ctypes.create_string_buffer(raw, max(1, len(raw)))
        keep.append(b)
        place = self.x

        def back():
            new, now = unpack(b.raw, 0, v)[0], place.get()
            if isinstance(now, ListV) and now.k == "mrun":           # a run of somebody else: its elements change
                for i, x in enumerate(new.items):
                    now.items[i] = x
            else:
                place.set(new)
        after.append(back)
        return ctypes.addressof(b)


def align(out, n):
    out.extend(b"\0" * (-len(out) % n))


def pack(v, keep, after, out=None):
    out = bytearray() if out is None else out
    if v is True or v is False:
        out.append(int(v))
    elif isinstance(v, Int):
        n = 8 if v.t == "lit" else INTS[v.t] // 8
        align(out, n)
        out += (v.v & (1 << 8 * n) - 1).to_bytes(n, "little")
    elif isinstance(v, Str):
        align(out, 8)
        b = ctypes.create_string_buffer(v.b, max(1, len(v.b)))
        keep.append(b)
        out += ctypes.addressof(b).to_bytes(8, "little") + len(v.b).to_bytes(8, "little")
    elif isinstance(v, PtrV):
        align(out, 8)
        out += v.open(keep, after).to_bytes(8, "little")
    elif isinstance(v, ListV) and v.items and isinstance(v.items[0], Int) and v.items[0].t == "u8":
        out += bytes(x.v for x in v.items)
    elif isinstance(v, (ListV, TupV)):
        for x in v.items:
            pack(x, keep, after, out)
    elif isinstance(v, StructV):
        for x in v.f.values():
            pack(x, keep, after, out)
    else:
        raise Exception("no layout for %r" % (typeof(v),))
    return out


def unpack(b, at, like):
    if like is True or like is False:
        return b[at] != 0, at + 1
    if isinstance(like, Int):
        t = "int" if like.t == "lit" else like.t
        n = INTS[t] // 8
        at = (at + n - 1) // n * n
        return Int(int.from_bytes(b[at:at + n], "little", signed=t[0] == "i"), t), at + n
    if isinstance(like, ListV) and like.items and isinstance(like.items[0], Int) and like.items[0].t == "u8":
        n = len(like.items)
        return ListV([BYTE[x] for x in b[at:at + n]], like.t, like.k), at + n
    if isinstance(like, (ListV, TupV)):
        xs = []
        for x in like.items:
            y, at = unpack(b, at, x)
            xs.append(y)
        return (TupV(xs) if isinstance(like, TupV) else ListV(xs, like.t, like.k)), at
    if isinstance(like, Str):                                         # nothing below the library makes a text in a record
        return like, (at + 7) // 8 * 8 + 16
    if isinstance(like, PtrV):
        at = (at + 7) // 8 * 8
        return PtrV("address", int.from_bytes(b[at:at + 8], "little")), at + 8
    if isinstance(like, StructV):
        f = {}
        for k, x in like.f.items():
            f[k], at = unpack(b, at, x)
        return StructV(like.d, like.targs, f), at
    raise Exception("no layout for %r" % (typeof(like),))


def run_v(b):
    return ListV([BYTE[x] for x in b], "u8", "run")


def bytes_of(v):
    return v.b if isinstance(v, Str) else bytes(x.v for x in v.items)


# ---- the functions of std/sys.rush that need more than a call ------------------------------------------------------
HERE_NOW = threading.local()


MODS = {}


class Prog:
    args = []


def n_spare(m, a, line):
    HERE_NOW.spare = ctypes.create_string_buffer(max(1, a[1].v))
    return PtrV("spare", HERE_NOW.spare)


def n_filled(m, a, line):
    n = a[1].v
    if n > 0:
        v = a[0].get()
        a[0].set(ListV(list(v.items) + [BYTE[x] for x in HERE_NOW.spare.raw[:n]], "u8", "List"))
    return Int(n)


def n_arg_bytes(m, a, line):
    return run_v(os.fsencode(Prog.args[a[0].v]))


REGION = (ctypes.c_uint64 * 16)()


def n_map_file(m, a, line):
    base = ctypes.addressof(REGION)
    base += -base % 16
    out = ctypes.c_uint64(0)
    r = rt("rt_file_map_into", base, a[0].v, a[1].v, ctypes.addressof(out))
    return TupV([run_v(ctypes.string_at(out.value, a[1].v) if r == 0 else b""), Int(r)])


def n_sleep(m, a, line):
    end = rt("rt_now") + a[0].v
    while rt("rt_now") < end:
        m.lib.rest(min(end - rt("rt_now"), 2000000))
    return Int(0)


def n_out(m, a, line):
    m.out.raw(bytes_of(a[0]))
    return UNIT


def n_err(m, a, line):
    m.err.raw(bytes_of(a[0]))
    return UNIT


def n_in(m, a, line):
    b = os.read(0, a[1].v)
    v = a[0].get()
    a[0].set(ListV(list(v.items) + [BYTE[x] for x in b], "u8", "List"))
    return Int(len(b))


def n_exit(m, a, line):
    m.out.flush()
    m.err.flush()
    os._exit(a[0].v & 255)


def n_write2(m, a, line):
    """Goes on where it stopped when other tasks ran in between."""
    data = bytes_of(a[1]) + bytes_of(a[2])
    end, at = a[3].v, 0
    while at < len(data):
        try:
            at += os.write(a[0].v, data[at:at + 1048576])
        except BlockingIOError:
            if rt("rt_now") >= end:
                return Int(ETIMEDOUT)
            m.lib.rest(1000000)
        except OSError as e:
            return Int(-e.errno)
    return Int(0)


NATIVE = {
    "spare": n_spare, "filled": n_filled, "arg_count": lambda m, a, line: Int(len(Prog.args)), "arg_bytes": n_arg_bytes,
    "map_file": n_map_file, "sleep": n_sleep, "out_bytes": n_out, "err_bytes": n_err, "out_flush": lambda m, a, line: m.out.flush() or Int(0),
    "in_read": n_in, "proc_exit": n_exit, "io_write2": n_write2, "io_write": lambda m, a, line: n_write2(m, [a[0], a[1], Str(b""), a[2]], line),
}


def mem_call(name, a):
    """The operations of the compiler in the module mem of the core library."""
    if name == "text_ptr":
        return PtrV("bytes", a[0].b)
    if name == "ptr":
        return PtrV("texts", a[0].items) if a[0].items and isinstance(a[0].items[0], Str) else PtrV("bytes", bytes_of(a[0]))
    if name == "run":
        return run_v(ctypes.string_at(a[0].x + a[0].n, a[1].v) if a[1].v > 0 else b"")
    raise Exception("mem." + name)


# Place of the deadline among the arguments of the calls that wait
LEFT = []


class Exit(interp.Exit):
    def __init__(self, status):
        super().__init__(status)
        self.status = status
        LEFT.append(status)


interp.Exit = Exit
WAITING = {"rt_fd_ready": 2, "rt_io_read": 3, "rt_queue_wait": 3, "rt_net_accept": 2, "rt_net_read_from": 4, "rt_proc_wait": 1, "rt_answer_wait": 1,
           "rt_net_send_to": 4}


class Out:
    """print goes to the real output at once, so that pieces written by the library stand in the right order."""

    def __init__(self, fd):
        self.f = os.fdopen(os.dup(fd), "wb")

    def append(self, line):
        self.f.write(line.encode("utf-8") + b"\n")

    def raw(self, b):
        self.f.write(b)

    def flush(self):
        self.f.flush()

    def __iter__(self):
        return iter(())


# Methods that the specification has and the model does not
RUN_MORE = ("lower_bound", "upper_bound", "partition_point", "is_sorted", "split_at", "ends_with")
STR_MORE = ("slice", "rsplit_once")
RES_MORE = ("err", "context")
WRITER = {"writeln": "line", "write_spaces": "pad"}

# Names of the declarations (spec/api) that the model still knows under an older one
OLD = {"byte_at": "byte", "to_uppercase": "upper", "to_lowercase": "lower", "is_uppercase": "is_upper", "is_lowercase": "is_lower",
       "split_whitespace": "words", "step_by": "step", "mod_floor": "mod", "wrapping": "wrap", "saturating": "sat", "from_bits": "bits",
       "to_string": "text", "len_utf8": "len", "rotate_left": "rotl", "rotate_right": "rotr", "to_digit": "digit",
       "fetch_add": "add", "fetch_sub": "sub", "compare_exchange": "cas", "lock": "with", "is_finished": "done"}
OLD = {} if "byte_at" in lib.STRM else OLD

# ---- the model with memory and resources ------------------------------------------------------------------------------

class Lib(lib.Lib):
    def spawn(self, n, env):
        t = super().spawn(n, env)
        if getattr(getattr(n.e, "f", None), "name", "") == "beside":        # it belongs to the HttpServer, not to the function
            self.mine().remove(t)
            for a in n.e.args:
                for x in owned(self.m.ev(a.e, env), []):
                    x.kept = True                                 # it has moved into the task
        return t

    def rest(self, ns):
        """Lets other tasks run; when none can, the thread sleeps."""
        me = self.cur
        nxt = self.pick(me)
        if nxt is not None:
            self.switch(me, nxt)
            if self.dead:
                raise lib.Stop()
        else:
            threading.Event().wait(ns / 1e9)

    def static_call(self, ty, name, targs, n, f, env, want):
        if isinstance(ty, tuple) and ty[0] == "Ptr":
            a = n.args[0].e if n.args else None
            if name == "empty":
                return PtrV("address", 16)
            if name == "of":
                e, i = a.place, 0
                if e.k == "index":                                   # the first element stands for the whole run
                    i = self.m.ev(e.idx[0].e if hasattr(e.idx[0], "e") else e.idx[0], env).v
                    e = e.e
                if i != 0:
                    raise Exception("Ptr.of an element that is not the first one")
                return PtrV("place", self.m.place(e, env))
            return PtrV("address", self.m.ev(a, env).v)
        if ty == "str" and name in ("from_utf8", "from_utf8_lossy"):
            b = bytes_of(self.m.ev(n.args[0].e, env))
            if name == "from_utf8_lossy":
                return Str(b.decode("utf-8", "replace"))
            try:
                b.decode("utf-8")
                return ResV(True, Str(b), ("str", "Error"))
            except UnicodeDecodeError as e:
                return ResV(False, ErrorV("byte %d is not valid UTF-8" % e.start, "Format"), ("str", "Error"))
        if ty in INTS and name in ("sat", "saturating"):
            v = self.m.ev(n.args[0].e, env)
            if isinstance(v, Flt):                                   # the nearest value, 0 for what is no number
                k = INTS[ty] - (ty[0] == "i")
                lo, hi = -(1 << k) if ty[0] == "i" else 0, (1 << k) - 1
                return Int(0 if v.v != v.v else max(lo, min(hi, int(max(-1e300, min(1e300, v.v))))), ty)
        if ty in INTS and name in ("from_le_bytes", "from_be_bytes"):
            b = bytes_of(self.m.ev(n.args[0].e, env))
            return Int(int.from_bytes(b, "little" if name == "from_le_bytes" else "big", signed=ty[0] == "i"), ty)
        return super().static_call(ty, name, targs, n, f, env, want)

    def call(self, name, targs, n, env, want):
        if name != "Error" or name in self.m.names and self.m.names[name]:
            return super().call(name, targs, n, env, want)
        got = {"text": None, "kind": "Other", "cause": None}
        for i, a in enumerate(n.args):
            k = a.name or ("text", "kind", "cause")[i]
            got[k] = self.m.own(a.e, env, "str" if k == "text" else ("adt", self.m.names["ErrorKind"][0], ()) if k == "kind" else None)
        k = got["kind"]
        return ErrorV(got["text"].s, k if isinstance(k, str) or k.p else self.variant(k), got["cause"])

    def variant(self, k):
        return k.d.variants[k.i].name

    def method(self, p, v, name, targs, n, f, env, want):
        if isinstance(v, values.ErrorV) and name == "context":
            return ErrorV("%s: %s" % (self.m.ev(n.args[0].e, env).s, v.text), v.kind, v)
        if isinstance(v, ResV) and name in RES_MORE:
            if name == "err":
                return OptV(not v.ok, None if v.ok else v.v, "Error")
            return v if v.ok else ResV(False, ErrorV("%s: %s" % (self.m.ev(n.args[0].e, env).s, v.v.text), v.v.kind, v.v), v.t)
        if isinstance(v, Str) and name in WRITER and OLD:
            name = WRITER[name]
        if isinstance(v, Str) and name in STR_MORE:
            if name == "rsplit_once":
                a, q, b = v.b.rpartition(self.m.ev(n.args[0].e, env).b)
                return OptV(bool(q), TupV([Str(a), Str(b)]) if q else None)
            at = [max(0, min(self.m.ev(a.e, env).v, len(v.b))) for a in n.args] + [len(v.b)] * (2 - len(n.args))
            at = [next(j for j in range(i, -1, -1) if j == len(v.b) or v.b[j] & 0xC0 != 0x80) for i in at]
            return Str(v.b[at[0]:max(at)])
        if isinstance(v, PtrV):
            i = self.m.ev(n.args[0].e, env).v if n.args else 0
            if name == "load":
                return BYTE[ctypes.string_at(v.x + v.n + i, 1)[0]]
            return PtrV(v.how, v.x, v.n + i)
        if name == "close" and isinstance(v, (OwnV, StructV)):       # a structure that contains resources closes them all
            return Int([self.m.shut_own(x) for x in reversed(owned(v, []))][-1])
        if isinstance(v, ListV) and name in RUN_MORE:
            m = self.m
            if name == "split_at":
                i = m.ev(n.args[0].e, env).v
                return TupV([ListV(v.items[:i], v.t, "run"), ListV(v.items[i:], v.t, "run")])
            if name == "ends_with":
                q = m.ev(n.args[0].e, env).items
                return len(q) <= len(v.items) and all(m.compare(a, b, n.line) == 0 for a, b in zip(v.items[len(v.items) - len(q):], q))
            if name == "is_sorted":
                return all(m.compare(a, b, n.line) <= 0 for a, b in zip(v.items, v.items[1:]))
            a, b = 0, len(v.items)
            key = m.own(n.args[0].e, env, v.t) if name != "partition_point" else m.ev(n.args[0].e, env)
            while a < b:
                i = (a + b) // 2
                if name == "partition_point":
                    below = m.call_value(key, [v.items[i]], n.line) is True
                else:
                    c = m.compare(v.items[i], key, n.line)
                    below = c < 0 or c == 0 and name == "upper_bound"
                a, b = (i + 1, b) if below else (a, i)
            return Int(a)
        return super().method(p, v, name, targs, n, f, env, want)

    def module_call(self, mod, name, targs, n, f, env, want):
        if mod == "mem":
            return mem_call(name, [self.m.ev(a.e, env) for a in n.args])
        return super().module_call(mod, name, targs, n, f, env, want)

    def has(self, v, name):
        if name == "close" and isinstance(v, (OwnV, StructV)) and owned(v, []) or isinstance(v, ListV) and name in RUN_MORE or isinstance(v, Str) and (name in STR_MORE or name in WRITER):
            return True
        return isinstance(v, ResV) and name in RES_MORE or isinstance(v, values.ErrorV) and name == "context" or super().has(v, name)

    def shared_method(self, v, name, n, f, env):
        if v.k == "Task" and name == "join" and OLD:
            name = "wait"
        if v.k == "Once" and name == "get":
            if not v.done:
                v.v, v.done = v.f(), True
            return v.v
        if v.k == "Atomic" and name in ("add", "sub", "max", "min"):      # they give the value before
            old = v.v
            super().shared_method(v, name, n, f, env)
            return old
        r = super().shared_method(v, name, n, f, env)
        for x in owned(v, []):
            x.kept = True
        return r

    def getfield(self, o, name, line, col):
        if isinstance(o, values.RangeV) and name in ("from", "to"):
            return Int(o.a if name == "from" else o.b, "int")
        if isinstance(o, values.ErrorV) and name == "kind" and not isinstance(o.kind, str):
            return o.kind
        if isinstance(o, values.ErrorV) and name == "cause":
            return OptV(o.cause is not None, o.cause, "Error")
        if isinstance(o, lib.FieldD) and name == "doc":
            return Str(self.m.docs.get((o.d.line, o.d.name), ""))
        return super().getfield(o, name, line, col)


lib.Lib = Lib
lib.PRELUDE = re.sub(r"enum ErrorKind \{[^}]*\}", "enum ErrorKind { Other, NotFound, Denied, Exists, Timeout, Cancelled, Closed, Format, TooBig, "
                     "Unsupported, NotAFile, NotAFolder, NotEmpty, BadName, NoSpace, Refused, Unreachable, NotTrusted, Status(int), Trap }", lib.PRELUDE)
interp.BUILTIN_TYPES.add("Ptr")
interp.MODULES.add("mem")


class Model(Interp):
    def __init__(self, files, docs):
        self.docs = docs
        self.local = threading.local()
        super().__init__(files)
        self.out, self.err = Out(1), Out(2)

    def collect(self, m):
        """Functions and constants of a library module are known by its name only; native code is allowed there."""
        for d in m.ast.items if m.name in MODS else []:
            for x in [d] + list(getattr(d, "fns", None) or []):
                if "extern" in (getattr(x, "flags", None) or ()):
                    x.flags = [f for f in x.flags if f != "extern"]
                x.attrs = [a for a in getattr(x, "attrs", None) or [] if a[0] not in ("trusted", "lang", "reads", "writes", "keeps")]
        super().collect(m)
        if m.name in MODS and m.name != "core":
            for d in m.ast.items:
                if d.k in ("fn", "const", "static") and d in self.names.get(d.name, []):
                    self.names[d.name].remove(d)

    def ty(self, n, fr):
        if n.k == "tname" and len(n.path) == 1 and n.path[0] in ("Ptr", "Region"):
            return ("Ptr", self.ty(n.args[0], fr)) if n.path[0] == "Ptr" else "int"
        if n.k == "tname" and n.path == ["Range"]:
            return ("Range", "int")
        return super().ty(n, fr)

    def int_op(self, o, a, b, line, col):
        """Bits, wrapping and saturating: the narrower side is widened when that loses nothing (2.1 rule 3)."""
        if o not in ("+", "-", "*", "/", "%", "<<", ">>") and a.t != b.t and "lit" not in (a.t, b.t):
            for x, y in ((a.t, b.t), (b.t, a.t)):
                if INTS[x] < INTS[y] and (x[0] == "u" or y[0] == "i"):
                    a, b = Int(a.v, y), Int(b.v, y)
                    break
        return super().int_op(o, a, b, line, col)

    def conv(self, v, t, line, col=0, node=None):
        if isinstance(v, PtrV):
            return v
        if isinstance(v, OwnV):
            return v if not (isinstance(t, tuple) and t[0] in ("opt", "res")) else super().conv(v, t, line, col, node)
        if isinstance(v, ListV) and isinstance(t, tuple) and t[0] in ("run", "List", "mrun") and v.t == t[1] and not v.lit and t[1] in ("u8", "int"):
            return ListV(list(v.items), v.t, "run" if t[0] == "mrun" else t[0])
        return super().conv(v, t, line, col, node)

    def show_impl(self, v):
        if isinstance(v, (StructV, EnumV)):
            for im, sub in self.impls_for(typeof(v)):
                if im.trait is not None and im.trait.path[-1] == "Show":
                    w = TmpP(Str(b"", "String"))
                    self.call_fn(im.fns[0], [w], im.line, slf=v, sub=sub, selft=typeof(v))
                    return w.get().s
        return None

    def ev(self, n, env, want=None):
        """An f-string where a function is wanted that gives a Template (2.6)."""
        if n.k in ("fstr", "str") and isinstance(want, tuple) and want[0] == "fn" and self.template(want[2]) is not None:
            return PyFn(lambda args, line: super(Model, self).ev(n, env, want[2]))
        return super().ev(n, env, want)

    def value_of(self, v, line):
        """What a template carries: a type that says itself how it is printed is a text there, like an error or a date."""
        if isinstance(v, ErrorV) or not isinstance(v, (bool, Int, Flt, Str, Char, ListV, OptV)) and self.show_impl(v) is not None:
            v = Str(self.text(v, line))
        return super().value_of(v, line)

    def call_field(self, n, f, targs, env, want):
        """A variable that has the name of a module and no such member: the module is meant (7.2)."""
        b = f.e
        if b.k == "name" and b.name in self.mods and b.name in MODS and env.find(b.name) is not None and f.name in self.mods[b.name].decls:
            v = env.find(b.name).get()
            if not self.lib.has(v, f.name) and not (isinstance(v, StructV) and any(x.name == f.name for x in v.d.fields)):
                self.mods.setdefault("the module " + b.name, self.mods[b.name])
                f = N("field", f, e=N("name", b, name="the module " + b.name), name=f.name)
                n = N("call", n, f=f, args=n.args)
        return super().call_field(n, f, targs, env, want)

    def impure(self, n, env, deep=0):
        for x in walk(n):
            if x.k == "call" and x.f.k == "name" and x.f.name.startswith("rt_"):
                return True
            if x.k == "call" and x.f.k == "field" and x.f.e.k == "name" and env.find(x.f.e.name) is None:
                m = self.module([x.f.e.name], env.fr.mod)
                d = m.decls.get(x.f.name) if m else None
                if m and (m.name == "sys" or d is not None and d.k == "fn" and self.impure_fn(d)):
                    return True
        return super().impure(n, env, deep)

    # ---- resources
    def made(self):
        if not hasattr(self.local, "made"):
            self.local.made = [[]]
        return self.local.made

    def construct(self, d, targs, n, env, want):
        r = super().construct(d, targs, n, env, want)
        for a in d.attrs or []:
            if a[0] == "resource":
                r = OwnV(d, r.targs, r.f)
                self.made()[-1].append(r)
        return r

    def shut_own(self, v):
        if v.closed:
            return 0
        v.closed = True
        name = next(a[1][0].e.v for a in v.d.attrs if a[0] == "resource")
        at = next(iter(v.f.values())).v
        if name == "rt_bell_end":                                # it waits for a task, and only one thread runs here
            rt("rt_queue_wake", ctypes.c_int64.from_address(at).value)
            while not ctypes.c_int32.from_address(at + 8).value:
                self.lib.rest(1000000)
        return rt(name, at)

    def call_fn(self, d, args, line, env=None, slf=None, sub=None, targs=None, want=None, node=None, selft=None):
        if d.mod.name == "sys" and (d.body is None or d.name in NATIVE):
            return self.native(d, args, line, env)
        if d.mod.name == "(library)":
            return super().call_fn(d, args, line, env, slf, sub, targs, want, node, selft)
        made = self.made()
        made.append([])
        try:
            r = super().call_fn(d, args, line, env, slf, sub, targs, want, node, selft)
        except Exception as e:
            if not hasattr(e, "at"):
                e.at = "%s (%s)" % (d.mod.name, d.name)
            for v in reversed(made.pop()):
                if not v.closed and not v.kept:
                    self.shut_own(v)
            raise
        mine = made.pop()
        if mine:
            live = owned(r, [])
            for a in args:
                if isinstance(a, N) and a.k == "arg" and a.e.k == "mut":
                    owned(self.place(a.e.place, env).get(), live)
                elif isinstance(a, interp.Place):
                    owned(a.get(), live)
            if isinstance(slf, interp.Place):
                owned(slf.get(), live)
            for v in reversed(mine):
                if v.closed or v.kept:
                    continue
                if any(v is x for x in live):
                    made[-1].append(v)
                else:
                    self.shut_own(v)
        return r

    # ---- calls of the system
    def native(self, d, args, line, env):
        fr = Frame(d, d.mod, {})
        vals = [None] * len(d.params)
        at = 0
        for a in args:
            i = at if a.name is None else [p.name for p in d.params].index(a.name)
            at += a.name is None
            p = d.params[i]
            if p.mut or p.ty.k == "tmut":
                if a.e.k != "mut":
                    raise Reject("E0fix", a.line, a.col, "write mut in front of the argument")
                vals[i] = self.place(a.e.place, env)
                self.need_mut(vals[i], a.e)
            else:
                t = self.ty(p.ty, fr)
                vals[i] = self.conv(self.ev(a.e, env, t), t, a.line, a.col, a.e)
        if None in vals:
            raise Reject("E03", line, 0, "%s: an argument is missing" % d.name)
        if d.name in NATIVE:
            return NATIVE[d.name](self, vals, line)
        return self.extern(d, vals, line, fr)

    def extern(self, d, vals, line, fr):
        f = native(d.name)
        wait = WAITING.get(d.name)
        end = vals[wait].v if wait is not None else 0
        while True:
            keep, after, words = [], [], []
            for v in vals:
                words.append(v.open(keep, after) if isinstance(v, PtrV) else int(v) if isinstance(v, bool) else v.v)
            if wait is not None and len(self.lib.tasks) > 1:
                others = self.lib.pick(self.lib.cur) is not None
                words[wait] = min(end, rt("rt_now") + (0 if others else 1000000))
            r = f(*[ctypes.c_uint64(w & M64) for w in words])
            if r == ETIMEDOUT and wait is not None and len(self.lib.tasks) > 1 and rt("rt_now") < end:
                self.lib.rest(0)
                continue
            for g in after:
                g()
            break
        if d.ret is None:
            return UNIT
        if d.ret.k == "tname" and d.ret.path[0] == "Ptr":
            return PtrV("address", r)
        return Int(r, "int")


# ---- which modules a program needs --------------------------------------------------------------------------------------

CORE = """pub const KIB = 1024
pub const MIB = 1024 * KIB
pub const GIB = 1024 * MIB
pub trait Writer { fn write(mut self, s: str)
 fn writeln(mut self, s: str = "")
 fn write_spaces(mut self, n: int) }
"""


# json, math and others are the model's own; the rest of std needs operations that the model lacks
LAYER = ("path", "url", "civil", "wire", "time", "fs", "term", "env", "proc", "entropy", "log", "net", "http", "sys", "door", "rights", "sync", "task", "base64", "hex")


def modules():
    """name -> text of the library of this layer; std/http/wire.rush is wire, std/core/duration.rush is duration."""
    out = {}
    for d in ("std", "std/http"):
        top = os.path.join(ROOT, d)
        for f in sorted(os.listdir(top)) if os.path.isdir(top) else []:
            if f[:-5] in LAYER and f.endswith(".rush"):
                out[f[:-5]] = readable(open(os.path.join(top, f), encoding="utf-8").read())
    out["core"] = CORE
    out["crypto"] = "pub struct Secret<T> { value: T }\nimpl Secret<str> { pub fn from_text(text: str) -> Secret<str> { Secret(text) } }\n"      # the real one needs operations that the model lacks
    out["duration"] = readable(open(os.path.join(ROOT, "std/core/duration.rush"), encoding="utf-8").read())
    return out


def readable(text):
    """What the parser of the model does not know: `pub` in front of a field, names of the declarations."""
    text = re.sub(r"\bpub (?=\w+\s*:)", "    ", text)
    text = re.sub(r"@resource (?=pub struct)", "", text).replace("std.json.", "json.")
    return re.sub(r"\.(%s)(?=\()" % "|".join(OLD), lambda m: "." + OLD[m.group(1)], text) if OLD else text


def needed(text, mods):
    """The modules that a text names, and those they name. A type of the library may stand without its module."""
    types = {}
    for m, t in mods.items():
        for x in re.findall(r"^(?:@\w+(?:\([^\n]*?\))? )*(?:pub )?(?:struct|enum|type|trait) ([A-Z]\w*)", t, re.M):
            types[x] = m
    have, work = [], [text]
    while work:
        t = re.sub(r"//[^\n]*|\buses\b[^{\n]*", "", work.pop())
        words = set(re.findall(r"\b([a-z_]\w*)\s*\.", t)) & set(mods)
        words |= {types[w] for w in set(re.findall(r"\b[A-Z]\w*", t)) if w in types}
        for w in sorted(words):
            if w not in have:
                have.append(w)
                work.append(mods[w])
    return have


def docs_of(text):
    """(line, name) -> the text of the /// lines in front of a declaration."""
    out, now = {}, []
    for i, l in enumerate(text.split("\n"), 1):
        s = l.strip()
        if s.startswith("///"):
            now.append(s[3:].strip())
            continue
        g = re.match(r"(?:pub )?(\w+)\s*[:(]", s)
        if now and g:
            out[(i, g.group(1))] = " ".join(now)
        if s and not s.startswith("@"):
            now = []
    return out


def run(text, name, tests=False, rights="all", own=False):
    mods = modules()
    use = ["core"] + [m for m in needed(text, mods) if m != "core"]
    MODS.update(mods)
    interp.MODULES -= set(mods)
    if own:                                                      # the tests of a module of the library
        use = [m for m in use if m != name]
    elif name in mods:                                           # a program may be called like a module of the library
        name = "the program " + name
    files = {name: text}
    docs = docs_of(text)
    for m in use:
        files[m] = mods[m]
    if rights is not None:
        b = ctypes.create_string_buffer(rights.encode())
        rt("rt_rights_set", ctypes.addressof(b), len(b) - 1)
    m = None
    status, tail = 70, []

    def at(e):
        return getattr(e, "at", name)
    try:
        for f, t in files.items():
            try:
                interp.parse(t)
            except Reject as e:
                e.at = f
                raise
        m = Model(files, docs)
        LEFT.clear()
        status = m.run(tests=tests)
        if not LEFT:                                             # exit() waits for no task
            m.lib.finish(None, 0)
    except Reject as e:
        tail, status = ["%s:%d:%d: %s: %s" % (at(e), e.line, e.col, e.code, e.msg)], 2
    except Trap as e:
        tail, status = ["error: %s" % e.msg, "  --> %s:%d" % (at(e), e.line), "   = kind %s" % KINDS[e.kind]], 101
    except Ask as e:
        tail, status = ["%s: %s" % (at(e), e)], 3
    except Exception:
        tail = [traceback.format_exc() if os.environ.get("ONMODEL_TRACE") else traceback.format_exc(limit=-1)]
    if m is not None:
        m.lib.shut()
        m.out.flush()
        m.err.flush()
        if os.environ.get("ASKS"):
            for l, s in m.asks:
                sys.stderr.write("ask %d: %s\n" % (l, s))
    sys.stderr.write("".join(x + "\n" for x in tail))
    sys.stderr.flush()
    return status


def main():
    argv = sys.argv[1:]
    tests, rights = False, "all"
    while argv and argv[0].startswith("--"):
        a = argv.pop(0)
        if a == "--test":
            tests = True
        elif a == "--rights":
            rights = argv.pop(0)
        elif a == "--allow":
            rights = ("" if rights == "all" else rights + "\n") + "allow " + argv.pop(0)
        else:
            sys.exit("onmodel: unknown option " + a)
    path = argv.pop(0)
    Prog.args = [path] + argv
    own = os.path.realpath(path).startswith(os.path.join(ROOT, "std") + "/")
    status = run(readable(open(path, encoding="utf-8").read()), os.path.basename(path)[:-5], tests, rights, own)
    os._exit(status)


if __name__ == "__main__":
    sys.setrecursionlimit(20000)
    threading.stack_size(256 << 20)
    t = threading.Thread(target=main)
    t.start()
    t.join()
