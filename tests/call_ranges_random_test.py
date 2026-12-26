# SPDX-License-Identifier: MIT
"""Random programs whose functions and methods take and give ints, against CPython: the parameters and results whose every
value is proven to be a small int are machine integers (Semantic.Field_ranges, docs/design/program-ranges.md). Overrides
over three classes, super(), defaults, keyword arguments, recursion, functions that are also values, generators, exceptions
between, arguments that leave 62 bits. Each is built with --assert-ranges, which asks each parameter and result about its
range where it runs, and without.

    python tests/call_ranges_random_test.py [--seed S] [--count N] [-j N] [--cc CC] [--release]
"""
from __future__ import annotations

import argparse
import os
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build" / "call_ranges_random"
SMALL = [0, 1, 2, 3, 5, 9, 31, 150, -1, -7]
LARGE = [255, 65535, 2**31, 2**53, 2**62 - 1, 2**62, 2**63 - 1, -(2**62), -(2**63), 2**70]


class Gen:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.lines: list[str] = []
        self.names: list[str] = []          # the ints in scope
        self.functions: dict[str, list[str]] = {}   # each function made so far: its parameters
        self.methods = {f"m{k}": ["a", "b", "c"][:r.randint(1, 3)] for k in range(4)}
        self.values = {f"f{k}" for k in range(8) if r.random() < 0.2}   # (used as values too)
        self.calls = 0                      # those that may still be written in this body: the time grows with them
        self.object = ""
        self.below = 0                      # the methods that may be called: those of a smaller number

    def put(self, ind: int, s: str) -> None:
        self.lines.append("    " * ind + s)

    def atom(self) -> str:
        k = self.r.random()
        if k < 0.6 and self.names:
            return self.r.choice(self.names)
        return str(self.r.choice(SMALL if k < 0.97 else LARGE))

    def arguments(self, params: list[str]) -> str:
        r = self.r
        given = [self.expr(1) for _ in params]
        if r.random() < 0.3:   # (by keyword, in another order; the last may be left out)
            by = [f"{p}={g}" for p, g in zip(params, given)]
            r.shuffle(by)
            return ", ".join(by)
        if len(params) > 1 and r.random() < 0.4:
            given.pop()
        return ", ".join(given)

    def call(self) -> str | None:
        r = self.r
        if self.calls == 0:
            return None
        self.calls -= 1
        if self.object and self.below and r.random() < 0.5:
            m = f"m{r.randrange(self.below)}"
            return f"{self.object}.{m}({self.arguments(self.methods[m])})"
        if not self.functions:
            return None
        f = r.choice(sorted(self.functions))
        return f"{f}({self.arguments(self.functions[f])})"

    def expr(self, depth: int) -> str:
        r = self.r
        k = r.randrange(14)
        if depth == 0 or k < 4:
            return self.atom()
        a, b = self.expr(depth - 1), self.expr(depth - 1)
        if k < 7:
            return f"({a} {r.choice('+-')} {b})"
        if k == 7:
            return f"({a} * {r.choice([2, 3, -1, b])})"
        if k == 8:
            return f"({a} {r.choice(['%', '&'])} {r.choice([7, 100, 65535])})"
        if k == 9:
            return f"{r.choice(['min', 'max'])}({a}, {b})"
        if k == 10:
            return f"({a} if {self.cond()} else {b})"
        if k == 11:
            return f"({a} // {r.choice([2, 7, -3, b])})"
        return self.call() or f"abs({a})"

    def cond(self) -> str:
        return f"{self.atom()} {self.r.choice(['<', '<=', '>', '>=', '==', '!='])} {self.atom()}"

    def body(self, ind: int, params: list[str], recurse: str | None, result: str) -> None:
        r = self.r
        self.names = list(params)
        self.calls = 2
        if recurse is not None:
            # (it ends: its first parameter counts down to a constant, by == as well)
            end = r.choice([f"{params[0]} == 0", f"{params[0]} == -1", f"0 == {params[0]}", f"{params[0]} <= 0", f"{params[0]} <= 0 or {params[0]} > 60", f"{params[0]} < 1"])
            self.put(ind, f"if {end}:")
            self.put(ind + 1, f"return {self.expr(1)}")
            more = "".join(", " + r.choice([p, f"{p} + 1", f"{p} % 9", self.atom()]) for p in params[1:])
            self.put(ind, f"x = {recurse}({params[0]} - 1{more}){r.choice(['', ' % 1009', ' & 255'])}")
            self.names.append("x")
        for _ in range(r.randint(0, 3)):
            k = r.randrange(6)
            if k == 0:
                self.put(ind, f"y = {self.expr(2)}")
                self.names.append("y")
            elif k == 1:
                self.put(ind, f"if {self.cond()}:")
                self.put(ind + 1, f"return {self.expr(2)}")
            elif k == 2:
                p = r.choice(params)
                self.put(ind, f"{p} {r.choice(['+=', '-=', '%='])} {r.choice([1, 2, 9])}")
            elif k == 3:
                self.put(ind, "try:")
                self.put(ind + 1, f"return {self.expr(2)}" if r.random() < 0.5 else f"z = {self.expr(2)}")
                self.put(ind, "except ZeroDivisionError:")
                self.put(ind + 1, r.choice([f"return {self.atom()}", "z = -1", "raise"]))
                if r.random() < 0.4:
                    self.put(ind, "finally:")
                    self.put(ind + 1, "COUNT[0] += 1")
            elif k == 4:
                self.put(ind, f"for i in range({r.randint(1, 4)}):")
                self.names.append("i")
                self.put(ind + 1, f"COUNT[0] += {self.expr(1)} % 11")
                self.names.remove("i")
            elif self.functions and r.random() < 0.7:
                # (what a test by != leaves, passed on as it is)
                p, f = r.choice(params), r.choice(sorted(self.functions))
                self.put(ind, f"if {p} != {r.choice([0, 0, 1, 3, -1])}:")
                self.put(ind + 1, f"COUNT[0] += {f}({', '.join([p, *('1' for _ in self.functions[f][1:])])}) % 11")
            else:
                self.put(ind, "COUNT[0] += 1")
        self.put(ind, f"return {self.expr(2)}{result}")

    def signature(self, params: list[str], defaults: list[int]) -> str:
        first = [f"{p}: int" for p in params[:-1]]
        return ", ".join([*first, f"{params[-1]}: int = {defaults[0]}" if len(params) > 1 else f"{params[-1]}: int"])

    def program(self) -> str:
        r = self.r
        self.put(0, "from __future__ import annotations")
        self.put(0, "from collections.abc import Callable, Iterator")
        self.put(0, "COUNT = [0]")
        results = ["", "", " % 1000", " & 65535"]
        for k in range(8):
            f = f"f{k}"
            params = ["a", "b", "c"][:r.randint(1, 3)]
            recurse = f if r.random() < 0.4 else None
            self.object = ""
            self.put(0, f"def {f}({self.signature(params, [r.choice(SMALL)])}) -> int:")
            self.body(1, params, recurse, r.choice(results))
            if recurse is None:   # (a recursive one is called from the top alone: the others would call it too often)
                self.functions[f] = params
        self.put(0, "def numbers(n: int, step: int = 1) -> Iterator[int]:")
        self.put(1, "for i in range(min(n, 5)):")
        self.names = ["n", "step", "i"]
        self.calls = 1
        self.put(2, f"yield {self.expr(1)}")
        kept = {m: r.choice(SMALL) for m in self.methods}
        above: list[str] = []
        for c, base in (("A", ""), ("B", "(A)"), ("C", "(B)"), ("D", "(A)")):
            self.put(0, f"class {c}{base}:")
            self.below = 0
            if c == "A":
                self.put(1, "def __init__(self, v: int, w: int = 4) -> None:")
                self.put(2, "self.v = v")
                self.put(2, "self.w = w % 100")
            elif r.random() < 0.5:
                self.put(1, "def __init__(self, v: int, w: int = 6) -> None:")
                self.put(2, f"super().__init__(v {r.choice('+-')} {r.choice([0, 1, 3])}, w=w)")
            else:
                self.put(1, "pass")
            for m, params in self.methods.items():
                if c != "A" and r.random() < 0.5:
                    self.below += 1
                    continue
                self.put(1, f"def {m}(self, {self.signature(params, [kept[m]])}) -> int:")
                self.object = "self"
                recurse = f"super().{m}" if c in "BC" and m in above and r.random() < 0.5 else f"self.{m}" if c == "A" and r.random() < 0.25 else None
                if recurse is not None and recurse.startswith("super"):
                    self.names = [*params, "self.v", "self.w"]
                    self.calls = 0
                    self.put(2, f"return {recurse}({', '.join(self.expr(1) for _ in params)}){r.choice(results)}")
                else:
                    self.body(2, params, recurse, r.choice(results))
                self.below += 1
            above = list(self.methods)
        self.put(0, "def apply(g: Callable[[int], int], n: int) -> int:")
        self.put(1, "return g(n)")
        self.put(0, "def show(what: str, v: int) -> None:")
        self.put(1, "print(what, v if abs(v) < 10**40 else v % 10**9)")
        self.put(0, "def main() -> None:")
        self.names = []
        self.calls = 0
        self.put(1, "objects = [A(3), B(9, w=1), C(-2), D(150)]")
        for _ in range(12):
            f = f"f{r.randrange(8)}"
            header = next(x for x in self.lines if x.startswith(f"def {f}("))
            params = re.findall(r"(\w+): int", header)
            # (a recursive one from above its end, which it alone comes to)
            args = [str(r.choice([0, 1, 4, 7, 12] if f in self.functions else [3, 4, 7, 12])), *(self.atom() for _ in params[1:])]
            self.put(1, "try:")
            self.put(2, f"show({f!r}, {f}({', '.join(args)}))")
            self.put(1, "except ZeroDivisionError as e:")
            self.put(2, "print(e)")
        for f in sorted(self.values):
            header = next(x for x in self.lines if x.startswith(f"def {f}("))
            if header.count(": int") == 1:
                self.put(1, "try:")
                self.put(2, f"show('value', apply({f}, {r.choice([1, 5, 2**70])}))")
                self.put(1, "except ZeroDivisionError as e:")
                self.put(2, "print(e)")
        self.put(1, "for o in objects:")
        for m, params in self.methods.items():
            self.put(2, "try:")
            self.put(3, f"show({m!r}, o.{m}({', '.join([str(r.choice([0, 2, 6])), *(self.atom() for _ in params[1:])])}))")
            self.put(2, "except ZeroDivisionError as e:")
            self.put(3, "print(e)")
        self.put(1, "try:")
        self.put(2, f"show('sum', sum(numbers({r.choice([2, 9])}, {self.atom()})))")
        self.put(1, "except ZeroDivisionError as e:")
        self.put(2, "print(e)")
        self.put(1, "print([o.v for o in objects], [o.w for o in objects], COUNT[0] % 1000003)")
        self.put(0, "main()")
        return "\n".join(self.lines) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20)
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--release", action="store_true")
    args = ap.parse_args()
    require_oracle("call_ranges_random_test")
    build = BUILD / f"{args.cc.split('=')[0]}{'-release' if args.release else ''}"
    build.mkdir(parents=True, exist_ok=True)
    ran: list[int] = []
    found = [0, 0, 0, 0]   # machine integers among the parameters and the results, and all of them

    def one(slot: int, seed: int) -> str | None:
        src = build / f"c{seed}.py"
        src.write_text(Gen(random.Random(seed)).program(), encoding="utf-8")
        try:
            want = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, timeout=20, check=False)
        except subprocess.TimeoutExpired:
            return None   # (too many calls: no program)
        if "RecursionError" in want.stderr:
            return None   # (a super() that comes back without end)
        if want.returncode != 0:
            return f"seed {seed}: CPython fails\n{want.stderr[-600:]}"
        for flags in (["--assert-ranges"], ["--release"] if args.release else []):
            out = build / f"out{slot}{''.join(flags)}"
            b = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "-o", str(out), "-j", "1", "--no-always-raises-warnings", *flags],
                               capture_output=True, text=True, check=False)
            if b.returncode != 0:
                return f"seed {seed} {flags}: not built\n{b.stderr[-1500:]}"
            r = subprocess.run([b.stdout.split()[-1]], capture_output=True, text=True, timeout=60, check=False)
            if r.stdout != want.stdout or r.returncode != want.returncode:
                pairs = zip(want.stdout.splitlines() + ["(end)"], r.stdout.splitlines() + ["(end)"])
                a, c = next(((x, y) for x, y in pairs if x != y), ("", ""))
                return f"seed {seed} {flags}: {src}\n    CPython   {a}\n    Snakehead {c}\n    {r.stderr[-600:]}"
        for header in out.rglob(f"c{seed}.hpp"):
            for ret, params in re.findall(r"^ *(?:virtual |SNK_SMALL )*(std::int64_t|Int|void) (?:[fm]\d|init_)\((.*)\)", header.read_text(encoding="utf-8"), re.M):
                if ret != "void":
                    found[1] += ret != "Int"
                    found[3] += 1
                found[0] += params.count("std::int64_t")
                found[2] += params.count(",") + 1
        src.unlink()
        ran.append(seed)
        return None

    slots: list[int] = list(range(args.jobs))

    def with_slot(seed: int) -> str | None:
        slot = slots.pop()   # (a build directory each: a build locks its own)
        try:
            return one(slot, seed)
        finally:
            slots.append(slot)

    failed = 0
    with ThreadPoolExecutor(args.jobs) as pool:
        for why in pool.map(with_slot, range(args.seed, args.seed + args.count)):
            if why is not None:
                failed += 1
                print("FAIL", why, flush=True)
    if not failed and args.count >= 10 and not (0 < found[0] < found[2] and 0 < found[1] < found[3]):
        failed = 1
        print("FAIL the programs have parameters or results of one kind only")
    print(f"{failed} failed" if failed else f"All equal: {len(ran)} programs of {args.count}, seeds from {args.seed}; "
          f"{found[0]} of {found[2]} parameters and {found[1]} of {found[3]} results are machine integers")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
