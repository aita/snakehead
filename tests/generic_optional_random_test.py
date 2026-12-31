# SPDX-License-Identifier: MIT
"""Random generic functions over `T | None`, against CPython.

    python tests/generic_optional_random_test.py [--seeds A:B] [--vm] [--stress] [--keep DIR]

Each function takes values of its type parameter and stores them where a `T | None` is: a local, a list, a dict, a tuple, a field, a
variable of a closure; it tests, narrows and reads them back, passes them to other generics, and takes them from next(), a generator and
`yield from`. The program calls each with T = int | None, C | None, int | str | None, C, int and str, so that T's own None and the None
of `T | None` meet. Compiled to C++; with --vm on the register VM too; with --stress
collecting at every safe point, freed cells poisoned (corpus_test.py --stress).

One thing is left out for C | None: a field that was given a T, read back as a T. In C++ that and a C are one type, and a None there is a
TypeError (SPEC.md 4.3 row 11), where CPython goes on.
"""

from __future__ import annotations

import argparse
import os
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = (
    ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
)

HEAD = """from collections.abc import Callable, Iterator


class C:
    def __init__(self, n: int) -> None:
        self.n = n


def same[T](x: T | None) -> T | None:
    return x


def opt[T](x: T) -> T | None:
    y: T | None = x
    return y


def nothing[T](like: T) -> T | None:
    return None


def back[T](x: T) -> T:
    return x


def first[T](xs: list[T], d: T | None) -> T | None:
    for x in xs:
        return x
    return d


def or_else[T](x: T | None, d: T) -> T:
    if x is None:
        return d
    return x


def one[T](x: T) -> Iterator[T]:
    yield x


def some[T](x: T, y: T | None) -> Iterator[T | None]:
    yield y
    yield from one(x)
    yield x


def late[T](xs: list[T | None]) -> Iterator[T | None]:
    last: T | None
    n = len(xs)
    last = None
    for x in xs:
        yield last
        last = x if n % 2 else None
    yield last


def shown[T](x: T | None, f: Callable[[T], str]) -> str:
    if x is None:
        return "-"
    return f(x)


def none_of[T](*xs: T | None) -> int:
    return sum(1 for x in xs if x is None)


class Box[T]:
    def __init__(self, v: T | None) -> None:
        self.v = v

    def put(self, x: T) -> bool:
        self.v = x
        return self.empty()

    def empty(self) -> bool:
        return self.v is None

    def get(self) -> T | None:
        return self.v

    def swap(self, x: T | None) -> T | None:
        old = self.v
        self.v = x
        return old

    def walk(self, xs: list[T | None]) -> Iterator[T | None]:
        for x in xs:
            yield x
            yield self.v

    def get_or(self, d: T) -> T:
        if self.v is not None:
            return self.v
        return d

    def kept(self, x: T) -> T:
        self.v = x
        return self.v


def of_int(x: int | None) -> str:
    return "none" if x is None else str(x)


def of_c(x: C | None) -> str:
    return "none" if x is None else f"C{x.n}"


def of_mixed(x: int | str | None) -> str:
    return "none" if x is None else str(x)


def of_one(x: C) -> str:
    return f"c{x.n}"


def of_number(x: int) -> str:
    return str(x)


def of_str(x: str) -> str:
    return x


"""

TAIL = """
ints: list[int | None] = [None, 5]
objs: list[C | None] = [None, C(1)]
mixed: list[int | str | None] = [None, "s", 3]
"""


class Body:
    """One function's statements. `known`: the optional locals that a type checker takes for a T here."""

    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.lines: list[str] = []
        self.known: set[str] = set()
        self.reads_field_back = False
        self.depth = 1

    def add(self, line: str) -> None:
        self.lines.append("    " * self.depth + line)

    def a_t(self) -> str:
        """An expression of type T"""
        r = self.r
        pool = ["a", "b", "t", "back(a)", "back(t)", f"or_else({self.an_opt()}, b)", "box.get_or(a)", *sorted(self.known)]
        if r.random() < 0.05:
            self.reads_field_back = True
            return "box.kept(a)"
        return r.choice(pool)

    def an_opt(self) -> str:
        """One of type T | None"""
        return self.r.choice(
            [*(["x", "y", "z"] * 2), "a", "t", "opt(a)", "opt(b)", "nothing(a)", "same(x)", "same(b)", "first([a, b], None)", "first([y, b], None)"
             , "xs[0]", "xs[-1]", 'd["k"]', 'd.get("no", None)', "pair[0]", "box.get()", "box.v", "held", "next(iter([a]), None)",
             "next(one(b), None)", "f_get()"]
        )

    def a_generator(self) -> str:
        """One that yields T | None"""
        return self.r.choice([f"some({self.a_t()}, {self.an_opt()})", "late(xs)", "late(xs[:1])", "box.walk(xs)", f"box.walk([{self.an_opt()}])"])

    def block(self, n: int) -> set[str]:
        """The statements of a block; the locals it assigns"""
        before = len(self.lines)
        self.depth += 1
        for _ in range(n):
            self.statement()
        self.depth -= 1
        text = "\n".join(self.lines[before:])
        return {v for v in "xyz" if re.search(rf"^\s*{v} = ", text, re.MULTILINE)}

    def statement(self) -> None:
        r = self.r
        v = r.choice("xyz")
        match r.randrange(22 if self.depth < 3 else 16):
            case 0 | 1:
                self.add(f"{v} = {(e := self.a_t())}")
                self.known.add(v)
            case 2 | 3:
                self.add(f"{v} = opt({self.a_t()})")
                self.known.discard(v)
            case 4:
                self.add(f"{v} = nothing(a)")
                self.known.discard(v)
            case 5:
                self.add(f"t = {self.a_t()}")
            case 6:
                self.add(f"out.append(shown({self.an_opt()}, show) + show({self.a_t()}))")
            case 7:
                e = self.an_opt()
                self.add(f"out.append(str(none_of({e}, {self.an_opt()}, {self.a_t()})))")
            case 8:
                self.add(f"xs.append({self.an_opt()})")
                self.add("out.append(str(None in xs) + str([e is None for e in xs]))")
            case 9:
                self.add(f"xs[{r.choice(['0', '-1'])}] = {self.an_opt()}")
            case 10:
                self.add(f'd["{r.choice(["k", "m"])}"] = {self.an_opt()}')
                self.add("out.append(str([e is None for e in d.values()]))")
            case 11:
                self.add(f"out.append(str(box.put({self.a_t()})) + str(box.empty()))")
            case 12:
                self.add(f"out.append(shown(box.swap({self.an_opt()}), show))")
            case 13:
                self.add(f"f_put({self.a_t()})")
                self.add("out.append(str(held is None) + str(f_none()))")
            case 14:
                self.add(f"pair = ({self.an_opt()}, len(out))")
                self.add("out.append(str(pair[0] is None))")
            case 15:
                self.add(f"out.append(str([shown(e, show) for e in {self.a_generator()}]))")
            case 16 | 17 | 18:
                v = r.choice(sorted({"x", "y", "z"} - self.known) or ["w"])
                if v == "w":
                    self.add("w = opt(a)")
                saved = set(self.known)
                self.add(f"if {v} is {'not ' if (yes := r.random() < 0.7) else ''}None:")
                if yes and v != "w":
                    self.known.add(v)
                if yes:
                    self.depth += 1
                    self.add(f"t = {v}")
                    self.depth -= 1
                assigned = self.block(r.randint(1, 3))
                if r.random() < 0.5:
                    self.known = set(saved)
                    self.add("else:")
                    if not yes and v != "w":
                        self.known.add(v)
                    assigned |= self.block(r.randint(1, 2))
                self.known = saved - assigned
            case 19:
                saved = set(self.known)
                self.known = set()
                self.add(f"for i{self.depth} in range(2):")
                self.known = saved - self.block(r.randint(1, 3))
                self.known = set()
            case 20:
                saved = set(self.known)
                self.add(f"match same({self.an_opt()}):")
                self.depth += 1
                self.add("case None:")
                assigned = self.block(1)
                self.known = saved - assigned
                self.add("case _:")
                assigned |= self.block(1)
                self.depth -= 1
                self.known = saved - assigned
            case _:
                self.add(f"{v} = {self.a_t()} if len(out) % 2 else None")
                self.known.discard(v)


def function(r: random.Random, k: int) -> tuple[list[str], bool]:
    body = Body(r)
    for line in [
        "out: list[str] = []",
        "t = b",
        "w: T | None = opt(b)",
        *(f"{v}: T | None = {r.choice(['None', 'opt(a)', 'opt(b)', 'a'])}" for v in "xyz"),
        "xs: list[T | None] = [a, None]",
        'd: dict[str, T | None] = {"k": b}',
        "pair: tuple[T | None, int] = (a, 0)",
        f"box: Box[T] = Box({r.choice(['a', 'None'])})",
        "held: T | None = None",
        "",
        "def f_put(v: T) -> None:",
        "    nonlocal held",
        "    held = v",
        "",
        "def f_none() -> bool:",
        "    return held is None",
        "",
        "def f_get() -> T | None:",
        "    return held",
        "",
    ]:
        body.lines.append("    " + line if line else "")
    for _ in range(r.randint(8, 14)):
        body.statement()
    body.add('out.append(shown(x, show) + shown(y, show) + shown(z, show) + show(t) + shown(held, show) + shown(w, show) + shown(box.get(), show) + shown(xs[-1], show))')
    body.add('return " ".join(out)')
    return [f"def f{k}[T](a: T, b: T, show: Callable[[T], str]) -> str:", *body.lines, "", ""], body.reads_field_back


def program(seed: int) -> str:
    r = random.Random(seed)
    out: list[str] = []
    calls: list[str] = []
    for k in range(6):
        lines, back = function(r, k)
        out += lines
        calls += ["for i in range(2):", f"    print({k}, f{k}(ints[i], ints[1 - i], of_int), f{k}(ints[i], ints[i], of_int))"]
        if not back:
            calls += [f"    print({k}, f{k}(objs[i], objs[1 - i], of_c), f{k}(objs[i], objs[i], of_c))"]
        calls += [
            f"    print({k}, f{k}(mixed[i], mixed[i + 1], of_mixed), f{k}(mixed[2 - i], mixed[0], of_mixed))",
            f'print({k}, f{k}(C(1), C(2), of_one), f{k}(7, 8, of_number), f{k}("p", "", of_str))',
        ]
    return HEAD + "\n".join(out) + TAIL + "\n".join(calls) + "\n"


def check(seed: int, where: Path, vm: bool, env: dict[str, str]) -> tuple[str, str]:
    """(same, skipped or FAIL, why)"""
    source = where / f"optional{seed}.py"
    source.write_text(program(seed), encoding="utf-8")
    want = subprocess.run(
        [sys.executable, str(source)], check=False, capture_output=True, text=True
    )
    if want.returncode != 0:
        return "FAIL", "CPython: " + want.stderr[-300:]
    commands = [["run", "--native", str(source), "--build-dir", str(where / f"out{seed}")]]
    if vm:
        commands.append(["run", str(source), "--build-dir", str(where / f"vm{seed}")])
    for command in commands:
        got = subprocess.run(
            [str(SNAKEHEAD), *command], check=False, capture_output=True, text=True, timeout=600, env=env
        )
        refused = re.search(r"optional\d+\.py:\d+:\d+: error: (.*)", got.stderr)
        if refused and not got.stdout:
            return "skipped", refused[0]
        if got.stdout != want.stdout or got.returncode != 0:
            pairs = zip(want.stdout.splitlines(), got.stdout.splitlines(), strict=False)
            first = next(
                (f"want {a}\n  got  {b}" for a, b in pairs if a != b), got.stderr[-900:]
            )
            return "FAIL", f"{" ".join(command[:2]) if command[1] == "--native" else "run"}: {first}"
    return "same", ""


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--seeds", default="0:20")
    parser.add_argument("--vm", action="store_true", help="on the register VM too")
    parser.add_argument("--stress", action="store_true", help="collect at every safe point")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    env = dict(os.environ)
    if args.stress:
        flags = "-DSNAKEHEAD_GC_STRESS -ftrivial-auto-var-init=pattern -DSNAKEHEAD_GC_POISON=1"
        env |= {"SNAKEHEAD_SHADOW_STACK": "check", "SNAKEHEAD_NO_CACHE": "1", "SNAKEHEAD_CLANG_FLAGS": f"{env.get('SNAKEHEAD_CLANG_FLAGS', '')} {flags}".strip()}
    a, b = map(int, args.seeds.split(":"))
    with tempfile.TemporaryDirectory() as tmp:
        where = args.keep or Path(tmp)
        where.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            results = list(pool.map(lambda s: check(s, where.resolve(), args.vm, env), range(a, b)))
    counts = {k: sum(1 for how, _ in results if how == k) for k in ("same", "skipped", "FAIL")}
    for seed, (how, why) in zip(range(a, b), results, strict=True):
        if how != "same":
            print(f"{how} {seed}: {why}")
    print(", ".join(f"{n} {k}" for k, n in counts.items()))
    # (most must run, or the test tests nothing)
    return 1 if counts["FAIL"] or counts["same"] < (b - a) * 0.8 else 0


if __name__ == "__main__":
    sys.exit(main())
