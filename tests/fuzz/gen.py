# SPDX-License-Identifier: MIT
"""Random well-typed programs of the subset (tests/fuzz/fuzz.py runs them).

    python tests/fuzz/gen.py SEED        # prints the program of that seed

A program is a set of declarations (enums, classes, dataclasses, generic classes, functions,
generators, context managers), then units: functions of no parameters which `main` calls one
after the other, each under a `try` that prints what escapes it. Every program ends (loops are
bounded, functions call only earlier ones, recursion counts down) except for what grows too large, which
the runner drops after CPython's run. `tr(n, x)` logs n and gives x: it makes the order of
evaluation part of the output.

What SPEC.md 8.1 lists is avoided where the generator can tell: no nan in a comparison of
containers, no int where a float is expected, no negative base to a fractional power, no set printed in its
own order, no generator dropped inside a cleanup.
"""
from __future__ import annotations

import random
import sys
from collections.abc import Callable
from contextlib import contextmanager
from collections.abc import Iterator
from dataclasses import dataclass, field
from typing import Any

Ty = tuple[Any, ...]
INT: Ty = ("int",)
FLOAT: Ty = ("float",)
STR: Ty = ("str",)
BOOL: Ty = ("bool",)
BYTES: Ty = ("bytes",)
NONE: Ty = ("None",)
SCALARS = [INT, FLOAT, STR, BOOL]

EDGE_INTS = ["0", "1", "-1", "2", "3", "7", "10", "-3", "63", "64", "255", "256", "2**31", "-2**31", "2**32", "2**53", "2**53 + 1",
             "2**62", "-2**62", "2**63 - 1", "-2**63", "2**63", "-2**63 - 1", "2**64", "10**19", "-10**30", "4611686018427387903",
             "4611686018427387904", "-4611686018427387904", "-4611686018427387905", "9007199254740993"]
SMALL_INTS = ["0", "1", "2", "3", "4", "5", "-1", "-2", "7", "9", "12"]
EDGE_FLOATS = ["0.0", "-0.0", "1.0", "-1.5", "0.5", "0.1", "2.5", "3.5", "1e16", "1e15", "1e22", "123456789.125", "1e300", "-1e308", "5e-324",
               "2.675", "9007199254740993.0", "1e-5", "0.0001", "float('inf')", "float('-inf')", "float('nan')", "9.223372036854775e18"]
STRS = ["''", "'a'", "'b'", "'abc'", "'Hello'", "'é'", "'日本語'", "'😀x'", "'ß'", "' pad '", "'a,b,,c'", "'12'", "'-7'", "'x\\ny'", "'\\t'", "'\\''",
        "'\"'", "'İ'", "'Σας'", "'0x1f'", "'1.5'", "'\\x00z'", "'zz' 'top'", "'{}'", "'%'", "'\\u200b'", "'ǆ'"]
BYTESES = ["b''", "b'a'", "b'abc'", "b'\\x00\\xff'", "b'a b'", "b'\\n'", "b'\"'", "b\"'\""]
SPECS_INT = ["", "d", "5", "05", "<5", "^7", "+", ",", "x", "#x", "b", "o", "_", "08.3f", ".2e", "#010x", " d", "*>8", "c<4", "%", "_b", ".3g", "n"]
SPECS_FLOAT = ["", ".2f", "8.3f", "e", ".0f", "g", ".3g", "+.1f", ",.2f", "010.2f", "%", "<9", ".1%", "#.0f", "G", "z.1f", "_.2f", "^12.4e", ".17g"]
SPECS_STR = ["", "5", "<5", ">5", "^6", "*^7", ".2", "6.1", "s", "é>4"]


def show_ty(t: Ty) -> str:
    k = t[0]
    if k in ("int", "float", "str", "bool", "bytes", "None", "bytearray", "Any", "i32", "i8", "u64", "i64"):
        return str(k)
    if k in ("list", "set", "frozenset"):
        return f"{k}[{show_ty(t[1])}]"
    if k == "dict":
        return f"dict[{show_ty(t[1])}, {show_ty(t[2])}]"
    if k == "tuple":
        return "tuple[" + ", ".join(show_ty(x) for x in t[1:]) + "]"
    if k == "vtuple":
        return f"tuple[{show_ty(t[1])}, ...]"
    if k == "union":
        return " | ".join(show_ty(x) for x in t[1:])
    if k == "cls":
        return str(t[1])
    if k == "box":
        return f"{t[1]}[{show_ty(t[2])}]"
    if k == "fn":
        return f"Callable[[{', '.join(show_ty(x) for x in t[1])}], {show_ty(t[2])}]"
    if k == "iter":
        return f"Iterator[{show_ty(t[1])}]"
    if k == "gen":
        return f"Generator[{show_ty(t[1])}, {show_ty(t[2])}, {show_ty(t[3])}]"
    raise AssertionError(t)


def opt(t: Ty) -> Ty:
    return ("union", t, NONE)


def has(t: Ty, kinds: tuple[str, ...]) -> bool:
    if t[0] in kinds:
        return True
    return any(isinstance(x, tuple) and has(x, kinds) for x in t[1:])


@dataclass
class Var:
    name: str
    type: Ty
    store: bool = True      # may be assigned
    grow: bool = True       # a container that may be changed (not one a loop walks)
    narrowed: Ty | None = None

    @property
    def now(self) -> Ty:
        return self.narrowed or self.type


@dataclass
class Method:
    name: str
    params: list[Ty]
    result: Ty
    calls: str = ""          # what it is: "", "property", "static", "gen"


@dataclass
class Cls:
    name: str
    fields: list[tuple[str, Ty]]
    params: list[Ty]
    methods: list[Method]
    base: Cls | None = None
    subs: list[Cls] = field(default_factory=list)
    frozen: bool = False
    data: bool = False
    order: bool = False
    simple: bool = True      # prints itself
    own_eq: bool = False

    def all_methods(self) -> list[Method]:
        found = {m.name: m for m in (self.base.all_methods() if self.base else [])}
        found.update({m.name: m for m in self.methods})
        return list(found.values())

    def all_fields(self) -> list[tuple[str, Ty]]:
        return (self.base.all_fields() if self.base else []) + self.fields


@dataclass
class Func:
    name: str
    params: list[Ty]
    result: Ty
    kw: list[str]
    defaults: int = 0
    gen: bool = False
    cleans: bool = False       # a generator that may be suspended in a cleanup: not one to drop
    star: Ty | None = None     # *args
    only: list[tuple[str, Ty]] = field(default_factory=list)     # keyword-only


class Gen:
    def __init__(self, seed: int, units: int = 14) -> None:
        self.r = random.Random(seed)
        self.units = units
        self.lines: list[str] = []
        self.ind = 0
        self.scope: list[Var] = []
        self.funcs: list[Func] = []
        self.classes: list[Cls] = []
        self.enums: list[tuple[str, list[str], str]] = []
        self.count = 0
        self.traces = 0
        self.inside = 0         # loops around, a finally's too
        self.loops = 0          # loops around this statement in this function
        self.calls_ok = True
        self.result: Ty | None = None
        self.in_finally = 0
        self.budget = 0
        self.yields: Ty | None = None
        self.no_calls = 0
        self.target = ""        # the variable a statement assigns: its value reads it often
        self.consts: list[tuple[str, Ty]] = []
        self.globals: list[tuple[str, Ty]] = []
        self.coros: list[Func] = []         # generators that are sent to: result ("gen", Y, S, R)
        self.records: list[tuple[str, list[tuple[str, Ty]]]] = []      # NamedTuples
        self.decorators: list[str] = []

    # -- output ------------------------------------------------------------------------------

    def put(self, text: str) -> None:
        self.lines.append("    " * self.ind + text)

    @contextmanager
    def block(self) -> Iterator[None]:
        """An indented block with names of its own."""
        keep = len(self.scope)
        saved = [(v, v.narrowed, v.grow) for v in self.scope]
        self.ind += 1
        start = len(self.lines)
        yield
        if len(self.lines) == start:
            self.put("pass")
        self.ind -= 1
        del self.scope[keep:]
        for v, n, g in saved:
            v.narrowed, v.grow = n, g

    def name(self, stem: str = "v") -> str:
        self.count += 1
        return f"{stem}{self.count}"

    def p(self, chance: float) -> bool:
        return self.r.random() < chance

    # -- types -------------------------------------------------------------------------------

    def scalar(self) -> Ty:
        return self.r.choice([INT, INT, INT, FLOAT, STR, STR, BOOL])

    def key_ty(self) -> Ty:
        r = self.r.random()
        if r < 0.4:
            return INT
        if r < 0.8:
            return STR
        if r < 0.88:
            return ("tuple", INT, STR)
        if r < 0.94 and self.enums:
            return ("cls", self.r.choice(self.enums)[0])
        return BOOL

    def ty(self, depth: int = 2) -> Ty:
        x = self.r.random()
        if depth <= 0 or x < 0.42:
            return self.scalar()
        if x < 0.60:
            return ("list", self.elem_ty(depth - 1))
        if x < 0.70:
            return ("dict", self.key_ty(), self.elem_ty(depth - 1))
        if x < 0.74:
            return ("set", self.r.choice([INT, STR, ("tuple", INT, INT)]))
        if x < 0.82:
            return ("tuple", *[self.elem_ty(depth - 1) for _ in range(self.r.randint(2, 3))])
        if x < 0.90:
            return self.union_ty(depth)
        if x < 0.92:
            return BYTES
        if x < 0.93 and self.records:
            return ("cls", self.r.choice(self.records)[0])
        if x < 0.94 and self.enums:
            return ("cls", self.r.choice(self.enums)[0])
        if self.classes:
            c = self.r.choice(self.classes)
            return ("cls", c.name)
        return self.scalar()

    def elem_ty(self, depth: int) -> Ty:
        t = self.ty(depth)
        while has(t, ("set", "iter")) or has(t, ("union",)) and self.p(0.8):
            t = self.ty(depth)
        return t

    def union_ty(self, depth: int) -> Ty:
        x = self.r.random()
        if x < 0.35:
            return opt(self.scalar())
        if x < 0.5 and self.classes:
            return opt(("cls", self.r.choice(self.classes).name))
        if x < 0.65:
            return opt(("list", self.scalar()))
        if x < 0.8:
            return ("union", INT, STR)
        if x < 0.9:
            return ("union", INT, STR, NONE)
        return ("union", FLOAT, STR)

    def cls(self, name: str) -> Cls | None:
        return next((c for c in self.classes if c.name == name), None)

    def record(self, name: str) -> list[tuple[str, Ty]] | None:
        return next((f for n, f in self.records if n == name), None)

    def comparable(self, t: Ty) -> bool:
        """== of two of this type is CPython's: no float in a container, no object of identity."""
        if t[0] in ("int", "str", "bool", "float", "bytes"):
            return True
        if t[0] in ("list", "tuple", "dict", "set", "vtuple"):
            return not has(t, ("float", "union", "fn", "iter", "box")) and all(self.comparable(x) for x in t[1:])
        if t[0] == "cls":
            c = self.cls(t[1])
            if c is None:
                return self.record(t[1]) is None
            return c.data and not c.subs and c.base is None and all(self.comparable(ft) and ft[0] != "float" and ft[0] != "cls"
                                                                    for _, ft in c.all_fields())
        return False

    def ordered(self, t: Ty) -> bool:
        if t[0] in ("int", "str", "bool"):
            return True
        return t[0] in ("tuple", "list") and all(self.ordered(x) for x in t[1:])

    def sub(self, have: Ty, want: Ty) -> bool:
        """A value of [have] goes where [want] is expected."""
        if have == want:
            return True
        if want[0] == "union":
            return all(self.sub(h, want) for h in have[1:]) if have[0] == "union" else any(self.sub(have, w) for w in want[1:])
        if have[0] == "cls" and want[0] == "cls":
            c = self.cls(have[1])
            while c is not None:
                if c.name == want[1]:
                    return True
                c = c.base
        return False

    def readable(self, t: Ty) -> list[str]:
        """What names something of the type: variables, their fields and items."""
        found = [n for n, ct in self.consts + self.globals if self.sub(ct, t)]
        for v in self.scope:
            now = v.now
            rec = self.record(now[1]) if now[0] == "cls" else None
            if rec is not None:
                found += [f"{v.name}.{f}" for f, ft in rec if self.sub(ft, t)]
                found += [f"{v.name}[{i}]" for i, (_, ft) in enumerate(rec) if self.sub(ft, t)]
            if self.sub(now, t):
                found += [v.name] * 3
            if now[0] == "cls":
                c = self.cls(now[1])
                if c is not None:
                    found += [f"{v.name}.{f}" for f, ft in c.all_fields() if self.sub(ft, t)] * 2
            elif now[0] == "tuple":
                found += [f"{v.name}[{i if self.p(0.7) else i - len(now) + 1}]" for i, ft in enumerate(now[1:]) if self.sub(ft, t)]
            elif now[0] == "box" and self.sub(now[2], t):
                found += [f"{v.name}.item"]
        return found

    # -- expressions -------------------------------------------------------------------------

    def tr(self, e: str) -> str:
        self.traces += 1
        return f"tr({self.traces}, {e})"

    def index(self, xs: str) -> str:
        """An index, mostly inside."""
        x = self.r.random()
        if x < 0.35:
            return self.r.choice(["0", "-1", "1", "0", "-1"])
        if x < 0.75:
            return f"{self.expr(INT, 0)} % max(1, len({xs}))"
        return self.expr(INT, 1)

    def slice(self) -> str:
        def bound() -> str:
            return "" if self.p(0.4) else self.r.choice(SMALL_INTS) if self.p(0.8) else self.expr(INT, 0)
        s = f"{bound()}:{bound()}"
        if self.p(0.3):
            s += ":" + self.r.choice(["-1", "2", "-2", "1", "3", "-1"])
        return s

    def value(self, t: Ty, d: int) -> str:
        """What goes where the type is known: an empty container may stand there."""
        if t[0] in ("list", "dict", "set") and self.p(0.15):
            return {"list": "[]", "dict": "{}", "set": "set()"}[t[0]]
        return self.expr(t, d)

    def expr(self, t: Ty, d: int) -> str:
        if self.target and self.p(0.2 if d < 3 else 0.0) and self.target in self.readable(t):
            return self.target
        """An expression of exactly the type (or a subclass, or a member of the union)."""
        e = self.expr_(t, d)
        if self.p(0.06) and t[0] not in ("fn", "None", "union") and not (t[0] in ("list", "dict", "set") and e in ("[]", "{}", "set()")):
            return self.tr(e)
        return e

    def expr_(self, t: Ty, d: int) -> str:
        names = self.readable(t)
        if names and self.p(0.55 if d > 0 else 0.8):
            return self.r.choice(names)
        if d <= 0:
            return self.literal(t)
        if t[0] != "fn" and t[0] != "None" and self.p(0.25):
            e = self.call(t, d)
            if e is not None:
                return e
        if self.p(0.07) and t[0] not in ("fn", "None", "union"):
            return f"({self.expr(t, d - 1)} if {self.cond(d - 1)} else {self.expr(t, d - 1)})"
        if t[0] != "fn" and self.p(0.14):
            e = self.element(t, d)
            if e is not None:
                return e
        k = t[0]
        if k == "int":
            return self.int_expr(d)
        if k == "float":
            return self.float_expr(d)
        if k == "str":
            return self.str_expr(d)
        if k == "bool":
            return self.cond(d)
        if k == "bytes":
            return self.bytes_expr(d)
        if k == "list":
            return self.list_expr(t, d)
        if k == "dict":
            return self.dict_expr(t, d)
        if k == "set":
            return self.set_expr(t, d)
        if k == "union":
            m = self.r.choice(t[1:])
            return self.expr(m, d - 1)
        if k in ("i32", "i8", "u64", "i64"):
            if self.p(0.5):
                return f"({self.expr(t, d - 1)} {self.r.choice(['+', '-', '*', '&', '|', '^', '<<', '>>', '//', '%'])} {self.r.choice([k + '(3)', k + '(200)', '5', '1'])})"
        return self.literal(t, d - 1)

    def literal(self, t: Ty, d: int = 0) -> str:
        k = t[0]
        r = self.r
        if k == "int":
            x = r.choice(EDGE_INTS if self.p(0.25) else SMALL_INTS)
            return f"({x})" if "*" in x or x[0] == "-" else x
        if k == "float":
            x = r.choice(EDGE_FLOATS)
            return f"({x})" if x[0] == "-" else x
        if k == "str":
            return r.choice(STRS)
        if k == "bool":
            return r.choice(["True", "False"])
        if k == "bytes":
            return r.choice(BYTESES)
        if k == "None":
            return "None"
        if k == "list":
            return "[" + ", ".join(self.expr(t[1], d) for _ in range(r.choice([1, 2, 3, 3, 4]) if d >= 0 else 1)) + "]"
        if k == "set":
            items = [self.expr(t[1], d) for _ in range(r.randint(1, 4))]
            return "{" + ", ".join(items) + "}"
        if k == "dict":
            return "{" + ", ".join(f"{self.expr(t[1], d)}: {self.expr(t[2], d)}" for _ in range(r.randint(1, 3))) + "}"
        if k == "tuple":
            return "(" + ", ".join(self.some(x, d) for x in t[1:]) + ")"
        if k in ("i32", "i8", "u64", "i64"):
            return f"{k}({self.expr(INT, max(d, 0))})"
        if k == "vtuple":
            return "(" + ", ".join(self.expr(t[1], d) for _ in range(r.randint(2, 3))) + ")"
        if k == "union":
            return self.expr(r.choice(t[1:]), d)
        if k == "fn":
            return self.fn_expr(t, d)
        if k == "box":
            return f"{t[1]}({self.expr(t[2], max(d, 0))})"
        if k == "cls":
            for name, members, _ in self.enums:
                if name == t[1]:
                    return f"{name}.{r.choice(members)}"
            rec = self.record(t[1])
            if rec is not None:
                return f"{t[1]}({', '.join(self.some(x, min(d - 1, 1)) for _, x in rec)})"
            c = self.cls(t[1])
            assert c is not None
            if c.subs and self.p(0.4):
                c = r.choice(c.subs)
            return f"{c.name}({', '.join(self.expr(x, min(d - 1, 1)) for x in c.params)})"
        raise AssertionError(t)

    def fn_expr(self, t: Ty, d: int) -> str:
        found = [f.name for f in self.funcs if tuple(f.params) == t[1] and f.result == t[2] and not f.gen and self.calls_ok
                 and f.star is None]
        found += [v.name for v in self.scope if v.now == t]
        if found and self.p(0.5):
            return self.r.choice(found)
        names = [self.name("a") for _ in t[1]]
        keep = len(self.scope)
        self.scope += [Var(n, x, store=False) for n, x in zip(names, t[1])]
        body = self.expr(t[2], max(1, d))
        del self.scope[keep:]
        return f"(lambda {', '.join(names)}: {body})" if names else f"(lambda: {body})"

    def call(self, t: Ty, d: int) -> str | None:
        """A call of a function, a method or a closure that gives the type."""
        if self.no_calls:
            return None
        found: list[Callable[[], str]] = []

        def args(params: list[Ty]) -> str:
            return ", ".join(self.expr(x, d - 1) for x in params)

        def call_func(f: Func) -> str:
            given = [self.expr(x, d - 1) for x in f.params]
            if f.defaults and self.p(0.5):
                given = given[:len(given) - self.r.randint(1, f.defaults)]
            if len(given) > 1 and self.p(0.3):
                at = self.r.randint(0, len(given) - 1)
                named = [f"{n}={g}" for n, g in zip(f.kw[at:], given[at:])]
                self.r.shuffle(named)
                given = given[:at] + named
            if f.star is not None and not any("=" in g.split("(")[0] for g in given) and len(given) == len(f.params):
                given += [self.expr(f.star, d - 1) for _ in range(self.r.randint(0, 3))]
                if self.p(0.3):
                    given.append("*" + self.atom(("list", f.star), d - 1))
            only = [f"{n}={self.expr(x, d - 1)}" for n, x in f.only]
            self.r.shuffle(only)
            return f"{f.name}({', '.join(given + only)})"

        if self.calls_ok:
            for f in self.funcs:
                if f.gen:
                    if t == ("list", f.result):
                        found.append(lambda f=f: f"list({call_func(f)})")       # type: ignore[misc]
                elif self.sub(f.result, t):
                    found.append(lambda f=f: call_func(f))                      # type: ignore[misc]
        for v in self.scope:
            now = v.now
            if now[0] == "fn" and self.sub(now[2], t):
                found += [lambda v=v, now=now: f"{v.name}({args(list(now[1]))})"] * 3   # type: ignore[misc]
            if now[0] == "cls" and self.calls_ok:
                c = self.cls(now[1])
                for m in c.all_methods() if c is not None else []:
                    if m.calls == "property" and self.sub(m.result, t):
                        found.append(lambda v=v, m=m: f"{v.name}.{m.name}")      # type: ignore[misc]
                    elif m.calls == "gen" and t == ("list", m.result):
                        found.append(lambda v=v, m=m: f"list({v.name}.{m.name}({args(m.params)}))")  # type: ignore[misc]
                    elif m.calls != "gen" and self.sub(m.result, t):
                        found.append(lambda v=v, m=m: f"{v.name}.{m.name}({args(m.params)})")    # type: ignore[misc]
            if now[0] == "box":
                if self.sub(now[2], t):
                    found.append(lambda v=v, now=now: f"{v.name}.swap({self.expr(now[2], d - 1)})")  # type: ignore[misc]
                if t == ("list", now[2]):
                    found.append(lambda v=v: f"{v.name}.twice()")               # type: ignore[misc]
        if t[0] == "cls" and self.enums and self.p(0.3):
            for name, members, kind in self.enums:
                if name == t[1] and kind == "Enum":
                    found.append(lambda name=name: f"{name}({self.r.randint(0, 4)})")    # type: ignore[misc]
                    found.append(lambda name=name, members=members: f"{name}[{self.r.choice([*members, 'PINK'])!r}]")    # type: ignore[misc]
        return self.r.choice(found)() if found else None

    def element(self, t: Ty, d: int) -> str | None:
        """An item of a container in reach."""
        found: list[Callable[[], str]] = []
        for v in self.scope:
            now = v.now
            if now[0] == "list" and self.sub(now[1], t):
                found.append(lambda n=v.name: f"{n}[{self.index(n)}]")           # type: ignore[misc]
                if v.grow:
                    found.append(lambda n=v.name: f"{n}.pop({self.r.choice(['', '0', '-1', self.expr(INT, 0)])})")  # type: ignore[misc]
            if now[0] == "dict" and self.sub(now[2], t):
                found.append(lambda n=v.name, k=now[1]: f"{n}[{self.expr(k, d - 1)}]")   # type: ignore[misc]
                if t == now[2]:
                    found.append(lambda n=v.name, now=now: f"{n}.get({self.expr(now[1], d - 1)}, {self.expr(now[2], d - 1)})")  # type: ignore[misc]
                    if v.grow:
                        found.append(lambda n=v.name, now=now: f"{n}.pop({self.expr(now[1], d - 1)}, {self.expr(now[2], d - 1)})")  # type: ignore[misc]
                        found.append(lambda n=v.name, now=now: f"{n}.setdefault({self.expr(now[1], d - 1)}, {self.expr(now[2], d - 1)})")  # type: ignore[misc]
            if now[0] == "dict" and t == opt(now[2]):
                found.append(lambda n=v.name, now=now: f"{n}.get({self.expr(now[1], d - 1)})")   # type: ignore[misc]
            if now[0] == "iter" and t == now[1]:
                found.append(lambda n=v.name, now=now: f"next({n}, {self.expr(now[1], d - 1)})")  # type: ignore[misc]
                found.append(lambda n=v.name: f"next({n})")                      # type: ignore[misc]
            if now[0] == "cls" and t in (INT, STR) and any(n == now[1] for n, _, _ in self.enums):
                found.append(lambda n=v.name: f"{n}.{'value' if t == INT else 'name'}")   # type: ignore[misc]
            if now[0] == "gen" and t == now[1]:
                found += [lambda n=v.name, now=now: f"{n}.send({self.some(now[2], d - 1)})"] * 2     # type: ignore[misc]
                found += [lambda n=v.name: f"next({n})", lambda n=v.name: f"{n}.throw({self.exception()})"]    # type: ignore[misc]
            if now[0] == "exc" and t == STR:
                found += [lambda n=v.name: f"repr({n})", lambda n=v.name: f"str({n})", lambda n=v.name: f"repr({n}.__context__)",    # type: ignore[misc]
                          lambda n=v.name: f"repr({n}.__cause__)", lambda n=v.name: f"type({n}).__name__"]     # type: ignore[misc]
            if now[0] == "exc" and t == INT:
                found.append(lambda n=v.name: f"len({n}.args)")                  # type: ignore[misc]
            if now[0] == "iter" and t == opt(now[1]):
                found.append(lambda n=v.name: f"next({n}, None)")                # type: ignore[misc]
        return self.r.choice(found)() if found else None

    def list_of(self, t: Ty, d: int) -> str:
        return self.expr(("list", t), d)

    def int_expr(self, d: int) -> str:
        e = lambda t=INT: self.expr(t, d - 1)       # noqa: E731
        s = lambda: self.atom(STR, d - 1)           # noqa: E731
        xs = lambda t=INT: self.atom(("list", t), d - 1)   # noqa: E731
        return self.pick([
            (6, lambda: f"({e()} {self.r.choice(['+', '-', '+', '-', '*'])} {e()})"),
            (3, lambda: f"({e()} {self.r.choice(['//', '%'])} {e()})"),
            (3, lambda: f"({e()} {self.r.choice(['&', '|', '^'])} {e()})"),
            (1, lambda: f"({e()} << {self.r.choice(['1', '3', '62', '64', '(' + e() + ' % 70)'])})"),
            (1, lambda: f"({e()} >> {self.r.choice(['1', '3', '62', '64', '(' + e() + ' % 70)'])})"),
            (1, lambda: f"{self.r.choice('-~+')}{self.atom(INT, d - 1)}"),
            (1, lambda: f"abs({e()})"),
            (1, lambda: f"(({e()} % 100) ** {self.r.randint(0, 6)})"),
            (1, lambda: f"pow({e()}, {self.r.choice(['0', '1', '5', '100', '-1'])}, {self.r.choice(['7', '-13', '2**61 - 1', '10**20'])})"),
            (3, lambda: f"len({e(self.r.choice([STR, ('list', INT), ('list', STR), ('dict', STR, INT), ('set', INT), BYTES]))})"),
            (1, lambda: f"int({e(FLOAT)})"),
            (1, lambda: f"int({self.r.choice([s(), repr(str(self.r.randint(-99, 9999)))])})"),
            (1, lambda: f"int({self.r.choice(STRS)}, {self.r.choice(['16', '0', '36', '10'])})"),
            (1, lambda: f"int({e(BOOL)})"),
            (1, lambda: f"ord({self.r.choice(['chr(' + e() + ' % 55000)', s() + '[' + self.r.choice(['0', '-1', '1']) + ']'])})"),
            (1, lambda: f"{s()}.{self.r.choice(['find', 'rfind', 'count', 'index', 'rindex'])}({e(STR)}{self.r.choice(['', '', ', 1', ', -2', ', 0, 2'])})"),
            (1, lambda: f"{xs()}.{self.r.choice(['index', 'count'])}({e()})"),
            (2, lambda: f"sum({xs()})"),
            (1, lambda: f"sum({self.gen_exp(INT, d - 1)})"),
            (2, lambda: f"{self.r.choice(['min', 'max'])}({e()}, {e()}{self.r.choice(['', ', ' + e()])})"),
            (1, lambda: f"{self.r.choice(['min', 'max'])}({xs()}{self.r.choice(['', ', default=' + e(), ', key=lambda q: -q', ', key=lambda q: (q % 3, q)'])})"),
            (1, lambda: f"round({e(FLOAT)})"),
            (1, lambda: f"round({e()}, {self.r.choice(['-1', '-2', '0', '2', '-19'])})"),
            (1, lambda: f"divmod({e()}, {e()})[{self.r.choice('01')}]"),
            (1, lambda: f"hash({self.r.choice([e(INT), e(BOOL), '(' + e(INT) + ', ' + e(INT) + ')'])})"),
            (1, lambda: f"{self.atom(INT, d - 1)}.bit_length()"),
            (1, lambda: f"{self.atom(BYTES, d - 1)}[{self.r.choice(['0', '-1', '1'])}]"),
            (1, lambda: f"(({e(BOOL)}) + {e()})"),
            (1, lambda: f"math.{self.r.choice(['gcd', 'lcm'])}({e()}, {e()})"),
            (1, lambda: f"math.{self.r.choice(['floor', 'ceil', 'trunc'])}({e(FLOAT)})"),
            (1, lambda: f"math.isqrt({e()})"),
            (1, lambda: f"functools.reduce(lambda p, q: p {self.r.choice(['+', '-', '^', '*'])} q, {xs()}{self.r.choice(['', ', ' + e()])})"),
        ])

    def pick(self, options: list[tuple[int, Callable[[], str]]]) -> str:
        return self.r.choices([f for _, f in options], [w for w, _ in options])[0]()

    def atom(self, t: Ty, d: int) -> str:
        """An expression that may be followed by `.` or `[`."""
        if self.target and self.p(0.4) and self.target in self.readable(t):
            return self.target
        names = self.readable(t)
        if names and self.p(0.75):
            return self.r.choice(names)
        e = self.expr(t, d)
        while e in ("[]", "{}"):
            e = "[" + self.expr(t[1], d) + "]" if t[0] == "list" else "{" + self.expr(t[1], d) + ": " + self.expr(t[2], d) + "}"
        if e[0].isdigit():
            return f"({e})"
        return e if e[0] in "'([{" and t[0] != "str" and t[0] != "bytes" or e.isidentifier() else f"({e})"

    def float_expr(self, d: int) -> str:
        e = lambda t=FLOAT: self.expr(t, d - 1)     # noqa: E731
        return self.pick([
            (6, lambda: f"({e()} {self.r.choice(['+', '-', '*', '/'])} {e()})"),
            (2, lambda: f"({e()} {self.r.choice(['+', '-', '*', '/', '//', '%'])} {e(INT)})"),
            (2, lambda: f"({e(INT)} {self.r.choice(['+', '-', '*', '/', '//', '%'])} {e()})"),
            (2, lambda: f"({e()} {self.r.choice(['//', '%'])} {e()})"),
            (3, lambda: f"({e(INT)} / {e(INT)})"),
            (2, lambda: f"float({e(INT)})"),
            (1, lambda: f"-{self.atom(FLOAT, d - 1)}"),
            (1, lambda: f"abs({e()})"),
            (1, lambda: f"round({e()}, {self.r.choice(['0', '1', '2', '-2', '20', '3'])})"),
            (1, lambda: f"sum({self.atom(('list', FLOAT), d - 1)}, {self.r.choice(['0.0', '-0.0', e()])})"),
            (1, lambda: f"{self.r.choice(['min', 'max'])}({e()}, {e()})"),
            (1, lambda: f"(math.{self.r.choice(['sqrt', 'floor', 'fabs', 'log2', 'exp'])}({e()}) * 1.0)"),
            (1, lambda: f"math.{self.r.choice(['fmod', 'copysign', 'hypot', 'atan2'])}({e()}, {e()})"),
            (1, lambda: f"(abs({e()}) ** {self.r.choice(['0.5', '2.0', '-1.0', '2', '0'])})"),
            (1, lambda: f"float({self.r.choice(['1.5', ' -2 ', '1e400', 'nan', '-inf', 'x', '1_0.5', '٣.٥']).__repr__()})"),
            (1, lambda: f"divmod({e()}, {e()})[{self.r.choice('01')}]"),
        ])

    def fstring(self, d: int) -> str:
        parts = []
        for _ in range(self.r.randint(1, 3)):
            parts.append(self.r.choice(["", "", "x", " é", "{{", "}}", "=", ":"]))
            self.no_calls += 0
            t = self.r.choice([INT, INT, FLOAT, STR, BOOL, ("list", INT), ("tuple", INT, STR), opt(INT)])
            keep = self.r.getstate()
            for _ in range(20):
                e = self.expr(t, min(d - 1, 1))
                if not any(c in e for c in "\"'\\{}:!=") and "lambda" not in e:
                    break
            else:
                self.r.setstate(keep)
                self.r.random()
                e, t = "0", INT
            spec = ""
            if t == INT and self.p(0.5):
                spec = ":" + self.r.choice(SPECS_INT)
            elif t == FLOAT and self.p(0.6):
                spec = ":" + self.r.choice(SPECS_FLOAT)
            elif t == STR and self.p(0.5):
                spec = self.r.choice([":" + self.r.choice(SPECS_STR), "!r", "!s:>4", "!a"[:0]])
            elif self.p(0.2):
                spec = self.r.choice(["!r", "!s", "!r:>12"])
            parts.append("{" + e + spec + "}")
        return 'f"' + "".join(parts) + '"'

    def str_expr(self, d: int) -> str:
        e = lambda t=STR: self.expr(t, d - 1)       # noqa: E731
        s = lambda: self.atom(STR, d - 1)           # noqa: E731
        n = lambda: self.r.choice(SMALL_INTS)       # noqa: E731
        return self.pick([
            (4, lambda: f"({e()} + {e()})"),
            (2, lambda: f"({e()} * {self.r.choice(['0', '1', '2', '3', '-1', '(' + e(INT) + ' % 4)'])})"),
            (3, lambda: f"{s()}[{self.slice()}]"),
            (1, lambda: f"{s()}[{self.r.choice(['0', '-1', '1', '2'])}]"),
            (5, lambda: self.fstring(d)),
            (3, lambda: f"str({e(self.printable(d))})"),
            (3, lambda: f"repr({e(self.printable(d))})"),
            (3, lambda: f"{s()}.{self.r.choice(['upper', 'lower', 'strip', 'title', 'capitalize', 'swapcase', 'casefold', 'lstrip', 'rstrip'])}()"),
            (1, lambda: f"{s()}.{self.r.choice(['strip', 'lstrip', 'rstrip', 'removeprefix', 'removesuffix'])}({e()})"),
            (1, lambda: f"{s()}.replace({e()}, {e()}{self.r.choice(['', ', 1', ', -1', ', 0'])})"),
            (1, lambda: f"{s()}.{self.r.choice(['center', 'ljust', 'rjust'])}({n()}{self.r.choice(['', ', ' + repr('*'), ', ' + repr('é')])})"),
            (1, lambda: f"{s()}.zfill({n()})"),
            (2, lambda: f"{self.r.choice(STRS)}.join({self.atom(('list', STR), d - 1)})"),
            (1, lambda: f"{self.r.choice(STRS)}.join({self.gen_exp(STR, d - 1)})"),
            (1, lambda: f"chr({e(INT)} % 55000)"),
            (1, lambda: f"{s()}.{self.r.choice(['partition', 'rpartition'])}({self.r.choice([repr(','), repr('a'), e()])})[{self.r.choice('012')}]"),
            (1, lambda: f"{self.atom(BYTES, d - 1)}.{self.r.choice(['hex()', 'decode()', 'decode(' + repr('latin-1') + ')'])}"),
            (1, lambda: f"{self.r.choice(['hex', 'bin', 'oct'])}({e(INT)})"),
            (1, lambda: f"format({e(INT)}, {self.r.choice(SPECS_INT)!r})"),
            (1, lambda: f"{self.r.choice(['%d|%s', '%5d%r', '%-4d.%s', '%x%s'])!r} % ({e(INT)}, {e()})"),
            (1, lambda: f"{self.r.choice(['{}-{}', '{1}{0}', '{0!r}{1:>4}', '{:>6}{!r}'])!r}.format({e(INT)}, {e()})"),
            (1, lambda: f"{self.r.choice(['min', 'max'])}({e()}, {e()})"),
            (1, lambda: f"''.join(reversed({e()}))"),
        ])

    def printable(self, d: int) -> Ty:
        for _ in range(5):
            t = self.ty(min(d, 2))
            if self.shown(t):
                return t
        return self.scalar()

    def shown(self, t: Ty) -> bool:
        """print() of it is CPython's text and the subset's."""
        if has(t, ("set", "fn", "iter", "box", "gen", "exc")):
            return False
        return True

    def bytes_expr(self, d: int) -> str:
        e = lambda t=BYTES: self.expr(t, d - 1)     # noqa: E731
        b = lambda: self.atom(BYTES, d - 1)         # noqa: E731
        return self.pick([
            (2, lambda: f"({e()} + {e()})"),
            (1, lambda: f"({e()} * {self.r.choice(['0', '2', '3', '-1'])})"),
            (2, lambda: f"{b()}[{self.slice()}]"),
            (3, lambda: f"{self.atom(STR, d - 1)}.encode({self.r.choice(['', '', repr('utf-8'), repr('ascii'), repr('latin-1')])})"),
            (1, lambda: f"bytes({self.atom(('list', INT), d - 1)})"),
            (1, lambda: f"{b()}.replace({e()}, {e()})"),
            (1, lambda: f"{b()}.{self.r.choice(['upper', 'lower', 'strip'])}()"),
            (1, lambda: f"{self.r.choice(BYTESES)}.join([{e()}, {e()}])"),
        ])

    def cond(self, d: int) -> str:
        if d <= 0:
            return self.expr(BOOL, 0)
        e = lambda t: self.expr(t, d - 1)           # noqa: E731
        op = lambda: self.r.choice(["<", "<=", ">", ">=", "==", "!="])   # noqa: E731

        def compare() -> str:
            t = self.r.choice([INT, INT, FLOAT, STR, BOOL, ("tuple", INT, STR), ("list", INT), BYTES])
            chain = f" {op()} {self.r.choice([e(t), self.tr(e(t))])}" if self.p(0.2) and t not in (("tuple", INT, STR), ("list", INT)) else ""
            return f"({e(t)} {op()} {e(t)}{chain})"

        def equal() -> str:
            t = self.ty(2)
            for _ in range(5):
                if self.comparable(t):
                    return f"({e(t)} {self.r.choice(['==', '!='])} {e(t)})"
                t = self.ty(2)
            return f"({e(INT)} == {e(FLOAT)})"

        def inside() -> str:
            t = self.r.choice([INT, STR, ("tuple", INT, STR), BOOL])
            c = self.r.choice(["list", "dict", "set"]) if t[0] != "bool" else "list"
            box = ("list", t) if c == "list" else ("dict", t, INT) if c == "dict" else ("set", t)
            return f"({e(t)} {self.r.choice(['in', 'not in'])} {e(box)})"

        def kind() -> str:
            vs = [v for v in self.scope if v.now[0] == "union"]
            if not vs:
                return compare()
            v = self.r.choice(vs)
            m = self.r.choice(v.now[1:])
            if m == NONE:
                return f"({v.name} is {self.r.choice(['', 'not '])}None)"
            if m[0] in ("int", "str", "float") or m[0] == "cls":
                more = ""
                if self.p(0.5):
                    keep, v.narrowed = v.narrowed, m
                    more = f" and {self.cond(d - 1)}"
                    v.narrowed = keep
                return f"(isinstance({v.name}, {show_ty(m)}){more})"
            return f"({v.name} is None)"

        return self.pick([
            (6, compare), (3, equal), (2, inside), (4, kind),
            (3, lambda: f"({e(BOOL)} {self.r.choice(['and', 'or'])} {e(BOOL)})"),
            (2, lambda: f"(not {e(BOOL)})"),
            (2, lambda: f"bool({e(self.r.choice([INT, FLOAT, STR, ('list', INT), ('dict', STR, INT), BYTES]))})"),
            (1, lambda: f"{self.atom(STR, d - 1)}.{self.r.choice(['startswith', 'endswith'])}({e(STR)}{self.r.choice(['', ', 1', ', -1'])})"),
            (1, lambda: f"{self.atom(STR, d - 1)}.{self.r.choice(['isdigit', 'isalpha', 'isupper', 'islower', 'isspace', 'isalnum', 'istitle', 'isidentifier', 'isprintable', 'isascii'])}()"),
            (2, lambda: f"{self.r.choice(['any', 'all'])}({self.gen_exp(BOOL, d - 1)})"),
            (1, lambda: f"math.{self.r.choice(['isnan', 'isinf', 'isfinite'])}({e(FLOAT)})"),
            (1, lambda: f"({e(BOOL)} {self.r.choice('&|^')} {e(BOOL)})"),
        ])

    def source(self, d: int) -> tuple[str, list[tuple[str, Ty]], str]:
        """Something a for clause walks: its target, the names it binds, its text."""
        a, b = self.name("i"), self.name("j")
        x = self.r.random()
        if x < 0.3:
            r = self.r.choice([f"range({self.r.randint(0, 6)})", f"range({self.r.randint(-3, 3)}, {self.r.randint(0, 6)})",
                               f"range({self.r.randint(0, 9)}, {self.r.randint(-3, 3)}, {self.r.choice(['-1', '-2', '-3'])})",
                               f"range({self.expr(INT, 0)} % 5)",
                               self.r.choice(["range(2**62 - 3, 2**62 - 1)", "range(2**63 - 3, 2**63 - 1)", "range(2**63 - 1, 2**62)"]),
                               f"range(-2**63, -2**63 + 3, {self.r.choice('12')})"])
            return a, [(a, INT)], f"reversed({r})" if self.p(0.15) else r
        if x < 0.55:
            t = self.elem_ty(1)
            xs = self.expr(("list", t), d)
            if xs == "[]":
                xs = f"range({self.r.randint(0, 3)})"
                t = INT
            return a, [(a, t)], f"reversed({xs})" if self.p(0.15) else xs
        if x < 0.63:
            return a, [(a, STR)], self.expr(STR, d)
        if x < 0.75:
            t = self.elem_ty(1)
            xs = self.atom(("list", t), d)
            return f"{a}, {b}", [(a, INT), (b, t)], f"enumerate({xs}{self.r.choice(['', ', 1', ', start=-2'])})" if xs != "[]" else "enumerate('ab')" if t == STR else "[]"
        if x < 0.85:
            k, v = self.key_ty(), self.elem_ty(1)
            dvs = [w for w in self.scope if w.now[0] == "dict"]
            if dvs:
                w = self.r.choice(dvs)
                return f"{a}, {b}", [(a, w.now[1]), (b, w.now[2])], f"{w.name}.items()"
            del k, v
            return a, [(a, INT)], "range(3)"
        if x < 0.87 and self.enums:
            name = self.r.choice(self.enums)[0]
            return a, [(a, ("cls", name))], name
        if x < 0.89:
            dvs = [w for w in self.scope if w.now[0] == "dict"]
            if dvs:
                w = self.r.choice(dvs)
                keys = self.p(0.5)
                return a, [(a, w.now[1 if keys else 2])], f"{w.name}.{'keys' if keys else 'values'}()"
        if x < 0.90:
            return a, [(a, INT)], f"range({self.expr(INT, 1)} % 4, {self.expr(INT, 1)} % 6, {self.r.choice('12')})"
        if x < 0.92:
            t, u = self.scalar(), self.scalar()
            return f"{a}, {b}", [(a, t), (b, u)], f"zip({self.atom(('list', t), d)}, {self.atom(('list', u), d)})"
        gens = [f for f in self.funcs if f.gen] if self.calls_ok and not self.no_calls else []
        if gens:
            f = self.r.choice(gens)
            return a, [(a, f.result)], f"{f.name}({', '.join(self.expr(x, 0) for x in f.params)})"
        return a, [(a, BOOL)], "[True, False]"

    def clauses(self, d: int) -> tuple[str, int]:
        """The for clauses of a comprehension, their names left in scope; and the scope before."""
        keep = len(self.scope)
        text = []
        for _ in range(2 if self.p(0.15) else 1):
            target, names, src = self.source(min(d, 1))
            self.scope += [Var(n, t, store=False) for n, t in names]
            text.append(f"for {target} in {src}")
            if self.p(0.4):
                text.append(f"if {self.cond(1)}")
        return " ".join(text), keep

    def some(self, t: Ty, d: int) -> str:
        """An expression of the type that is not the literal None."""
        for _ in range(20):
            e = self.expr(t, d)
            if e != "None":
                return e
        return self.expr(t[1], d)

    def gen_exp(self, t: Ty, d: int) -> str:
        c, keep = self.clauses(d)
        e = self.some(t, d)
        del self.scope[keep:]
        return f"{e} {c}"

    def list_expr(self, t: Ty, d: int) -> str:
        el = t[1]
        e = lambda x: self.expr(x, d - 1)           # noqa: E731
        options: list[tuple[int, Callable[[], str]]] = [
            (4, lambda: self.literal(t, d - 1)),
            (4, lambda: f"[{self.gen_exp(el, d - 1)}]"),
            (2, lambda: f"{self.atom(t, d - 1)}[{self.slice()}]"),
            (2, lambda: f"({e(t)} + {e(t)})"),
            (1, lambda: f"({e(t)} * {self.r.choice(['0', '2', '-1'])})"),
            (1, lambda: f"{self.atom(t, d - 1)}.copy()"),
            (1, lambda: f"list({self.atom(t, d - 1)})"),
            (1, lambda: f"list(reversed({self.atom(t, d - 1)}))"),
        ]
        if self.ordered(el):
            options += [(3, lambda: f"sorted({self.atom(t, d - 1)}{self.r.choice(['', ', reverse=True'])})")]
            if el[0] == "int":
                options += [(2, lambda: f"sorted({self.atom(t, d - 1)}, key=lambda q: {self.r.choice(['-q', 'q % 3', '(q % 2 == 0, -q)', 'str(q)'])})"),
                            (1, lambda: f"list({self.atom(BYTES, d - 1)})")]
            if el[0] in ("int", "str"):
                options += [(2, lambda: f"sorted({self.atom(('set', el), d - 1)})")]
        if el[0] == "str":
            options += [(2, lambda: f"{self.atom(STR, d - 1)}.{self.r.choice(['split', 'rsplit'])}({self.r.choice(['', repr(','), repr('a'), 'None, 1', repr(',') + ', 1'])})"),
                        (1, lambda: f"[ch for ch in {self.expr(STR, d - 1)}]"),
                        (1, lambda: f"{self.atom(STR, d - 1)}.splitlines({self.r.choice(['', 'True'])})"),
                        (1, lambda: f"list(map(str, {self.atom(('list', INT), d - 1)}))")]
        if el[0] == "tuple" and len(el) == 3 and not has(el, ("union",)):
            options += [(3, lambda: f"list(zip({self.atom(('list', el[1]), d - 1)}, {self.atom(('list', el[2]), d - 1)}))")]
        if el[0] not in ("fn", "union"):
            options += [(1, lambda: f"list(filter({self.fn_expr(('fn', (el,), BOOL), d - 1)}, {self.atom(t, d - 1)}))")]
            src = self.scalar()
            options += [(1, lambda: f"list(map({self.fn_expr(('fn', (src,), el), d - 1)}, {self.atom(('list', src), d - 1)}))")]
        ds = [v for v in self.scope if v.now[0] == "dict"]
        for v in ds:
            if v.now[2] == el:
                options.append((2, lambda n=v.name: f"list({n}.values())"))      # type: ignore[misc]
            if v.now[1] == el:
                options.append((2, lambda n=v.name: f"list({n}{self.r.choice(['', '.keys()'])})"))   # type: ignore[misc]
        return self.pick(options)

    def dict_expr(self, t: Ty, d: int) -> str:
        return self.pick([
            (4, lambda: self.literal(t, d - 1)),
            (3, lambda: self.dict_comp(t, d - 1)),
            (1, lambda: f"dict({self.atom(t, d - 1)})"),
            (1, lambda: f"{self.atom(t, d - 1)}.copy()"),
            (1, lambda: f"{{**{self.atom(t, d - 1)}, {self.expr(t[1], d - 1)}: {self.expr(t[2], d - 1)}}}"),
            (1, lambda: f"dict(zip({self.atom(('list', t[1]), d - 1)}, {self.atom(('list', t[2]), d - 1)}))"),
        ])

    def dict_comp(self, t: Ty, d: int) -> str:
        c, keep = self.clauses(d)
        k, v = self.expr(t[1], d), self.expr(t[2], d)
        del self.scope[keep:]
        return f"{{{k}: {v} {c}}}"

    def set_expr(self, t: Ty, d: int) -> str:
        e = lambda x: self.expr(x, d - 1)           # noqa: E731
        return self.pick([
            (4, lambda: self.literal(t, d - 1)),
            (2, lambda: f"{{{self.gen_exp(t[1], d - 1)}}}"),
            (3, lambda: f"({e(t)} {self.r.choice('|&-^')} {e(t)})"),
            (2, lambda: f"set({self.atom(('list', t[1]), d - 1)})"),
        ])

    # -- statements --------------------------------------------------------------------------

    def body(self, n: int, d: int) -> None:
        for _ in range(n):
            if self.budget <= 0:
                return
            self.budget -= 1
            if self.stmt(d):
                return

    def stmt(self, d: int) -> bool:
        """One statement; whether it leaves the block."""
        simple: list[tuple[int, Callable[[], bool | None]]] = [
            (9, self.s_new), (6, self.s_assign), (5, self.s_aug), (6, self.s_mutate), (4, self.s_show), (2, self.s_field),
            (1, self.s_unpack), (1, self.s_assert), (1, self.s_swap), (1, self.s_expr), (1, self.s_global), (1, self.s_coro),
            (1, self.s_fixed), (1, self.s_bytearray), (1, self.s_any), (1, self.s_kind), (2, self.s_special), (1, self.s_nan),
        ]
        if self.yields is not None:
            simple.append((9, self.s_yield))
        if d > 0:
            nested: list[tuple[int, Callable[[int], bool | None]]] = [
                (6, self.s_if), (5, self.s_for), (2, self.s_while), (4, self.s_try), (2, self.s_with), (4, self.s_narrow), (3, self.s_match),
                (2 if self.yields is None else 0, self.s_closure),
            ]
            if self.p(0.45):
                f = self.r.choices([g for _, g in nested], [w for w, _ in nested])[0]
                return bool(f(d - 1))
        if self.loops and self.p(0.08):
            self.put(f"if {self.cond(1)}:")
            self.ind += 1
            self.put(self.r.choice(["break", "continue"]))
            self.ind -= 1
            return False
        if self.p(0.05) and self.ind > 1:
            return self.leave()
        h = self.r.choices([g for _, g in simple], [w for w, _ in simple])[0]
        return bool(h())

    def leave(self) -> bool:
        x = self.r.random()
        if self.loops and x < 0.4:
            self.put(self.r.choice(["break", "continue"]))
        elif x < 0.6:
            self.put(f"raise {self.exception()}")
        elif self.in_finally:
            return False
        elif self.yields is not None or self.result is None:
            self.put("return")
        else:
            self.put(f"return {self.value(self.result, 2)}")
        return True

    def exception(self) -> str:
        x = self.r.random()
        if x < 0.6:
            return f"{self.r.choice(['ValueError', 'KeyError', 'RuntimeError', 'TypeError', 'IndexError'])}({self.r.choice([repr('boom'), self.r.choice(STRS)])})"
        return f"{self.r.choice(['Oops', 'SubOops'])}({self.expr(INT, 1)})"

    def s_new(self) -> None:
        t = self.ty(2)
        if self.p(0.08):
            t = ("fn", tuple(self.scalar() for _ in range(self.r.randint(0, 2))), self.scalar())
        elif self.p(0.06):
            t = ("box", "Box", self.r.choice([INT, STR, ("list", INT)]))
        elif self.p(0.06):
            gens = [f for f in self.funcs if f.gen and not f.cleans]
            if gens and self.calls_ok:
                f = self.r.choice(gens)
                n = self.name("g")
                self.put(f"{n}: Iterator[{show_ty(f.result)}] = {f.name}({', '.join(self.expr(x, 1) for x in f.params)})")
                self.scope.append(Var(n, ("iter", f.result), store=False))
                return
        e = self.value(t, 3)
        n = self.name()
        self.put(f"{n}: {show_ty(t)} = {e}")
        self.scope.append(Var(n, t))

    def s_unpack(self) -> None:
        ts = [self.scalar() for _ in range(self.r.randint(2, 3))]
        e = self.expr(("tuple", *ts), 2)
        ns = [self.name() for _ in ts]
        self.put(f"{', '.join(ns)} = {e}")
        self.scope += [Var(n, t) for n, t in zip(ns, ts)]

    def targets(self, kinds: tuple[str, ...] = ()) -> list[Var]:
        return [v for v in self.scope if v.store and (not kinds or v.now[0] in kinds)]

    def s_assign(self) -> None:
        vs = self.targets()
        if not vs:
            return self.s_new()
        v = self.r.choice(vs)
        self.target = v.name
        e = self.expr(v.now if v.narrowed and self.p(0.8) else v.type, 3)
        self.target = ""
        self.put(f"{v.name} = {e}")
        return None

    def s_swap(self) -> None:
        for v in self.targets():
            for w in self.targets():
                if v is not w and v.now == w.now and self.p(0.5):
                    self.put(f"{v.name}, {w.name} = {w.name}, {v.name}")
                    return
        self.s_assign()

    def places(self, t: Ty) -> list[str]:
        """What can be stored into, of exactly the type."""
        found = [v.name for v in self.scope if v.store and v.now == t] * 2
        for v in self.scope:
            if v.now[0] == "cls":
                c = self.cls(v.now[1])
                if c is not None and not c.frozen:
                    found += [f"{v.name}.{f}" for f, ft in c.all_fields() if ft == t]
            if v.now == ("list", t):
                found.append(f"{v.name}[{self.index(v.name)}]")
            if v.now[0] == "dict" and v.now[2] == t:
                found.append(f"{v.name}[{self.expr(v.now[1], 1)}]")
        return found

    def s_aug(self) -> None:
        t = self.r.choice([INT, INT, FLOAT, STR, ("list", INT), ("list", STR), ("set", INT), BOOL])
        ps = self.places(t)
        if not ps:
            return self.s_assign()
        place = self.r.choice(ps)
        if t == INT:
            op = self.r.choice(["+=", "-=", "*=", "//=", "%=", "&=", "|=", "^=", ">>=", "+="])
            e = self.expr(INT, 2) if op != ">>=" else "3"
        elif t == FLOAT:
            op = self.r.choice(["+=", "-=", "*=", "/=", "//=", "%="])
            e = self.expr(self.r.choice([FLOAT, INT]), 2)
        elif t == STR:
            op, e = "+=", self.expr(STR, 2)
        elif t[0] == "list":
            op, e = "+=", self.expr(t, 2)
        elif t[0] == "set":
            op, e = self.r.choice(["|=", "&=", "-="]), self.expr(t, 2)
        else:
            op, e = self.r.choice(["&=", "|=", "^="]), self.expr(BOOL, 1)
        self.put(f"{place} {op} {e}")
        return None

    def s_mutate(self) -> None:
        vs = [v for v in self.scope if v.now[0] in ("list", "dict", "set") and v.grow]
        if not vs:
            return self.s_new()
        v = self.r.choice(vs)
        n, t = v.name, v.now
        e = lambda x: self.expr(x, 2)               # noqa: E731
        if t[0] == "list":
            opts = [f"{n}.append({e(t[1])})"] * 4 + [f"{n}.insert({self.r.choice(SMALL_INTS)}, {e(t[1])})", f"{n}[{self.index(n)}] = {e(t[1])}",
                    f"{n}[{self.index(n)}] = {e(t[1])}", f"{n}.extend({e(t)})", f"{n}.reverse()", f"{n}[{self.slice()}] = {e(t)}", f"{n}.clear()",
                    f"del {n}[{self.slice()}]", f"del {n}[{self.index(n)}]", f"{n}.pop()", f"{n} += {e(t)}" if v.store else f"{n}.pop(0)"]
            if self.ordered(t[1]):
                opts += [f"{n}.sort()", f"{n}.sort(reverse=True)", f"{n}.remove({e(t[1])})"]
        elif t[0] == "dict":
            opts = [f"{n}[{e(t[1])}] = {e(t[2])}"] * 4 + [f"{n}.update({e(t)})", f"{n}.pop({e(t[1])}, {self.expr(t[2], 1)})", f"del {n}[{e(t[1])}]",
                    f"{n}.clear()", f"{n}.setdefault({e(t[1])}, {e(t[2])})"]
        else:
            opts = [f"{n}.add({e(t[1])})"] * 3 + [f"{n}.discard({e(t[1])})", f"{n}.remove({e(t[1])})", f"{n}.clear()"]
        self.put(self.r.choice(opts))
        return None

    def s_global(self) -> None:
        """A module variable read and written through a function (`global` needs a name of its own)."""
        if not self.globals:
            return self.s_assign()
        n, t = self.r.choice(self.globals)
        self.put(f"set_{n}({self.expr(t, 2)})")
        return None

    def s_coro(self) -> None:
        if not self.coros or not self.calls_ok or self.inside:
            return self.s_new()
        held = [v for v in self.scope if v.now[0] == "gen"]
        if held and self.p(0.4):
            self.put(f"{self.r.choice(held).name}.close()")
            return None
        f = self.r.choice(self.coros)
        n = self.name("g")
        self.put(f"{n}: {show_ty(f.result)} = {f.name}({', '.join(self.expr(x, 1) for x in f.params)})")
        self.scope.append(Var(n, f.result, store=False))
        self.put(f"KEEP.append(lambda: {n}.close())")
        if self.p(0.9):
            self.put(f"print(next({n}))")
        return None

    def s_fixed(self) -> None:
        k = self.r.choice(["i32", "i8", "u64", "i64"])
        held = [v for v in self.scope if v.now[0] == k and v.store]
        if held and self.p(0.7):
            v = self.r.choice(held)
            self.put(f"{v.name} {self.r.choice(['+=', '-=', '*=', '^=', '<<='])} {self.r.choice(['1', '7', k + '(3)'])}")
            self.put(f"print({v.name}, {v.name} + 1, -{v.name}, {v.name} == {self.expr(INT, 1)})")
            return
        n = self.name("z")
        self.put(f"{n}: {k} = {self.expr((k,), 2)}")
        self.scope.append(Var(n, (k,)))

    def s_bytearray(self) -> None:
        held = [v for v in self.scope if v.now[0] == "bytearray"]
        if not held:
            n = self.name("y")
            self.put(f"{n} = bytearray({self.expr(BYTES, 1)})")
            self.scope.append(Var(n, ("bytearray",), store=False))
            return
        n = self.r.choice(held).name
        e = self.expr(INT, 1)
        self.put(self.r.choice([f"{n}.append({e} % 256)", f"{n}.append({e})", f"{n}.extend({self.expr(BYTES, 1)})", f"{n}[{self.index(n)}] = {e} % 256",
                                f"{n}[{self.slice()}] = {self.expr(BYTES, 1)}", f"del {n}[{self.slice()}]", f"{n}.insert({self.r.choice(SMALL_INTS)}, 65)",
                                f"{n}.reverse()", f"{n} += {self.expr(BYTES, 1)}", f"print({n}.pop())"]))
        self.put(f"print({n}, len({n}), {n} == {self.expr(BYTES, 1)}, bytes({n}))")

    def s_any(self) -> None:
        n = self.name("o")
        self.put(f"{n}: Any = {self.expr(self.r.choice([INT, FLOAT, STR, NONE] + [('cls', c.name) for c in self.classes[:2]]), 2)}")
        kinds = [INT, FLOAT, STR, BOOL] + [("cls", c.name) for c in self.classes[:3]]
        word = "if"
        for t in self.r.sample(kinds, min(3, len(kinds))):
            self.put(f"{word} isinstance({n}, {show_ty(t)}):")
            with self.block():
                self.scope.append(Var(n, t, store=False))
                self.body(1, 0)
            word = "elif"
        self.put("else:")
        self.put(f"    print('other', {n} is None)")

    def s_kind(self) -> None:
        """isinstance() of an object of a class with subclasses."""
        found = [(v, c) for v in self.scope if v.now[0] == "cls" and (c := self.cls(v.now[1])) is not None and c.subs]
        if not found:
            return self.s_new()
        v, c = self.r.choice(found)
        d = self.r.choice(c.subs)
        self.put(f"if isinstance({v.name}, {d.name}):")
        with self.block():
            v.narrowed = ("cls", d.name)
            self.body(2, 0)
        self.put("else:")
        with self.block():
            self.body(1, 0)
        return None

    def tree(self, d: int) -> str:
        if d <= 0 or self.p(0.3):
            return f"Leaf({self.expr(INT, 1)})"
        return f"Fork({self.tree(d - 1)}, {self.tree(d - 1)}, {self.r.choice(['chr(120)', self.expr(STR, 1)])})"

    def s_nan(self) -> None:
        """Floats with a nan among them compared in branches: each comparison with it is False but !=."""
        x, xs, lo, hi = self.name("f"), self.name("l"), self.name("f"), self.name("f")
        c = lambda: self.r.choice([lo, hi, "0.0", "-1.5", "1e308", "float('inf')"])     # noqa: E731

        def test() -> str:
            op = lambda: self.r.choice(["<", "<=", ">", ">=", "==", "!="])      # noqa: E731
            one = lambda: self.pick([                   # noqa: E731
                (3, lambda: f"{x} {op()} {c()}"), (2, lambda: f"{c()} {op()} {x}"), (2, lambda: f"{x} != {x}"), (1, lambda: f"{x} == {x}"),
                (2, lambda: f"not {x} {op()} {c()}"), (2, lambda: f"{lo} {self.r.choice(['<', '<='])} {x} {self.r.choice(['<', '<='])} {hi}"),
                (1, lambda: f"math.{self.r.choice(['isnan', 'isinf', 'isfinite'])}({x})"), (1, lambda: f"{x} * 0.0 {op()} {x} - {x}"),
            ])
            return f"{one()} {self.r.choice(['and', 'or'])} {one()}" if self.p(0.4) else one()

        self.put(f"{lo}, {hi} = {self.r.choice(EDGE_FLOATS)}, {self.r.choice(EDGE_FLOATS)}")
        self.put(f"{xs} = [{self.expr(FLOAT, 1)}, float('nan'), {lo}, {hi}, -float('nan'), {self.r.choice(EDGE_FLOATS)}]")
        self.put(f"for {x} in {xs}:")
        with self.block():
            self.put(f"if {test()}:")
            with self.block():
                self.put(f"print('a', {x}, 1 if {test()} else 2)")
            for k in range(self.r.randint(0, 2)):
                self.put(f"elif {test()}:")
                with self.block():
                    self.put(f"print('b{k}', {x}, {test()})")
            self.put("else:")
            with self.block():
                self.put(f"print('c', {x})")
            if self.p(0.5):
                self.put(f"while {test()}:")
                with self.block():
                    self.put(f"print('d', {x})")
                    self.put("break")
        self.put(f"print([{x} for {x} in {xs} if {test()}])")

    def s_special(self) -> None:
        """The prelude's classes: special methods, a protocol, a TypedDict, class patterns."""
        i = lambda: self.r.choice([self.r.choice(SMALL_INTS), self.r.choice(SMALL_INTS), self.expr(INT, 1)])     # noqa: E731
        t = lambda e: self.tr(e) if self.p(0.3) else e       # noqa: E731
        x = self.r.random()
        n = self.name("w")
        if x < 0.4:
            self.put(f"{n} = [Vec({i()}, {i()}) for _ in range({self.r.randint(1, 3)})] + [Vec({i()}, {i()}), Vec({i()}, {i()})]")
            v = lambda: f"{n}[{self.r.choice(['0', '1', '-1'])}]"        # noqa: E731
            for _ in range(self.r.randint(1, 4)):
                self.put(self.r.choice([
                    lambda: f"print({t(v())} {self.r.choice(['+', '<', '<=', '>', '>=', '==', '!='])} {t(v())})",
                    lambda: f"print({t(v())} * {i()}, -{v()})",
                    lambda: f"{v()} += {t(v())}",
                    lambda: f"{v()} *= {i()}",
                    lambda: f"print(f\"{{{v()}:{self.r.choice(['', '5', 'x', '+d', '>4'])}}} {{{v()}!r}} {{{v()}!r:>12}}\")",
                    lambda: f"print({v()} in {n}, {n}.index({v()}), {n}.count({v()}))",
                    lambda: f"{n}.remove({v()})\nprint({n})" if self.p(0.3) else f"print({n})",
                    lambda: f"print(sorted({n}, key=lambda q: tr(q.x % 9, q.y), reverse={self.expr(BOOL, 1)}))",
                    lambda: f"print({{{v()}: {i()}, {v()}: {i()}}}, len({{{v()}, {v()}, {v()}}}))",
                    lambda: f"print({{{v()}: {i()}}}[{v()}])",
                    lambda: f"print(not {v()}, bool({v()}), {self.expr(INT, 1)} if {v()} and {v()} else {i()})",
                    lambda: f"print({v()}({t(i())}), {v()}({i()}, more={i()}), {v()}(more={t(i())}, k={t(i())}))",
                    lambda: f"print(({v()}, {i()}) == ({v()}, {i()}), [{v()}] == [{v()}])",
                    lambda: f"print([q for q in {n} if q])",
                ])().split("\n")[0])
        elif x < 0.65:
            self.put(f"{n} = Bag({self.expr(('list', INT), 1)})")
            for _ in range(self.r.randint(1, 4)):
                self.put(self.r.choice([
                    lambda: f"print(len({n}), bool({n}), {n}[{t(i())}])",
                    lambda: f"{n}[{t(i())}] = {t(i())}",
                    lambda: f"{n}[{t(i())}] {self.r.choice(['+=', '-=', '*=', '//='])} {t(i())}",
                    lambda: f"del {n}[{i()}]",
                    lambda: f"print({i()} in {n}, {i()} not in {n})",
                    lambda: f"print(list({n}), sorted({n}, reverse={self.expr(BOOL, 1)}), sum({n}, {t(i())}))",
                    lambda: f"print([a + b for a in {n} for b in {n} if a < b][:5])",
                    lambda: f"print(list(zip({n}, {n})), list(enumerate({n}, {i()})))",
                    lambda: f"print({i()} if {n} else {i()}, not {n})",
                    lambda: f"print(max({n}, default={i()}), tuple({n}), measure([{n}, Rope({self.expr(STR, 1)})], {n}))",
                ])())
        elif x < 0.8:
            self.put(f"{n}: Info = {{'name': {self.expr(STR, 1)}, 'n': {t(i())}, 'tags': {self.expr(('list', STR), 1)}}}")
            for _ in range(self.r.randint(1, 3)):
                self.put(self.r.choice([
                    lambda: f"{n}['n'] {self.r.choice(['+=', '=', '*='])} {t(i())}",
                    lambda: f"{n}['tags'].append({self.expr(STR, 1)})",
                    lambda: f"print({n}['name'], {n}['n'] + 1, len({n}['tags']))",
                    lambda: f"{n}['name'] = {n}['name'] + {self.expr(STR, 1)}",
                ])())
            self.put(f"print({n})")
        elif x < 0.9:
            self.put(f"print(biggest({t(i())}, {t(i())}), biggest({self.expr(STR, 1)}, {self.expr(STR, 1)}))")
        else:
            self.put(f"print(shape({self.tree(2)}), {self.tree(1)})")

    def s_field(self) -> None:
        found = []
        for v in self.scope:
            if v.now[0] == "cls":
                c = self.cls(v.now[1])
                if c is not None and not c.frozen:
                    found += [(f"{v.name}.{f}", ft) for f, ft in c.all_fields()]
            elif v.now[0] == "box":
                found.append((f"{v.name}.item", v.now[2]))
        if not found:
            return self.s_assign()
        place, t = self.r.choice(found)
        self.put(f"{place} = {self.value(t, 2)}")
        return None

    def show_expr(self, name: str, t: Ty) -> str | None:
        if t[0] == "set":
            return f"sorted({name})"
        if t[0] == "box":
            return f"{name}.item"
        return name if self.shown(t) else None

    def s_show(self) -> None:
        if self.p(0.5):
            shown = [s for v in self.scope if (s := self.show_expr(v.name, v.now)) is not None]
            if shown:
                self.put(f"print({', '.join(self.r.sample(shown, min(len(shown), self.r.randint(1, 3))))})")
                return
        n = self.r.randint(1, 3)
        end = self.r.choice(["", "", "", "", ", sep='|'", ", end='~\\n'"])
        self.put(f"print({', '.join(self.expr(self.printable(2), 2) for _ in range(n))}{end})")

    def s_expr(self) -> None:
        e = self.call(self.scalar(), 2)
        if e is None:
            return self.s_show()
        self.put(e)
        return None

    def s_assert(self) -> None:
        self.put(f"assert {self.cond(1)}, {self.expr(STR, 1)}")

    def s_yield(self) -> None:
        assert self.yields is not None
        gens = [f for f in self.funcs if f.gen and f.result == self.yields]
        if gens and self.p(0.2) and self.calls_ok:
            f = self.r.choice(gens)
            self.put(f"yield from {f.name}({', '.join(self.expr(x, 1) for x in f.params)})")
        else:
            self.put(f"yield {self.expr(self.yields, 2)}")

    def s_if(self, d: int) -> None:
        self.put(f"if {self.cond(2)}:")
        with self.block():
            self.body(self.r.randint(1, 3), d)
        while self.p(0.25):
            self.put(f"elif {self.cond(2)}:")
            with self.block():
                self.body(self.r.randint(1, 2), d)
        if self.p(0.5):
            self.put("else:")
            with self.block():
                self.body(self.r.randint(1, 3), d)

    def loop_body(self, d: int) -> None:
        keep, self.in_finally = self.in_finally, 0
        self.loops += 1
        self.inside += 1
        self.body(self.r.randint(1, 3), d)
        self.loops -= 1
        self.inside -= 1
        self.in_finally = keep

    def s_for(self, d: int) -> None:
        if self.loops >= 2:
            return self.s_new()
        target, names, src = self.source(2)
        outer = [v for v in self.targets() if v.type == names[0][1] and v.narrowed is None]
        if len(names) == 1 and outer and self.p(0.2):       # a name that lives after the loop
            target, names = self.r.choice(outer).name, []
        self.put(f"for {target} in {src}:")
        with self.block():
            self.scope += [Var(n, t, store=self.p(0.6)) for n, t in names]
            for v in self.scope:
                if self.p(0.93):
                    if v.name in src:
                        v.grow = False
            self.loop_body(d)
        if self.p(0.25):
            self.put("else:")
            with self.block():
                self.body(self.r.randint(1, 2), d)
        return None

    def s_while(self, d: int) -> None:
        if self.loops >= 2:
            return self.s_new()
        n = self.name("n")
        self.put(f"{n} = {self.r.randint(1, 5)}")
        self.put(f"while {n} > 0{' and ' + self.cond(1) if self.p(0.4) else ''}:")
        with self.block():
            self.put(f"{n} -= 1")
            self.scope.append(Var(n, INT, store=False))
            self.loop_body(d)
        if self.p(0.3):
            self.put("else:")
            with self.block():
                self.body(self.r.randint(1, 2), d)
        self.scope.append(Var(n, INT, store=False))
        return None

    def s_try(self, d: int) -> None:
        self.put("try:")
        with self.block():
            self.body(self.r.randint(1, 3), d)
            if self.p(0.4):
                if self.p(0.5):
                    self.put(f"if {self.cond(1)}:")
                    self.ind += 1
                    self.put(f"raise {self.exception()}")
                    self.ind -= 1
                else:
                    self.put(f"print({self.expr(INT, 3)})")
        handlers = self.r.choice([0, 1, 1, 1, 2])
        kinds = self.r.sample(["ValueError", "KeyError", "IndexError", "ZeroDivisionError", "(ValueError, TypeError)", "SubOops", "ArithmeticError", "LookupError",
                               "OverflowError"], max(0, handlers - 1) if handlers else 0)
        if handlers:
            kinds.append(self.r.choice(["Exception", "Exception", "Oops", "ValueError", "LookupError", "ArithmeticError"]))
        if len(kinds) == 2 and kinds[0] == kinds[1]:
            kinds.pop()
        for k in kinds:
            e = self.name("e")
            self.put(f"except {k} as {e}:")
            with self.block():
                if "Exception" not in k and "ValueError" not in k:      # (a UnicodeError's args are the message alone, by decision)
                    self.scope.append(Var(e, ("exc",), store=False))
                if self.p(0.7):
                    self.put(f"print(type({e}).__name__, {e})" if "(" not in k else f"print({e})")
                self.body(self.r.randint(1, 2), d)
                if self.p(0.1):
                    self.put("raise")
                elif self.p(0.06):
                    self.put(f"raise {self.exception()} from {e}")
        if kinds and self.p(0.25):
            self.put("else:")
            with self.block():
                self.body(self.r.randint(1, 2), d)
        if not kinds or self.p(0.35):
            self.put("finally:")
            with self.block():
                keep, self.loops, ys, self.yields = self.loops, 0, self.yields, None
                self.in_finally += 1
                self.body(self.r.randint(1, 2), d)
                self.in_finally -= 1
                self.loops, self.yields = keep, ys

    def s_with(self, d: int) -> None:
        n = self.name("w")
        self.put(f"with Guard({self.expr(STR, 0)}, {self.expr(BOOL, 1)}) as {n}:")
        with self.block():
            self.scope.append(Var(f"{n}.name", STR, store=self.p(0.5)))
            self.body(self.r.randint(1, 3), d)

    def s_narrow(self, d: int) -> None:
        vs = [v for v in self.scope if v.now[0] == "union"]
        if not vs:
            n = self.name()
            t = self.union_ty(1)
            self.put(f"{n}: {show_ty(t)} = {self.expr(t, 2)}")
            vs = [Var(n, t)]
            self.scope += vs
        v = self.r.choice(vs)
        ms = [m for m in v.now[1:] if m[0] in ("int", "str", "float", "cls", "None")]
        if not ms:
            return
        m = self.r.choice(ms)
        rest = tuple(x for x in v.now[1:] if x != m)
        other = rest[0] if len(rest) == 1 else ("union", *rest)
        test = f"{v.name} is None" if m == NONE else f"isinstance({v.name}, {show_ty(m)})"
        yes, no = m, other
        if self.p(0.4):
            test = f"{v.name} is not None" if m == NONE else f"not {test}"
            yes, no = no, yes
        self.put(f"if {test}:")
        with self.block():
            v.narrowed = yes
            self.body(self.r.randint(1, 3), d)
        if self.p(0.6):
            self.put("else:")
            with self.block():
                v.narrowed = no
                self.body(self.r.randint(1, 3), d)

    def s_match(self, d: int) -> None:
        x = self.r.random()
        guard = lambda: f" if {self.cond(1)}" if self.p(0.3) else ""      # noqa: E731
        kinds: list[tuple[str, list[tuple[str, Ty]]]] = []
        a, b, c = self.name("m"), self.name("m"), self.name("m")
        if x < 0.25:
            subject = self.expr(INT, 2)
            kinds = [("0", []), ("1 | 2 | -1", []), (a, [(a, INT)])]
        elif x < 0.4:
            subject = self.expr(STR, 2)
            kinds = [("'a' | 'b'", []), ("''", []), (a, [(a, STR)])]
        elif x < 0.6:
            subject = self.expr(("list", INT), 2)
            if subject == "[]":
                subject = "[1]"
            kinds = [("[]", []), (f"[{a}]", [(a, INT)]), (f"[0, {a}]", [(a, INT)]), (f"[{a}, *{b}]", [(a, INT), (b, ("list", INT))]), (f"[{a}, *_, {c}]", [(a, INT), (c, INT)])]
        elif x < 0.75:
            subject = self.expr(("tuple", INT, STR), 2)
            cases = [(f"(0, {a})", [(a, STR)]), (f"({b}, 'a')", [(b, INT)]), (f"({a}, {b})", [(a, INT), (b, STR)])]
        else:
            vs = [v for v in self.scope if v.now[0] == "union"]
            if not vs:
                return
            v = self.r.choice(vs)
            subject = v.name
            for m in v.now[1:]:
                n = self.name("m")
                if m == NONE:
                    kinds.append(("None", []))
                elif m[0] == "list":
                    kinds.append((f"[{n}, *_]", [(n, m[1])]))
                elif m[0] == "cls":
                    kinds.append((f"{m[1]}() as {n}" if self.p(0.5) else f"{m[1]}()", []))
                else:
                    kinds.append((f"{show_ty(m)}({n})" if self.p(0.7) else f"{show_ty(m)}() as {n}", [(n, m)]))
        if self.p(0.6):
            kinds = [y for y in kinds if self.p(0.8)]
        cases = [(pat, names, "" if pat.isidentifier() and self.p(0.5) else guard()) for pat, names in kinds]
        self.put(f"match {subject}:")
        self.ind += 1
        for pat, names, when in cases:
            self.put(f"case {pat}{when}:")
            with self.block():
                self.scope += [Var(n, t, store=self.p(0.4)) for n, t in names]
                self.body(self.r.randint(1, 2), d)
        last = cases[-1][0] if cases else ""
        if not cases or (not last.isidentifier() and last != f"({a}, {b})" and self.p(0.6)):
            self.put("case _:")
            with self.block():
                self.body(1, d)
        self.ind -= 1

    def s_closure(self, d: int) -> None:
        if self.ind > 3:
            return
        n = self.name("h")
        params = [self.scalar() for _ in range(self.r.randint(0, 2))]
        result = self.r.choice([self.scalar(), ("list", INT), self.ty(1)])
        names = [self.name("p") for _ in params]
        self.put(f"def {n}({', '.join(f'{x}: {show_ty(t)}' for x, t in zip(names, params))}) -> {show_ty(result)}:")
        shared = [v for v in self.scope if v.store and "." not in v.name and v.name.startswith("v") and self.p(0.35)]
        saved = [(v, v.store, v.narrowed) for v in self.scope]
        for v in self.scope:
            v.narrowed = None
            if v not in shared:
                v.store = False
        keep = (self.loops, self.result, self.in_finally)
        self.loops, self.result, self.in_finally = 0, result, 0
        with self.block():
            if shared:
                self.put(f"nonlocal {', '.join(v.name for v in shared)}")
            self.scope += [Var(x, t) for x, t in zip(names, params)]
            for v in shared:
                if self.p(0.7):
                    self.put(f"{v.name} = {self.expr(v.type, 2)}")
            self.body(self.r.randint(0, 2), min(d, 1))
            self.put(f"return {self.expr(result, 2)}")
        self.loops, self.result, self.in_finally = keep
        for v, s, w in saved:
            v.store, v.narrowed = s, w
            if v in shared:
                v.narrowed = None
        self.scope.append(Var(n, ("fn", tuple(params), result), store=False))

    # -- declarations ------------------------------------------------------------------------

    def function(self, head: str, params: list[tuple[str, Ty]], result: Ty | None, size: int, yields: Ty | None = None, depth: int = 2,
                 selfs: list[Var] | None = None) -> None:
        self.put(head)
        saved = (self.scope, self.loops, self.result, self.yields, self.budget, self.in_finally)
        self.scope = [Var(n, t) for n, t in params] + (selfs or [])
        self.loops, self.result, self.yields, self.budget, self.in_finally = 0, result, yields, size * 3, 0
        with self.block():
            self.body(size, depth)
            if yields is not None:
                self.s_yield()
            elif result is not None:
                self.put(f"return {self.value(result, 2)}")
        self.scope, self.loops, self.result, self.yields, self.budget, self.in_finally = saved

    def make_decorator(self) -> None:
        """A decorator of any function (ParamSpec), whose wrapper holds closures over the arguments."""
        n, r = self.name("deco"), self.r
        self.put(f"def {n}[**P, R](fn: Callable[P, R]) -> Callable[P, R]:")
        k = r.randint(1, 99)
        with self.block():
            self.put("def inner(*args: P.args, **kwargs: P.kwargs) -> R:")
            with self.block():
                kind = r.randrange(5)
                if kind == 0:
                    self.put("again: Callable[[], R] = lambda: fn(*args, **kwargs)")
                    self.put("return again()")
                elif kind == 1:
                    self.put("def once() -> R:")
                    self.put(f"    return tr({k}, fn(*args, **kwargs))")
                    self.put("")
                    self.put("return once()")
                elif kind == 2:
                    self.put("got: list[R] = []")
                    self.put("")
                    self.put("def keep(times: int) -> None:")
                    self.put("    for _ in range(times):")
                    self.put("        got.append(fn(*args, **kwargs))")
                    self.put("")
                    self.put(f"keep({r.randint(1, 3)})")
                    self.put("return got[-1]")
                elif kind == 3:
                    self.put("try:")
                    self.put("    return fn(*args, **kwargs)")
                    self.put("finally:")
                    self.put(f"    note: Callable[[int], int] = lambda q: q + {k}")
                    self.put("    tr(note(1), None)")
                else:
                    self.put("try:")
                    self.put("    return fn(*args, **kwargs)")
                    self.put("except (ValueError, ZeroDivisionError) as e:")
                    self.put(f"    tr({k}, None)")
                    self.put("    raise Oops(len(str(e))) from e")
            self.put("")
            self.put("return inner")
        self.put("")
        self.put("")
        self.decorators.append(n)

    def make_function(self) -> None:
        n = self.name("f")
        params = [self.ty(2) for _ in range(self.r.randint(0, 3))]
        names = [self.name("p") for _ in params]
        result = self.ty(2)
        gen = self.p(0.3)
        if gen:
            result = self.elem_ty(1)
        defaults = 0
        hints = [f"{x}: {show_ty(t)}" for x, t in zip(names, params)]
        for i in range(len(params) - 1, -1, -1):
            if params[i][0] not in ("int", "str", "bool", "float") or self.p(0.5):
                break
            hints[i] += f" = {self.literal(params[i])}"
            defaults += 1
        shown = f"Iterator[{show_ty(result)}]" if gen else show_ty(result)
        if self.decorators and not gen and self.p(0.4):
            for d in self.r.sample(self.decorators, self.r.randint(1, min(2, len(self.decorators)))):
                self.put(f"@{d}")
        start = len(self.lines)
        self.function(f"def {n}({', '.join(hints)}) -> {shown}:", list(zip(names, params)), None if gen else result, self.r.randint(1, 5),
                      yields=result if gen else None)
        self.put("")
        self.put("")
        cleans = gen and any(x.strip() == "finally:" or x.strip().startswith("with ") for x in self.lines[start:])
        self.funcs.append(Func(n, params, result, names, defaults, gen, cleans))

    def make_recursive(self) -> None:
        n = self.name("f")
        t = self.r.choice([INT, STR, ("list", INT)])
        self.put(f"def {n}(k: int, x: {show_ty(t)}) -> {show_ty(t)}:")
        keep, self.scope = self.scope, [Var("k", INT, store=False), Var("x", t)]
        with self.block():
            self.put(f"if k % 7 == 0 or k < 0 or k > 50:")
            self.put(f"    return {self.expr(t, 1)}")
            self.budget = 3
            self.result = t
            self.body(1, 1)
            self.put(f"y = {n}(k - 1, {self.expr(t, 1)})")
            self.scope.append(Var("y", t))
            self.put(f"return {self.expr(t, 2)}")
        self.scope = keep
        self.put("")
        self.put("")
        self.funcs.append(Func(n, [INT, t], t, ["k", "x"]))

    def make_star(self) -> None:
        n = self.name("f")
        t, u, star = self.scalar(), self.scalar(), self.scalar()
        only = [(self.name("k"), self.scalar()) for _ in range(self.r.randint(0, 2))]
        tail = ", ".join(f"{x}: {show_ty(k)}" for x, k in only)
        self.function(f"def {n}(p: {show_ty(t)}, *rest: {show_ty(star)}{', ' + tail if tail else ''}) -> {show_ty(u)}:",
                      [("p", t), *only, ("rest", ("vtuple", star))], u, self.r.randint(1, 3))
        self.put("")
        self.put("")
        self.funcs.append(Func(n, [t], u, ["p"], star=star, only=only))

    def make_coro(self) -> None:
        """A generator that is sent to, with a try around its yields."""
        n = self.name("co")
        y, s, r = self.scalar(), self.r.choice([opt(INT), opt(STR)]), self.scalar()
        inner = [f for f in self.coros if f.result[1:3] == (y, s)]
        self.put(f"def {n}(p: {show_ty(y)}) -> {show_ty(('gen', y, s, r))}:")
        keep, self.scope = self.scope, [Var("p", y), Var("got", s, store=False), Var("n", INT, store=False)]
        saved, self.calls_ok, self.result = (self.loops, self.budget, self.result), True, None
        self.loops = 0
        with self.block():
            self.put("n = 0")
            self.put("try:")
            with self.block():
                self.put("while n < 4:")
                with self.block():
                    self.put("n += 1")
                    self.put(f"got = yield {self.no_got(y)}")
                    self.budget = 3
                    self.put("print('got', got)")
                    self.put(f"if got {self.r.choice(['is None', 'is not None'])} and {self.cond(1)}:")
                    self.put(f"    {self.r.choice(['break', 'continue', 'raise ' + self.exception(), 'p = ' + self.expr(y, 1)])}")
                if inner and self.p(0.5):
                    f = self.r.choice(inner)
                    self.put(f"x = yield from {f.name}({self.no_got(f.params[0])})")
                    self.put("print('inner', x)")
            self.put(f"except {self.r.choice(['ValueError', 'Oops', 'KeyError', 'GeneratorExit'])} as e:")
            with self.block():
                self.put("print('handles', type(e).__name__, e)")
                if self.p(0.4):
                    self.put(self.r.choice(["raise", f"raise {self.exception()}"]))
            if self.p(0.6):
                self.put("finally:")
                with self.block():
                    self.put(f"print('closing', n, {self.no_got(y)})")
            self.put(f"return {self.no_got(r)}")
        self.scope = keep
        self.loops, self.budget, self.result = saved
        self.put("")
        self.put("")
        self.coros.append(Func(n, [y], ("gen", y, s, r), ["p"]))

    def no_got(self, t: Ty) -> str:
        """An expression that does not read what was sent (not bound before the first yield)."""
        keep = self.scope
        self.scope = [v for v in keep if v.name != "got"]
        e = self.expr(t, 2)
        self.scope = keep
        return e

    def make_const(self) -> None:
        t = self.scalar()
        n = f"K{len(self.consts)}"
        e = self.literal(t)
        if "float(" in e:
            e = "2.5"
        self.put(f"{n}: Final = {e}")
        self.put("")
        self.consts.append((n, t))

    def make_global(self) -> None:
        t = self.r.choice([INT, STR, FLOAT, ("list", INT), opt(INT), ("dict", STR, INT)])
        n = f"G{len(self.globals)}"
        self.put(f"{n}: {show_ty(t)} = {self.literal(t) if t != opt(INT) else 'None'}")
        self.put("")
        self.put("")
        self.put(f"def set_{n}(value: {show_ty(t)}) -> None:")
        self.put(f"    global {n}")
        self.put(f"    {n} = value")
        self.put("")
        self.put("")
        self.globals.append((n, t))

    def make_record(self) -> None:
        n = self.name("R")
        fields = [(self.name("x"), self.r.choice([INT, STR, FLOAT, BOOL, ("list", INT)])) for _ in range(self.r.randint(2, 3))]
        self.put(f"class {n}(NamedTuple):")
        for f, t in fields:
            self.put(f"    {f}: {show_ty(t)}")
        self.put("")
        self.put("")
        self.records.append((n, fields))

    def make_enum(self) -> None:
        n = self.name("E")
        kind = self.r.choice(["Enum", "Enum", "IntEnum"])
        members = ["RED", "BLUE", "TEAL"][:self.r.randint(2, 3)]
        self.put(f"class {n}({kind}):")
        for i, m in enumerate(members):
            self.put(f"    {m} = {i + 1}")
        self.put("")
        self.put("")
        self.enums.append((n, members, kind))

    def make_class(self) -> None:
        n = self.name("C")
        bases = [c for c in self.classes if not c.frozen and not c.order]
        base = self.r.choice(bases) if bases and self.p(0.5) else None
        data = base.data if base is not None else self.p(0.5)
        frozen = data and base is None and self.p(0.25)
        order = data and base is None and not frozen and self.p(0.2)
        fields = [(self.name("x"), self.scalar() if frozen or order else self.elem_ty(1)) for _ in range(self.r.randint(1 if base is None else 0, 3))]
        if order:
            fields = [(f, t if t != FLOAT else INT) for f, t in fields]
        c = Cls(n, fields, [], [], base, [], frozen, data, order)
        head = f"class {n}({base.name}):" if base is not None else f"class {n}:"
        if data:
            opts = "(frozen=True)" if frozen else "(order=True)" if order else ""
            self.put(f"@dataclass{opts}")
        self.put(head)
        self.ind += 1
        if data:
            for f, t in fields:
                self.put(f"{f}: {show_ty(t)}")
            if not fields:
                self.put("pass")
            c.params = [t for _, t in c.all_fields()]
        else:
            inherited = base.params if base is not None else []
            c.params = inherited + [t for _, t in fields]
            names = [f"a{i}" for i in range(len(c.params))]
            self.put(f"def __init__(self, {', '.join(f'{x}: {show_ty(t)}' for x, t in zip(names, c.params))}) -> None:")
            for i, (f, t) in enumerate(fields):
                if i == 0 and base is not None and self.p(0.6):
                    self.put(f"    super().__init__({', '.join(names[:len(inherited)])})")
                self.put(f"    self.{f}: {show_ty(t)} = {names[len(inherited) + i]}")
            if base is not None and (not fields or not self.lines[-len(fields) - 1].strip().startswith("super")):
                self.put(f"    super().__init__({', '.join(names[:len(inherited)])})")
            if base is None or self.p(0.3):
                self.put("")
                self.put("def __repr__(self) -> str:")
                shown = [f for f, t in fields if self.shown(t)]
                self.put(f"    return f\"{n}({', '.join('{self.' + f + '!r}' for f in shown)})\"")
        self.ind -= 1
        self.classes.append(c)
        if base is not None:
            up: Cls | None = base
            while up is not None:
                up.subs.append(c)
                up = up.base
        self.ind += 1
        todo: list[Method] = []
        if base is not None:
            todo += [m for m in base.all_methods() if self.p(0.5)]
        for _ in range(self.r.randint(0, 2)):
            kind = self.r.choice(["", "", "", "property", "gen"])
            todo.append(Method(self.name("go"), [] if kind == "property" else [self.scalar() for _ in range(self.r.randint(0, 2))],
                               self.elem_ty(1) if kind != "gen" else self.scalar(), kind))
        keep_calls, self.calls_ok = self.calls_ok, True
        for m in todo:
            names = [f"q{i}" for i in range(len(m.params))]
            shown = f"Iterator[{show_ty(m.result)}]" if m.calls == "gen" else show_ty(m.result)
            self.put("")
            if m.calls == "property":
                self.put("@property")
            sup = base is not None and m.calls == "" and any(x.name == m.name for x in base.all_methods()) and self.p(0.5)
            head = f"def {m.name}({', '.join(['self'] + [f'{x}: {show_ty(t)}' for x, t in zip(names, m.params)])}) -> {shown}:"
            params = list(zip(names, m.params))
            me = [Var(f"self.{f}", t, store=not frozen) for f, t in c.all_fields()]
            saved = c.methods
            c.methods = []
            if sup:
                self.put(head)
                self.put(f"    s0: {show_ty(m.result)} = super().{m.name}({', '.join(names)})")
                self.put(f"    tr(0, {c.all_fields()[0][0] and 0})")
                keep, self.scope = self.scope, [Var("s0", m.result)] + [Var(x, t) for x, t in params] + me
                self.put(f"    return {self.expr(m.result, 2)}")
                self.scope = keep
            else:
                self.function(head, params, None if m.calls == "gen" else m.result, self.r.randint(0, 3), yields=m.result if m.calls == "gen" else None, depth=1,
                              selfs=me)
            c.methods = saved
        c.methods += todo
        self.calls_ok = keep_calls
        self.ind -= 1
        self.put("")
        self.put("")

    def unit(self, i: int) -> None:
        self.function(f"def u{i}() -> None:", [], None, self.r.randint(5, 11), depth=3)
        # (what the unit's own names hold at the end)
        self.put("")
        self.put("")

    def program(self) -> str:
        self.lines = PRELUDE.splitlines()
        for _ in range(self.r.randint(0, 2)):
            self.make_enum()
        for _ in range(self.r.randint(0, 2)):
            self.make_const()
        for _ in range(self.r.randint(0, 2)):
            self.make_global()
        if self.p(0.4):
            self.make_record()
        for _ in range(self.r.choice([0, 0, 1, 2])):
            self.make_decorator()
        for _ in range(self.r.randint(7, 13)):
            x = self.r.random()
            if x < 0.06:
                self.make_star()
            elif x < 0.14:
                self.make_coro()
            elif x < 0.4:
                self.make_class()
            elif x < 0.5:
                self.make_recursive()
            else:
                self.make_function()
        for i in range(self.units):
            self.unit(i)
        self.lines += MAIN.splitlines()
        for i in range(self.units):
            self.put(f"run({i}, u{i})")
        if not self.coros and self.p(0.5):
            self.put(f"u{self.r.randrange(self.units)}()")
        return "\n".join(self.lines) + "\n"


PRELUDE = '''\
import functools
import math
from collections.abc import Callable, Generator, Iterator
from dataclasses import dataclass
from enum import Enum, IntEnum
from types import TracebackType
from typing import Any, Final, NamedTuple, Protocol, TypedDict

from snakehead.types import i8, i32, i64, u64

LOG: list[int] = []
KEEP: list[Callable[[], None]] = []        # closes the generators a unit leaves suspended


def tr[T](n: int, x: T) -> T:
    LOG.append(n)
    return x


class Oops(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"oops {code}")
        self.code = code


class SubOops(Oops):
    pass


class Guard:
    def __init__(self, name: str, quiet: bool) -> None:
        self.name = name
        self.quiet = quiet

    def __enter__(self) -> "Guard":
        print("enter", repr(self.name))
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> bool:
        print("exit", repr(self.name), exc is None)
        return self.quiet


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item

    def swap(self, other: T) -> T:
        old = self.item
        self.item = other
        return old

    def twice(self) -> list[T]:
        return [self.item, self.item]


class Vec:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def __repr__(self) -> str:
        return f"Vec({self.x}, {self.y})"

    def __format__(self, spec: str) -> str:
        return f"<{self.x:{spec}}|{self.y:{spec}}>"

    def __eq__(self, other: object) -> bool:
        return tr(self.x % 100, isinstance(other, Vec) and self.x == other.x)

    def __hash__(self) -> int:
        return tr(77, hash(self.x))

    def __lt__(self, other: "Vec") -> bool:
        return tr(78, (self.x, self.y) < (other.x, other.y))

    def __le__(self, other: "Vec") -> bool:
        return self.x <= other.x

    def __add__(self, other: "Vec") -> "Vec":
        return Vec(self.x + other.x, self.y + other.y)

    def __iadd__(self, other: "Vec") -> "Vec":
        self.x += other.x
        return self

    def __mul__(self, k: int) -> "Vec":
        return Vec(self.x * k, self.y * k)

    def __rmul__(self, k: int) -> "Vec":
        return tr(79, Vec(k * self.x, self.y))

    def __neg__(self) -> "Vec":
        return Vec(-self.x, -self.y)

    def __bool__(self) -> bool:
        return tr(80, self.x != 0)

    def __call__(self, k: int, more: int = 1) -> int:
        return self.x * k + more


class Bag:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def __len__(self) -> int:
        return len(self.items)      # (not logged: CPython's list(o) and sorted(o) ask for it as a hint)

    def __getitem__(self, i: int) -> int:
        return tr(82, self.items[i])

    def __setitem__(self, i: int, v: int) -> None:
        tr(83, i)
        self.items[i] = v

    def __delitem__(self, i: int) -> None:
        del self.items[i]

    def __contains__(self, v: int) -> bool:
        return tr(84, v in self.items)

    def __iter__(self) -> Iterator[int]:
        for v in self.items:
            tr(85, 0)
            yield v

    def size(self) -> int:
        return len(self.items)


class Sized2(Protocol):
    def size(self) -> int: ...


class Rope:
    def __init__(self, text: str) -> None:
        self.text = text

    def size(self) -> int:
        return len(self.text) * 2


def measure(xs: list[Sized2], extra: Sized2) -> int:
    return sum(x.size() for x in xs) + extra.size()


class Info(TypedDict):
    name: str
    n: int
    tags: list[str]


def biggest[T: (int, str)](a: T, b: T) -> T:
    return tr(86, a) if a > b else b


@dataclass
class Leaf:
    v: int


@dataclass
class Fork:
    left: "Leaf | Fork"
    right: "Leaf | Fork"
    label: str


def shape(t: Leaf | Fork) -> str:
    match t:
        case Leaf(0):
            return "zero"
        case Leaf(v=n) if n < 0:
            return f"neg{n}"
        case Leaf(n):
            return str(n)
        case Fork(Leaf(a), Leaf(b), "x"):
            return f"x{a}{b}"
        case Fork(left=Leaf(v=1 | 2 as k), right=r):
            return f"[{k} {shape(r)}]"
        case Fork(l, r, name):
            return f"({shape(l)} {shape(r)} {name!r})"


'''

MAIN = '''\
def run(n: int, f: Callable[[], None]) -> None:
    try:
        f()
    except Exception as e:
        print("escaped", type(e).__name__, e)
    for close in KEEP:
        try:
            close()
        except Exception as e:
            print("closed", type(e).__name__, e)
    KEEP.clear()
    print(n, LOG)
    LOG.clear()


'''


def program(seed: int, units: int = 14) -> str:
    return Gen(seed, units).program()


if __name__ == "__main__":
    print(program(int(sys.argv[1])), end="")
