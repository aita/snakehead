# SPDX-License-Identifier: MIT
"""Every signature a typed module exports, called from dynamic code (`# snakehead: mode=python`): for each
type below, a function that takes it, gives it, takes it as *args, after *, with a default..., a
method, a property, a field, a generator and a module variable, called by name and as a value
(`[m.f][0](x)`); and a standard module's functions of an Iterable[T] parameter, given each kind of iterable. Each is a program of its own, run by CPython, on the register VM (--shvm) and as C++:

- the same output as CPython's;
- or refused with a message: by the checker (or the lowering, for what only the VM runs), or by a
  TypeError that says dynamic code does not do it yet;
- never an error of the C++ compiler, and never another output.

    python tests/dynamic_signatures_test.py [--cc clang|gcc] [--shvm EXE] [-j N] [--shard K/N] [--sample] [-k FORM]

About 970 programs: 10 minutes on 4 cores. --sample: a fixed seventh of them, about a minute, in which every
form and every type is met.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Callable
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent

MODULE = '''from enum import Enum
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from typing import Any, Literal, NamedTuple, TypedDict


class C:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"C({self.n})"


@dataclass(frozen=True)
class P:
    x: int
    y: float


class N(NamedTuple):
    a: int
    b: str


class E(Enum):
    A = 1
    B = 2


class D(TypedDict):
    k: int


def gen() -> Iterator[int]:
    yield 1
    yield 2


def inc(x: int) -> int:
    return x + 1


'''

# (a type, a value of it)
TYPES = [
    ('int', '3'),
    ('float', '2.5'),
    ('bool', 'True'),
    ('str', '"s"'),
    ('bytes', 'b"b"'),
    ('bytearray', 'bytearray(b"q")'),
    ('int | None', '3'),
    ('str | None', 'None'),
    ('float | None', '1.5'),
    ('bytes | None', 'b"x"'),
    ('int | str', '4'),
    ('int | float', '4'),
    ('C | None', 'C(1)'),
    ('list[int] | None', '[1]'),
    ('str | list[str]', '["a"]'),
    ('C', 'C(2)'),
    ('P', 'P(1, 2.0)'),
    ('N', 'N(1, "b")'),
    ('E', 'E.B'),
    ('D', '{"k": 3}'),
    ('list[int]', '[1, 2]'),
    ('list[str]', '["a"]'),
    ('list[float]', '[1.5]'),
    ('list[bool]', '[True]'),
    ('list[C]', '[C(1)]'),
    ('list[P]', '[P(1, 2.0)]'),
    ('list[E]', '[E.A]'),
    ('list[bytes]', '[b"a"]'),
    ('list[list[int]]', '[[1], [2]]'),
    ('list[tuple[str, str]]', '[("a", "b")]'),
    ('list[tuple[int, list[str]]]', '[(1, ["b"])]'),
    ('list[dict[str, int]]', '[{"a": 1}]'),
    ('list[str | None]', '["a", None]'),
    ('list[int | str]', '[1, "a"]'),
    ('list[Any]', '[1, "a"]'),
    ('list[set[int]]', '[{1}]'),
    ('tuple[int, str]', '(1, "a")'),
    ('tuple[int, ...]', '(1, 2, 3)'),
    ('tuple[str, ...]', '("a", "b")'),
    ('tuple[int, tuple[str, float]]', '(1, ("a", 2.5))'),
    ('tuple[list[int], int]', '([1], 2)'),
    ('tuple[list[tuple[str, str]], list[str]]', '([("a", "b")], ["c"])'),
    ('tuple[int, str] | None', '(1, "a")'),
    ('tuple[C, P]', '(C(1), P(1, 2.0))'),
    ('tuple[Any, ...]', '(1, "a")'),
    ('dict[str, int]', '{"a": 1}'),
    ('dict[int, str]', '{1: "a"}'),
    ('dict[str, Any]', '{"a": 1}'),
    ('dict[str, list[int]]', '{"a": [1]}'),
    ('dict[str, str]', '{"a": "b"}'),
    ('dict[tuple[int, int], str]', '{(1, 2): "a"}'),
    ('dict[str, C]', '{"a": C(1)}'),
    ('set[int]', '{1}'),
    ('set[str]', '{"a"}'),
    ('frozenset[int]', 'frozenset({1})'),
    ('Any', '3'),
    ('Literal[1, 2]', '1'),
    ('Literal["a"]', '"a"'),
    ('Callable[[int], int]', 'inc'),
    ('Iterator[int]', 'gen()'),
    ('type[C]', 'C'),
    ('object', '3'),
]

# What a form gives: the typed module's text, the expressions of the type (printed as an item of a
# list, so that each is an Any), and one printed as it is
Form = Callable[[str, str], tuple[str, list[str], str]]


def give(t: str, v: str) -> tuple[str, list[str], str]:
    return f"def f() -> {t}:\n    return {v}\n", ["m.f()", "[m.f][0]()"], ""


def take(t: str, v: str) -> tuple[str, list[str], str]:
    return (f"def f(x: {t}, /, b: int = 2) -> int:\n    return b\n", [], f"m.f({v}), m.f({v}, b=4), [m.f][0]({v})")


def through(t: str, v: str) -> tuple[str, list[str], str]:
    return f"def f(x: {t}) -> {t}:\n    return x\n", [f"m.f({v})", f"m.f(*[{v}])", f"m.f(x={v})"], ""


def through_value(t: str, v: str) -> tuple[str, list[str], str]:
    return f"def f(x: {t}) -> {t}:\n    return x\n", [f"[m.f][0]({v})", f"[m.f][0](*[{v}])", f"[m.f][0](x={v})"], ""


def default(t: str, v: str) -> tuple[str, list[str], str]:
    optional = t if "None" in t or t in ("Any", "object") else f"{t} | None"
    return (f"def f(a: int, x: {optional} = None) -> str:\n    return \"d\"\n", [], f"m.f(1), m.f(1, {v}), m.f(a=1, x={v})")


def star(t: str, v: str) -> tuple[str, list[str], str]:
    return (f"def f(a: int, *xs: {t}) -> int:\n    return a + len(xs)\n", [], f"m.f(1), m.f(1, {v}, {v}), m.f(1, *[{v}])")


def star_value(t: str, v: str) -> tuple[str, list[str], str]:
    return f"def f(*xs: {t}) -> int:\n    return len(xs)\n", [], f"[m.f][0]({v}, {v}), [m.f][0]()"


def star_through(t: str, v: str) -> tuple[str, list[str], str]:
    return f"def f(*xs: {t}) -> {t}:\n    return xs[0]\n", [f"m.f({v}, {v})"], ""


def keyword_only(t: str, v: str) -> tuple[str, list[str], str]:
    return f"def f(a: int, *, x: {t}) -> {t}:\n    return x\n", [f"m.f(1, x={v})", f"[m.f][0](1, x={v})"], ""


CLASS = """class K:
    def __init__(self, v: {t}) -> None:
        self.v = v

    def get(self) -> {t}:
        return self.v

    def put(self, x: {t}) -> {t}:
        return x

    def star(self, *xs: {t}) -> int:
        return len(xs)

    @property
    def p(self) -> {t}:
        return self.v

    @staticmethod
    def s(x: {t}) -> {t}:
        return x

    @classmethod
    def c(cls, x: {t}) -> {t}:
        return x
"""


def method(t: str, v: str) -> tuple[str, list[str], str]:
    k = f"m.K({v})"
    return CLASS.format(t=t), [f"{k}.get()", f"{k}.p", f"{k}.v", f"m.K.s({v})", f"m.K.c({v})"], f"{k}.star({v}, {v})"


def method_value(t: str, v: str) -> tuple[str, list[str], str]:
    k = f"[m.K({v})][0]"
    return CLASS.format(t=t), [f"{k}.get()", f"{k}.put({v})"], f"{k}.star({v}, {v})"


def attribute(t: str, v: str) -> tuple[str, list[str], str]:
    return CLASS.format(t=t), [f"[m.K({v})][0].p", f"[m.K({v})][0].v"], ""


def assigned(t: str, v: str) -> tuple[str, list[str], str]:
    return CLASS.format(t=t), [f"[(setattr(k, 'v', {v}), k.v)[1] for k in [m.K({v})]][0]"], ""


def generator(t: str, v: str) -> tuple[str, list[str], str]:
    listed = "len(list(m.f()))" if t.startswith(("Callable", "Iterator")) else "list(m.f())"
    return f"def f() -> Iterator[{t}]:\n    yield {v}\n", [], listed


def variable(t: str, v: str) -> tuple[str, list[str], str]:
    return f"V: {t} = {v}\n", ["m.V"], ""


# A standard module's functions of an Iterable parameter, by name and as values, given what CPython
# takes there, and what it refuses
ITERABLE = ["math.fsum", "statistics.fmean"]
GIVEN = ["[1.0, 2.0]", "[3, 1]", "[1, 2.5, True]", "(1, 2.5)", "{1: 2}", "{4}", "frozenset({4})", "range(4)", "(x for x in [1, 2])",
         "iter([2.5])", "[True]", "map(int, ['3'])", "{1: 2}.values()", "[2, 1][:1]", "b'ab'", "bytearray(b'a')", "['a']", "'ab'", "3", "None"]


def iterable(function: str, given: str) -> tuple[str, list[str], str]:
    return "", [], f"tried(lambda: {function}({given})), tried(lambda: [{function}][0]({given})), list(map({function}, [[1], [2, 3.5]]))"


FORMS: list[Form] = [give, take, through, through_value, default, star, star_value, star_through, keyword_only,
                     method, method_value, attribute, assigned, generator, variable]

# A refusal: what a program that dynamic code cannot run yet says
REFUSED = re.compile(r"does not run on the C\+\+ path yet|read by dynamic code is not supported yet|TypeError: (field .*: )?expected ")


def in_dynamic(text: str) -> str:
    """The typed module's names, as the dynamic one reads them."""
    text = re.sub(r"(?<![\w.\"])(C|P|N|gen|inc)(?=[(,)\]])", r"m.\1", text)
    return re.sub(r"(?<![\w.\"])E\.", "m.E.", text)


def run(cmd: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, check=False, timeout=600,
                          env={**os.environ, "PYTHONHASHSEED": "0", "SNAKEHEAD_HASH_SEED": "0"})


def judge(what: str, r: subprocess.CompletedProcess[str], want: str) -> str:
    if r.returncode == 0 and r.stdout == want:
        return ""
    if r.returncode != 0 and REFUSED.search(r.stderr) and want.startswith(r.stdout):
        return ""
    return f"{what}: exit status {r.returncode}\n{r.stdout[-400:]}{r.stderr[-600:]}CPython: {want[-400:]}"


def check(args: argparse.Namespace, work: Path, form: Form, t: str, v: str) -> tuple[str, str]:
    """(ok, refused or FAIL, the details)"""
    body, values, plain = form(t, v)
    d = work / (f"iterable_{t}_{GIVEN.index(v)}" if form is iterable else f"{form.__name__}_{TYPES.index((t, v))}")
    d.mkdir()
    (d / "m.py").write_text(MODULE + body, encoding="utf-8")
    shown = {"Callable": "{}(4)", "Iterator": "list({})"}.get(t.split("[")[0], "[{}][0]")
    lines = [f"    print({shown.format(in_dynamic(x))})" for x in values] + ([f"    print({in_dynamic(plain)})"] if plain else [])
    head = "import math\nimport statistics\n\n\ndef tried(f):\n    try:\n        return f()\n    except TypeError:\n        return 'TypeError'\n" if form is iterable else "import m\n"
    (d / "a.py").write_text("# snakehead: mode=python\n" + head + "\n\ndef main():\n" + "\n".join(lines) + "\n\n\nmain()\n", encoding="utf-8")
    want = run([sys.executable, "-B", "a.py"], d)
    if want.returncode != 0:
        return "FAIL", "CPython: " + want.stderr[-500:]
    r = run([str(args.snakehead), "check", "a.py"], d)
    if r.returncode != 0:
        return ("refused", "") if re.search(r"^\S+\.py:\d+:\d+: error: ", r.stderr, re.MULTILINE) else ("FAIL", "check: " + r.stderr[-600:])
    problems = []
    if args.shvm:
        r = run([str(args.snakehead), "build", "--vm", "a.py", "-o", "a.shbc"], d)
        problems.append(judge("the VM", run([str(args.shvm), "a.shbc"], d), want.stdout) if r.returncode == 0 else "vm: " + r.stderr[-600:])
    r = run([str(args.snakehead), "build", "a.py", "--cc", args.cc, "-j", "1"], d)
    if r.returncode == 0:
        problems.append(judge("C++", run([str(d / r.stdout.strip().splitlines()[-1])], d), want.stdout))
    elif "does not compile to C++ yet" not in r.stderr:
        problems.append("build: " + r.stderr[-1500:])
    shutil.rmtree(d, ignore_errors=True)   # (a build directory holds a copy of the runtime)
    text = "\n".join(p for p in problems if p)
    return ("FAIL", text) if text else ("ok", "")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path, help="run each on the register VM too")
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("-k", help="only the forms whose name has this in it")
    ap.add_argument("--shard", type=shard.parse, default=shard.Shard(), metavar="K/N", help="run only the K-th of N parts (tests/shard.py)")
    ap.add_argument("--sample", action="store_true", help="run a fixed seventh of them")
    args = ap.parse_args()
    args.snakehead = args.snakehead.resolve()
    args.shvm = args.shvm.resolve() if args.shvm else None
    cases = [(form, t, v) for form in FORMS if not args.k or args.k in form.__name__ for t, v in TYPES]
    if args.sample:   # (7 has no factor of the number of types, so each type is met with other forms)
        assert len(TYPES) % 7 != 0
        cases = cases[::7]
    if not args.k or args.k in "iterable":
        cases += [(iterable, f, given) for f in ITERABLE for given in GIVEN]
    cases = args.shard.of(cases)
    counts = {"ok": 0, "refused": 0, "FAIL": 0}
    with tempfile.TemporaryDirectory(prefix="snakehead-signatures-") as tmp, concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        for (form, t, _), (status, text) in zip(cases, pool.map(lambda c: check(args, Path(tmp), *c), cases), strict=True):
            counts[status] += 1
            if status == "FAIL":
                print(f"FAIL {form.__name__} of {t}: {text}", flush=True)
    print(f"{len(cases)} signatures: {counts['ok']} run or stop with a message, {counts['refused']} refused by the checker, {counts['FAIL']} failed")
    return 1 if counts["FAIL"] else 0


if __name__ == "__main__":
    sys.exit(main())
