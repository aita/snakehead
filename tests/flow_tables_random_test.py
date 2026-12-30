# SPDX-License-Identifier: MIT
"""Random programs without hints against CPython, for what the flow of types tells of calls out of tables and of names that are
used again for something else (docs/design/flow-types.md, 5).

    python tests/flow_tables_random_test.py [--snakehead PATH] [--shvm PATH] [--seed N] [--count N] [-j N] [--print SEED]

Two shapes. A table of functions with arguments of random types and numbers, called through `*args` (straight, by a closure, handed
on, of a slice), in some programs stored into, given to a function that stores into it, or with entries that fit no call. And
functions whose bodies assign one name values of many types, in random loops, branches, `continue`, `break`, `return` and `try`, where each
read gives the name to a function of its own. A type that is told too narrow is a TypeError or another text here: CPython's
output is the judge. The programs run on the VM, all functions of a seed in one.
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

import flow_random_test as flow

ROOT = Path(__file__).resolve().parent.parent

HEAD = '''# snakehead: dynamic
class A:
    def __init__(self, v):
        self.v = v

    def __repr__(self):
        return f"{type(self).__name__}({self.v!r})"


class B(A):
    pass


def fails(f, *args):
    try:
        return f(*args)
    except (TypeError, ValueError, IndexError) as e:
        return type(e).__name__


'''
VALUES = ["1", "7", "2.5", "-0.5", "'ab'", "''", "None", "True", "[1, 2]", "['a']", "(1, 'x')", "A(3)", "B('b')", "A", "B", "{'k': 1}", "b'q'", "10 ** 30"]


class Maker:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.takers: list[str] = []
        self.budget = 0

    # -- names used again
    def read(self, value: str) -> str:
        """A read of its own: the function it goes to is given nothing else, so its parameter has the read's type."""
        n = len(self.takers)
        self.takers.append(f"def take{n}(v):\n    w = v\n    return repr(w)\n\n\n")
        return f"take{n}({value})"

    def block(self, depth: int, loop: bool, names: list[str]) -> list[str]:
        r = self.r
        out: list[str] = []
        for _ in range(r.randint(1, 4)):
            self.budget -= 1
            x = r.choice(names)
            kind = r.random()
            if kind < 0.35 or self.budget < 0:
                out.append(f"{x} = {r.choice([*VALUES, x, f'[{x}]', f'str({x})', r.choice(names)])}")
            elif kind < 0.62:
                out.append(f"out.append({self.read(x)})")
            elif depth > 3:
                out.append("i += 1")
            elif kind < 0.74:
                out += [f"if (i + {r.randint(0, 3)}) % {r.randint(2, 3)} == 0:", *self.inside(depth, loop, names)]
                if r.random() < 0.5:
                    out += ["else:", *self.inside(depth, loop, names)]
            elif kind < 0.82:
                out += [f"for j{depth} in range({r.randint(0, 3)}):", "    i += 1", *self.inside(depth, True, names)]
                if r.random() < 0.2:
                    # (without a `continue` or a `break` of the loop around: such a one is compiled wrong, whatever the types)
                    out += ["else:", *self.inside(depth, False, names)]
            elif kind < 0.88:
                out += [f"n{depth} = 0", f"while n{depth} < {r.randint(1, 3)}:", f"    n{depth} += 1", "    i += 1", *self.inside(depth, True, names)]
            elif kind < 0.94:
                out += ["try:", *self.inside(depth, loop, names), f"    if i % 2 == {r.randint(0, 1)}:", "        raise ValueError(i)", *self.inside(depth, loop, names),
                        "except ValueError:", *self.inside(depth, loop, names)]
                if r.random() < 0.3:
                    out += ["finally:", "    i += 1", f"    out.append({self.read(x)})"]
            elif loop:
                out += [f"if i % {r.randint(2, 4)} == 0:", f"    {r.choice(['continue', 'break'])}"]
            else:
                out += [f"if i == {r.randint(3, 9)}:", "    return out"]
        return out

    def inside(self, depth: int, loop: bool, names: list[str]) -> list[str]:
        return ["    " + line for line in self.block(depth + 1, loop, names)]

    def reuse(self, n: int) -> str:
        self.budget = 22
        names = ["x", "y"]
        body = ["out = []", f"x = {self.r.choice(VALUES)}", f"y = {self.r.choice(VALUES)}", *self.block(0, False, names), *(f"out.append({self.read(x)})" for x in names)]
        if self.r.random() < 0.15:   # (and one that a function inside reads)
            body.append(f"out.append((lambda: {self.read('x')})())")
        body.append("return out")
        return f"def reuse{n}(i):\n" + "".join(f"    {line}\n" for line in body) + "\n\n"

    # -- tables
    def table(self, n: int) -> str:
        r = self.r
        text = ""
        sizes = [r.randint(0, 3) for _ in range(r.randint(2, 6))]
        for i, k in enumerate(sizes):
            ps = [f"p{j}" for j in range(k)]
            some = [p + (f"={r.choice(VALUES)}" if r.random() < 0.3 and j == k - 1 else "") for j, p in enumerate(ps)]
            text += f"def f{n}_{i}({', '.join(['loops', *some, *(['*more'] if r.random() < 0.2 else [])])}):\n    return loops, " + "".join(self.read(p) + ", " for p in ps) + "\n\n\n"

        def entry() -> str:
            i = r.randrange(len(sizes))
            k = sizes[i] if r.random() < 0.85 else r.randint(0, 4)
            return "(" + ", ".join([f"f{n}_{i}", *(r.choice(VALUES) for _ in range(k))]) + ",)"

        entries = [(j, entry()) for j in range(r.randint(2, 9) if r.random() < 0.9 else 20)]
        at = r.randrange(len(entries))
        first, rest = (", ".join(f"{j}: {e}" for j, e in part) for part in (entries[:at], entries[at:]))
        pairs = ", ".join(f"({j}, {e})" for j, e in entries)
        text += r.choice([
            f"T{n} = {{{first}, {rest}}}\n" if first else f"T{n} = {{{rest}}}\n",
            f"T{n} = {{{first}}}\nT{n}.update({{{rest}}})\n",
            f"P{n} = {{{first}}}\nT{n} = {{**P{n}, **{{{rest}}}}}\n",
            f"P{n} = {{{first}}}\nT{n} = P{n} | {{{rest}}}\n",
            f"T{n} = dict([{pairs}])\n",
            f"T{n} = dict({{{first}}})\nfor k, e in [{pairs}]:\n    T{n}[k] = e\n",
            f"T{n} = {{}}\n\n\ndef register{n}(k, *entry):\n    T{n}[k] = entry\n    return entry[0].__name__\n\n\n" + "".join(f"print(register{n}({j}, *{e}))\n" for j, e in entries),
        ]) + "\n\n"
        ways = ["return func(1, *args)", "def task(loops):\n        return func(loops, *args)\n\n    return task(2)", f"return again{n}(func, *args)",
                "return func(*(1, *args))", "return func(1, *args[:1])", "if len(args) == 2:\n        args = (args[1], args[0])\n    return func(3, *args)",
                "if name == 1:\n        func = again%d\n    return func(name, *args)" % n]
        text += f"def again{n}(func, *args, **kw):\n    return fails(func, 0, *args)\n\n\n"
        text += f"def run{n}(name, func, *args):\n    {r.choice(ways)}\n\n\n"
        change = r.random()
        text += f"def change{n}(t):\n    t[1] = {entry()}\n    t.update({{77: {entry()}}})\n\n\n" if change < 0.2 else ""
        text += f"def main{n}():\n    out = []\n    args = [{r.choice(VALUES)}]\n    out.append(repr(args[0]))\n"
        text += f"    for k in sorted(T{n}):\n        args = T{n}[k]\n        out.append(fails(run{n}, k, *args))\n"
        text += f"        out.append(fails(*T{n}[k]))\n" if r.random() < 0.3 else ""
        text += "    return out\n\n\n"
        text += f"print(main{n}())\n"
        if change < 0.2:
            text += f"change{n}(T{n})\nprint(main{n}())\n"
        elif change < 0.35:
            text += f"T{n}[0] = {entry()}\nprint(main{n}())\n"
        return text + "\n\n"

    def program(self) -> str:
        parts = [self.table(n) for n in range(3)] + [self.reuse(n) + f"for start in range(4):\n    print(reuse{n}(start))\n\n\n" for n in range(14)]
        return HEAD + "".join(self.takers) + "".join(parts)


def one(a: argparse.Namespace, seed: int) -> str:
    """What is wrong with the seed's program; empty if nothing is."""
    with tempfile.TemporaryDirectory() as d:
        at = Path(d)
        (at / "p.py").write_text(Maker(random.Random(seed)).program(), encoding="utf-8")
        code, expected, err = flow.run([sys.executable, "p.py"], at)
        if code != 0:
            return f"seed {seed}: CPython fails: {err.strip().splitlines()[-1]}"
        code, _, err = flow.run([str(a.snakehead), "build", "p.py", "--kind=bytecode", "-o", "out"], at)
        image = next(iter(at.rglob("*.shbc")), None)
        if code != 0 or image is None:
            return f"seed {seed}: does not build: {next((x for x in err.splitlines() if 'error' in x), err[-300:])}"
        code, got, err = flow.run([str(a.shvm), str(image)], at)
        if got != expected:
            pair = next(((x, y) for x, y in zip(expected.splitlines(), got.splitlines()) if x != y), ("", err.strip()[-300:]))
            return f"seed {seed}: CPython prints {pair[0][:300]}, not {pair[1][:300]}"
    return ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build/default/compiler/ocaml/src/cli/main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=40)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--print", type=int, metavar="SEED", help="only print a seed's program")
    a = ap.parse_args()
    if a.print is not None:
        print(Maker(random.Random(a.print)).program())
        return 0
    a.snakehead = a.snakehead.resolve()
    if a.shvm is None:
        a.shvm = ROOT / "build" / "vm" / "shvm"
        subprocess.run([sys.executable, str(ROOT / "runtime/vm/build.py")], check=True, stdout=subprocess.DEVNULL)
    a.shvm = a.shvm.resolve()
    with ThreadPoolExecutor(a.j) as pool:
        wrong = [w for w in pool.map(lambda s: one(a, s), range(a.seed, a.seed + a.count)) if w]
    for w in wrong:
        print("FAIL", w)
    print(f"{a.count} programs from seed {a.seed}: {len(wrong)} fail")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
