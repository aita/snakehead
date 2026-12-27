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
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

HEAD = '''# snakehead: dynamic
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


others = [Other(1), Other("s"), Other(None), Other(2.5), Other([1])]
print([o.v for o in others])


def show(x):
    print(repr(x), type(x).__name__)
'''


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
        match r.randrange(29):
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
            case _: return f"{r.choice(['int', 'float', 'str', 'bool'])}({n()})"

    def case(self, i: int) -> str:
        r = self.r
        takes = {"int": "3", "bool": "True", "float": "1.5", "str": "'t'", "n": "N(9)"}
        out = []
        for kind_, value in takes.items():   # (each is called with values of one type, and with the case's)
            out += [f"def take{i}_{kind_}(n):", f"    {r.choice(['return n', 'got = n; return got', 'return n if n is not None else n'])}", "", ""]
        def shows(x: str, pad: str = "    ") -> list[str]:
            return [f"{pad}show(take{i}_{k}({x}))" for k in takes]
        out += [f"def case{i}():"]
        kind = r.randrange(10)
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
        else:
            out += [f"    x = {self.value()}", *shows("Box(x).v")] if r.random() < 0.5 else shows(f"Box({self.value()}).v")
        out += [f"    show(take{i}_{k}({v}))" for k, v in takes.items()] + ["", "", f"print('case {i}')", "try:", f"    case{i}()", "except Exception as e:", "    print('raised', type(e).__name__)", ""]
        return "\n".join(out)

    def program(self, cases: int) -> str:
        return HEAD + "\n\n" + "\n\n".join(self.case(i) for i in range(cases))


def run(argv: list[str], cwd: Path, env: dict[str, str] | None = None) -> tuple[int, str, str]:
    r = subprocess.run(argv, cwd=cwd, capture_output=True, text=True, encoding="utf-8", timeout=300, env=env)
    return r.returncode, r.stdout, r.stderr


def one(a: argparse.Namespace, seed: int, env: dict[str, str]) -> str:
    """What is wrong with the program of a seed: nothing, or its first line that differs."""
    text = Maker(random.Random(seed)).program(a.cases)
    with tempfile.TemporaryDirectory() as tmp:
        at = Path(tmp)
        (at / "p.py").write_text(text, encoding="utf-8")
        wanted = run([sys.executable, "p.py"], at)
        if wanted[0] != 0:
            return f"seed {seed}: CPython ends with {wanted[2].strip().splitlines()[-1]}"
        if a.cc:
            got = run([str(a.snakehead), "run", "p.py"], at, env)
        else:
            made = run([str(a.snakehead), "vm", "p.py", "-o", "p.img"], at, env)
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
    for w in wrong:
        print("FAIL", w)
    print(f"{a.count} programs of {a.cases} cases from seed {a.seed}: {len(wrong)} fail")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
