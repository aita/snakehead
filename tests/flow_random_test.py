# SPDX-License-Identifier: MIT
"""Random programs without hints against CPython, for the types that the flow of types proves (docs/design/flow-types.md, 9 and 10).

    python tests/flow_random_test.py [--snakehead PATH] [--shvm PATH] [--seed N] [--count N] [--cases N] [--cc] [-j N]

Each program has many cases of one shape: a value that a random expression gives goes through a field that is an Any
(another class has one of its name with several types) to functions that are also called with one type each, `take(Box(E).v)`. Where
the solver has proved what E gives, the value is read as that type. A proof that is wrong is a TypeError or another text
here: CPython's output is the judge. The expressions are the built-ins that give back what they are given (a start, a default, a
sentinel, a key, digits), operators of ints, bools, floats and Enums' members, and tests of a name that a := binds again.

The programs run on the VM; --cc builds them in C++. Both switches are on by default (SNAKEHEAD_FLOW_FIRST, SNAKEHEAD_FLOW_CONVERT).
"""
from __future__ import annotations

import argparse
import ast
import json
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

HEAD = '''# snakehead: mode=python
import copy
import functools
import itertools
import operator
from enum import Enum, IntEnum, StrEnum


class IE(IntEnum):
    A = 1
    B = 2


class SE(StrEnum):
    A = "x"
    B = "y"


class N:
    def __init__(self, v, nx=None):
        self.v = v
        self.nx = nx

    def __repr__(self):
        return f"N({self.v!r})"

    def __eq__(self, o):
        return isinstance(o, N) and self.v == o.v


class M(N):
    pass


class Box:
    def __init__(self, v):
        self.v = v


class Other:
    def __init__(self, v):
        self.v = v


class Planet(Enum):
    X = (1, 2.5)
    Y = ("y", None)

    def __init__(self, a, b):
        self.a = a
        self.b = b


class Named(Enum):
    def tell(self):
        return self.value


class Letter(Named):
    A = "a"
    B = 3


class Ix:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        return self.n


class Over:
    def run(self):
        return "run"

    class part:
        def __init__(self):
            self.v = 7


class Under(Over):
    class run:
        pass

    def part(self):
        return 2.5


class Sink:
    def __init__(self):
        self.last = None

    def write(self, s):
        self.last = s if self.last is None else self.last + s
        return len(s)


class Asked:
    def __init__(self):
        self.seen = None

    @property
    def p(self):
        self.seen = 1
        return self.seen


class Vec:
    """Operators that answer some operands and leave others to them. (A comparison that gives no bool is an error in Snakehead.)"""

    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return f"Vec({self.x!r})"

    def __add__(self, o):
        if isinstance(o, Vec):
            return Vec(self.x + o.x)
        if isinstance(o, str):
            return o
        return NotImplemented

    def __radd__(self, o):
        return self.x if isinstance(o, int) else [o]

    def __mul__(self, o):
        return Vec(self.x * o) if isinstance(o, int) else NotImplemented

    def __eq__(self, o):
        if isinstance(o, Vec):
            return self.x == o.x
        return True if isinstance(o, str) else NotImplemented

    def __lt__(self, o):
        return self.x < o.x if isinstance(o, Vec) else True if isinstance(o, int) else NotImplemented

    def __gt__(self, o):
        return self.x > o.x if isinstance(o, Vec) else False

    def __hash__(self):
        return 1


class Acc(Vec):
    def __iadd__(self, o):
        self.x = o
        return self if isinstance(o, int) else 2.5

    def __rmul__(self, o):
        return ("rmul", o)


class Items:
    """Iterated by a generator."""

    def __init__(self, xs):
        self.xs = xs

    def __iter__(self):
        for q in self.xs:
            yield q

    def __len__(self):
        return len(self.xs)


class Walk(Items):
    """Iterated by itself."""

    def __iter__(self):
        self.i = 0
        return self

    def __next__(self):
        if self.i >= len(self.xs):
            raise StopIteration
        self.i += 1
        return self.xs[self.i - 1]


class Seq(Items):
    """Iterated by its items."""

    def __getitem__(self, i):
        return self.xs[i]


class Old:
    def __init__(self, xs):
        self.xs = xs

    def __getitem__(self, i):
        return self.xs[i]


class Mine(ValueError):
    def __init__(self, v):
        self.v = v


class Under2(Mine):
    pass


def gen(*xs):
    for q in xs:
        yield q


def both(a, b):
    yield from a
    got = yield b
    if got is not None:
        yield got


def raises(e):
    raise e


others = [Other(1), Other("s"), Other(None), Other(2.5), Other([1])]
print([o.v for o in others])


def show(x):
    print(repr(x), type(x).__name__)
'''


SMALL = '''# snakehead: mode=python
import functools
import itertools
import json
import operator


class Own:
    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return "Own"

    def NAME(self, o):
        return Own(GIVES)


class Called:
    def __init__(self):
        self.k = -1

    def __call__(self):
        self.k += 1
        return xs[self.k]


class Iterated:
    def __iter__(self):
        return iter(xs)


class Indexed:
    def __getitem__(self, i):
        return xs[i]


class Stepped:
    def __init__(self):
        self.k = -1

    def __iter__(self):
        return self

    def __next__(self):
        self.k += 1
        if self.k > 1:
            raise StopIteration
        return xs[self.k]


class Holder:
    @property
    def items(self):
        return xs


def pick(i):
    return xs[i]


def gen():
    for q in xs:
        yield q


'''
# what a library gets the two values of `xs` by
WAYS = [
    *(f"functools.reduce(OP, {given})" for given in (
        "xs", "tuple(xs)", "iter(xs)", "(q for q in xs)", "map(pick, [0, 1])", "map(lambda i: xs[i], [0, 1])", "{0: xs[0], 1: xs[1]}.values()", "{'k': xs}['k']", "Iterated()",
        "Indexed()", "Stepped()", "gen()", "Holder().items", "itertools.islice(iter(Called(), 0), 2)", "reversed([xs[1], xs[0]])", "filter(lambda q: True, xs)", "[q[1] for q in enumerate(xs)]",
        "[q[0] for q in zip(xs, xs)]", "itertools.chain([xs[0]], [xs[1]])", "[*xs]", "xs[:]")),
    "list(itertools.accumulate(xs, OP))[-1]", "list(itertools.starmap(OP, [(xs[0], xs[1])]))[0]", "list(itertools.starmap(lambda p, q: OP(pick(p), pick(q)), [(0, 1)]))[0]",
    "OP(*xs)", "OP(xs[0], xs[1])", "[OP][0](xs[0], xs[1])", "functools.partial(OP, xs[0])(xs[1])", "list(map(OP, [xs[0]], [xs[1]]))[0]",
    "functools.reduce(lambda p, q: OP(p, q), xs)",
]

LATE = ["late = itertools.accumulate(xs, OP)", "late = itertools.accumulate(iter(xs), OP)", "box = {'k': [xs]}\nlate = itertools.accumulate(itertools.chain.from_iterable(box['k']), OP)",
        "late = itertools.accumulate((q for q in xs), OP)", "late = itertools.accumulate(map(lambda q: q, xs), OP)"]


class Maker:
    def __init__(self, r: random.Random) -> None:
        self.r = r

    def of(self, kind: str) -> str:
        r = self.r
        match kind:
            case "int": return r.choice(["0", "1", "7", "-3", "len('ab')"])
            case "bool": return r.choice(["True", "False", "(1 < 2)"])
            case "float": return r.choice(["0.5", "2.0", "-1.25", "3.7"])
            case "str": return r.choice(["''", "'a'", "'bc'"])
            case "ie": return r.choice(["IE.A", "IE.B"])
            case "se": return r.choice(["SE.A", "SE.B"])
            case "none": return "None"
            case _: return r.choice(["N(1)", "N(2, N(3))", "M(4)", "M(5, N(6))"])

    def kinds(self) -> list[str]:
        """The kinds of a list's items: mostly one, or two."""
        pool = self.r.choice([["int", "bool", "float", "ie"], ["str", "se"], ["n"], ["int", "none"], ["n", "none"]])
        return self.r.sample(pool, self.r.choice([1, 1, 2]) if len(pool) > 1 else 1)

    def seq(self, kinds: list[str], least: int = 0) -> str:
        items = [self.of(self.r.choice(kinds)) for _ in range(self.r.randint(least, 3))]
        return "[" + ", ".join(items) + "]"

    def number(self) -> str:
        return self.of(self.r.choice(["int", "bool", "float", "ie"]))

    def whole(self) -> str:
        """An operand of the operators on bits, which Snakehead refuses floats for."""
        return self.of(self.r.choice(["int", "bool", "ie"]))

    def any(self) -> str:
        return self.of(self.r.choice(["int", "bool", "float", "str", "ie", "se", "none", "n"]))

    def value(self) -> str:
        r = self.r
        n, k = self.number, self.kinds()
        start = lambda a: r.choice([f", {a}", f", start={a}"])
        match r.randrange(46):
            case 0: return f"sum({self.seq([r.choice(['int', 'bool', 'float', 'ie'])])}{r.choice(['', start(n())])})"
            case 1: return f"next(iter({self.seq(k)}), {self.any()})"
            case 2: return f"next(iter(lambda: {self.any()}, {self.any()}), {self.any()})"
            case 3: return f"round({n()}{r.choice(['', ', None', ', 1', ', ndigits=None', ', ndigits=1', ', -1'])})"
            case 4: return f"{r.choice(['min', 'max'])}({self.seq(['int', 'float'])}, default={self.any()})"
            case 5: return f"{r.choice(['min', 'max'])}({n()}, {n()}{r.choice(['', ', key=lambda q: -q'])})"
            case 6 | 7: return f"({n()}) {r.choice(['+', '-', '*', '//', '%', '/'])} ({n()})"
            case 8: return f"({self.whole()}) {r.choice(['&', '|', '^', '<<'])} ({self.whole()})"
            case 9: return f"{r.choice(['-', '+', 'not ', 'abs'])}({n()})" if r.random() < 0.8 else f"~({self.of(r.choice(['int', 'ie']))})"
            case 10: return f"({self.any()} {r.choice(['and', 'or'])} {self.any()})"
            case 11: return f"({self.any()} if {self.any()} else {self.any()})"
            case 12: return f"dict(enumerate({self.seq(k)}{r.choice(['', start(r.choice(['1', 'True', 'IE.A']))])})).get({r.choice(['0', '1', '9'])}{r.choice(['', ', ' + self.any()])})"
            case 13: return f"{{1: {self.any()}}}.{r.choice(['get', 'pop', 'setdefault'])}({r.choice(['1', '2'])}, {self.any()})"
            case 14: return f"sorted({self.seq(['int', 'bool', 'ie', 'float'], 1)}{r.choice(['', ', reverse=True', ', key=lambda q: -q'])})[0]"
            case 15: return f"list(map(lambda q: {r.choice(['q', self.any()])}, {self.seq(k, 1)}))[0]"
            case 16: return f"list(filter({r.choice(['None', 'lambda q: True'])}, {self.seq(k, 1)}))[-1]"
            case 17: return f"getattr({self.of('n')}, {r.choice(['chr(118)', repr('v'), repr('w')])}, {self.any()})" if r.random() < 0.15 else f"getattr({self.of('n')}, {r.choice([repr('v'), repr('w')])}, {self.any()})"
            case 18: return f"list(zip({self.seq(k, 1)}, {self.seq(['int'], 1)}))[0][{r.choice(['0', '1', '-1', '-2'])}]"
            case 19: return f"list(reversed({self.seq(k, 1)}))[0]"
            case 20: return f"({n()}).{r.choice(['real', 'numerator'])}" if r.random() < 0.3 else f"divmod({n()}, {n()})[{r.choice(['0', '1'])}]"
            # (of no negative number: with a float that is a complex, which Snakehead has not)
            case 21: return r.choice(["pow({}, {})", "({}) ** ({})"]).format(n().replace("-", ""), n())
            case 22: return f"({self.seq(k, 1)} {r.choice(['+', '*'])} {r.choice([self.seq(self.kinds(), 1), '2'])})[-1]"
            case 23: return f"({self.seq(k, 1)} * Ix(2))[-1]"
            case 24: return f"(Ix(2) * {self.of('str')})"
            case 25: return f"Planet.{r.choice('XY')}.{r.choice('ab')}"
            case 26: return f"Letter.{r.choice('AB')}.{r.choice(['tell()', 'value', 'name'])}"
            case 27: return r.choice(["Over().run()", "Under().part()", "Over().part().v", "type(Under().run()).__name__", "Over.part().v"])
            case 28: return f"{r.choice(['int', 'float', 'str', 'bool'])}({n()})"
            case 29 | 30: return f"{self.many(k)}"
            case 31: return f"({self.vec()} {r.choice(['+', '+', '*'])} {r.choice([self.vec(), self.any()])})"
            case 32: return f"({r.choice([self.vec(), self.of(r.choice(['int', 'str']))])} {r.choice(['+', '*'])} {self.vec()})"
            case 33: return f"({self.vec()} {r.choice(['==', '!=', '==', '<', '>'])} {r.choice([self.vec(), self.of('int'), self.of('str')])})"
            case 34: return f"({r.choice([self.of('int'), self.of('str')])} {r.choice(['==', '!=', '==', '<', '>'])} {self.vec()})"
            case 35: return f"({n()} < {n()} < {self.vec()})"
            case 36: return f"copy.{r.choice(['copy', 'deepcopy'])}({r.choice([self.any(), self.vec(), 'Box(' + self.any() + ').v', self.seq(k, 1) + '[0]'])})"
            case 37: return f"copy.{r.choice(['copy', 'deepcopy'])}(Box({self.seq(k, 1)})).v[-1]"
            case 38: return r.choice(["bytearray(b'ab')[1]", "bytearray(b'ab').decode()", "(bytearray(b'a') + b'b').hex()", "b'a b'.split()[0].decode()", "b'ab'.find(b'b')", "len(bytearray(b'a') * 2)",
                                      "next(iter(bytearray(b'q')))", "bytearray(b'ab').pop()", "(b'a' + bytearray(b'b')).startswith(b'a')", "(5).bit_length()", "(2.0).is_integer()"])
            case 39: return f"{r.choice(['Seq', 'Old'])}({self.seq(k, 1)})[{r.choice(['0', '-1'])}]"
            case 40: return f"type({self.any()}).__name__"
            case 41 | 42: return f"functools.reduce(operator.{r.choice(['add', 'add', 'mul'])}, {self.held()})"
            case 43: return f"list(itertools.accumulate({self.held()}, operator.{r.choice(['add', 'mul'])}))[-1]"
            case _: return f"list(itertools.starmap(operator.{r.choice(['add', 'mul'])}, [({self.vec()}, {self.any()})]))[0]"

    def vec(self) -> str:
        return f"{self.r.choice(['Vec', 'Vec', 'Acc'])}({self.of(self.r.choice(['int', 'bool']))})"

    def held(self) -> str:
        """Objects with operators beside other values, in a container on its way to a library."""
        r = self.r
        xs = ", ".join([self.vec(), *[r.choice([self.any(), self.vec()]) for _ in range(r.randint(1, 2))]])
        return r.choice([f"[{xs}]", f"({xs},)", f"Box([{xs}]).v", f"{{'k': [{xs}]}}['k']", f"gen({xs})", f"[q for q in [{xs}]]"])

    def many(self, k: list[str]) -> str:
        """An item of what a generator or an object of the program's gives."""
        r = self.r
        xs = self.seq(k, 1)
        it = r.choice([f"gen(*{xs})", f"gen({self.any()}, {self.any()})", f"both({xs}, {self.any()})", f"Items({xs})", f"Walk({xs})", f"Old({xs})", f"Seq({xs})",
                       f"both(Items({xs}), {self.any()})", f"both(gen(*{xs}), {self.any()})"])
        return r.choice([f"next(iter({it}))", f"list({it})[-1]", f"[q for q in {it}][0]", f"next(iter({it}), {self.any()})", f"list(zip({it}, [1]))[0][0]", f"list(map(lambda q: q, {it}))[0]"])

    def case(self, i: int) -> str:
        r = self.r
        takes = {"int": "3", "bool": "True", "float": "1.5", "str": "'t'", "n": "N(9)"}
        out = []
        for kind_, value in takes.items():   # (each is called with values of one type, and with the case's)
            out += [f"def take{i}_{kind_}(n):", f"    {r.choice(['return n', 'got = n; return got', 'return n if n is not None else n'])}", "", ""]
        def shows(x: str, pad: str = "    ") -> list[str]:
            return [f"{pad}show(take{i}_{k}({x}))" for k in takes]
        out += [f"def case{i}():"]
        kind = r.randrange(15)
        if kind == 0:   # a := in the test that narrows
            a, b, c = self.of("n"), self.of("n"), r.choice(["is None", "is not None"])
            out += [f"    x = {r.choice([a, b, 'None'])}",
                    f"    if x is not None and ((x := x.nx) {c} or x.v) and show(x) is None:",
                    *shows("x", "        "), *shows("x")]
        elif kind == 1:   # a loop that narrows, and one that joins
            out += [f"    x = {self.any()}", f"    for q in {self.seq(self.kinds())}:", f"        x = {r.choice(['q', 'x', self.value()])}", *shows("Box(x).v", "        "), *shows("Box(x).v")]
        elif kind == 2:   # an operator with =
            op = r.choice(["+", "-", "*", "&", "|", "^", "//", "/"])
            n = self.whole if op in "&|^" else self.number
            out += [f"    x = {n()}", f"    b = Box({n()})", f"    x {op}= {n()}", f"    b.v {op}= {n()}",
                    *shows("Box(x).v"), *shows("b.v")]
        elif kind == 3:   # what the library calls on an object
            out += ["    s = Sink()", f"    print({self.any()}, file=s{r.choice(['', ', end=' + repr('!')])})", *shows("Box(s.last).v"),
                    "    a = Asked()", f"    show(hasattr(a, {'p'!r}))", *shows("Box(a.seen).v")]
        elif kind == 10:   # what a clause catches
            e = r.choice(["Mine(1)", "Mine('m')", "Under2(None)", "ValueError('v')", "KeyError(1)", "Mine"]) if r.random() < 0.8 else "TypeError()"
            by = r.choice(["Mine", "ValueError", "(Mine, TypeError)", "KeyError", "Under2", "Exception", "(KeyError, Mine)", "LookupError"])
            out += ["    try:", f"        raises({e})" if e != "Mine" else "        raises(Mine(2.5))", f"    except {by} as e:",
                    "        show(type(e).__name__)", "        x = e", f"        show(isinstance(x, {r.choice(['Mine', 'KeyError', 'ValueError', 'Under2'])}))",
                    "        if isinstance(x, Mine):", *shows("Box(x.v).v", "            ")]
        elif kind == 11:   # an operator's own method with =
            out += [f"    x = {self.vec()}", f"    b = Box({r.choice([self.vec(), '[1]', self.of('int')])})", f"    x += {self.any()}", f"    b.v += {self.vec()}" if r.random() < 0.7 else "    pass",
                    "    show(x)", "    show(b.v)", *shows("Box(x).v")]
        elif kind >= 13:   # a class of its own, whose operator meets one kind of operand here and others in a library
            op, name = r.choice([("+", "add"), ("-", "sub"), ("*", "mul")])
            side, seen = r.choice(["", "", "r"]), r.choice(["int", "float", "str"])
            out[-1:-1] = [f"class Own{i}:", "    def __init__(self, x):", "        self.x = x", "", f"    def __{side}{name}__(self, o):",
                          f"        return Own{i}({r.choice(['o', '[self.x, o]', '(o,)', 'o if self.x else self.x'])})", "", ""]
            mine, other = f"Own{i}(1)", self.any()
            xs = f"{other}, {mine}" if side else f"{mine}, {other}"
            held = r.choice([f"[{xs}]", f"({xs})", f"Box([{xs}]).v", f"{{'k': [{xs}]}}['k']", f"[q for q in [{xs}]]", f"gen({xs})", f"Items([{xs}])"])
            call = r.choice([f"functools.reduce(operator.{name}, {held})", f"list(itertools.accumulate({held}, operator.{name}))[-1]",
                             f"list(itertools.starmap(operator.{name}, [({xs})]))[0]", f"operator.{name}({xs})"])
            out += [f"    show(({self.of(seen)} {op} {mine}).x)" if side else f"    show(({mine} {op} {self.of(seen)}).x)", f"    x = {call}", "    show(x.x)"]
        elif kind == 12:   # a loop over what gives items, and a generator that is sent a value
            out += [f"    for q in {r.choice(['Items', 'Walk', 'Old', 'gen'])}({self.seq(self.kinds(), 1)}):", *shows("Box(q).v", "        "),
                    f"    g = both({self.seq(self.kinds())}, {self.any()})", "    for q in g:", *shows("Box(q).v", "        "),
                    f"    g = both([], {self.any()})", "    next(g)", f"    x = g.send({self.any()}) if {r.choice(['True', '1 < 2'])} else None", *shows("Box(x).v")]
        else:
            out += [f"    x = {self.value()}", *shows("Box(x).v")] if r.random() < 0.5 else shows(f"Box({self.value()}).v")
        out += [f"    show(take{i}_{k}({v}))" for k, v in takes.items()] + ["", "", f"print('case {i}')", "try:", f"    case{i}()", "except Exception as e:", "    print('raised', type(e).__name__)", ""]
        return "\n".join(out)

    def small(self) -> str:
        """A class whose operator meets one kind of operand in the program and another in a library, which gets there in one of the
        ways of WAYS: alone, as in a larger program anything that is given away anywhere opens the class."""
        r = self.r
        op, name = r.choice([("+", "add"), ("-", "sub"), ("*", "mul")])
        side = r.choice(["", "", "r"])
        kinds = {"int": ["3", "0"], "float": ["2.5"], "str": ["'ab'"], "none": ["None"], "list": ["[7]"]}
        seen, other = (r.choice(kinds[k]) for k in r.sample(list(kinds), 2))
        gives = r.choice(["o", "[self.x, o]", "(o,)", "o if self.x else self.x"])
        self.given = type(ast.literal_eval(other)).__name__
        if r.random() < 0.5:   # (a value of which the solver knows nothing)
            other = f"json.loads({json.dumps(json.dumps(ast.literal_eval(other)))})"
        # (a library has the list before there is anything in it)
        late = r.choice(LATE).replace("OP", f"operator.{name}") if r.random() < 0.25 else ""
        out = [SMALL.replace("NAME", f"__{side}{name}__").replace("GIVES", gives),
               *(["xs = []", late, "xs.append(Own(1))"] if late else ["xs = [Own(1)]"]), f"xs.{'insert(0, ' if side else 'append('}{other})", *(["a, b = xs"] if r.random() < 0.3 else [])]
        way = "list(late)[-1]" if late else r.choice(WAYS).replace("OP", f"operator.{name}")
        return "\n".join([*out, f"print(repr(({seen} {op} Own(1)).x))" if side else f"print(repr((Own(1) {op} {seen}).x))", "try:", f"    print(repr({way}.x))",
                          "except TypeError as e:", "    print('TypeError')", ""])

    def program(self, cases: int) -> str:
        if cases == 0:
            return self.small()
        return HEAD + "\n\n" + "\n\n".join(self.case(i) for i in range(cases))


def run(argv: list[str], cwd: Path, env: dict[str, str] | None = None) -> tuple[int, str, str]:
    r = subprocess.run(argv, cwd=cwd, capture_output=True, text=True, encoding="utf-8", timeout=300, env=env)
    return r.returncode, r.stdout, r.stderr


def one(a: argparse.Namespace, seed: int, env: dict[str, str]) -> str:
    """What is wrong with the program of a seed: nothing, or its first line that differs."""
    maker = Maker(random.Random(seed))
    text = maker.program(a.cases)
    with tempfile.TemporaryDirectory() as tmp:
        at = Path(tmp)
        (at / "p.py").write_text(text, encoding="utf-8")
        wanted = run([sys.executable, "p.py"], at)
        if wanted[0] != 0:
            return f"seed {seed}: CPython ends with {wanted[2].strip().splitlines()[-1]}"
        if a.cases == 0 and not a.off:   # (the solver's set itself: a program this small may run right with one that is too narrow)
            sets = run([str(a.snakehead), "check", "p.py"], at, {**env, "SNAKEHEAD_FLOW_SHOW": "1"})[1]
            held = {x for line in sets.splitlines() if line.startswith("v p.py ") and "__ o\t" in line for x in line.split("\t")[1].split(",")}
            if not held & {"*", maker.given}:
                return f"seed {seed}: the operand may be {maker.given}, which is not in {sorted(held)}"
        if a.cc:
            got = run([str(a.snakehead), "run", "--native", "p.py"], at, env)
        else:
            made = run([str(a.snakehead), "build", "--vm", "p.py", "-o", "p.img"], at, env)
            if made[0] != 0:
                return f"seed {seed}: refused: {(made[1] + made[2]).strip().splitlines()[-1]}"
            got = run([str(a.shvm), "p.img"], at, env)
        if got[1] == wanted[1]:
            return ""
        mine, theirs = got[1].splitlines(), wanted[1].splitlines()
        k = next((k for k, (x, y) in enumerate(zip(mine, theirs)) if x != y), min(len(mine), len(theirs)))
        case = next((x for x in reversed(theirs[:k + 1]) if x.startswith("case ")), "the head")
        return f"seed {seed}, {case}: {mine[k] if k < len(mine) else got[2].strip()[-300:]!r}, CPython {theirs[k] if k < len(theirs) else '(nothing)'!r}"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build/default/compiler/ocaml/src/cli/main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=24)
    ap.add_argument("--cases", type=int, default=25)
    ap.add_argument("--cc", action="store_true", help="build and run them in C++")
    ap.add_argument("--off", action="store_true", help="with both switches off")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--print", type=int, metavar="SEED", help="only print a seed's program")
    a = ap.parse_args()
    if a.print is not None:
        print(Maker(random.Random(a.print)).program(a.cases))
        return 0
    a.snakehead = a.snakehead.resolve()
    if not a.cc:
        if a.shvm is None:
            a.shvm = ROOT / "build" / "vm" / "shvm"
            subprocess.run([sys.executable, str(ROOT / "runtime/vm/build.py")], check=True, stdout=subprocess.DEVNULL)
        a.shvm = a.shvm.resolve()
    env = {**os.environ, **({"SNAKEHEAD_FLOW_FIRST": "0", "SNAKEHEAD_FLOW_CONVERT": "0"} if a.off else {})}
    with ThreadPoolExecutor(a.j) as pool:
        wrong = [w for w in pool.map(lambda s: one(a, s, env), range(a.seed, a.seed + a.count)) if w]
        if a.cases:   # (and as many small ones, --cases 0)
            alone = argparse.Namespace(**{**vars(a), "cases": 0})
            wrong += ["small " + w for w in pool.map(lambda s: one(alone, s, env), range(a.seed, a.seed + 4 * a.count)) if w]
    for w in wrong:
        print("FAIL", w)
    print(f"{a.count} programs of {a.cases} cases from seed {a.seed}: {len(wrong)} fail")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
