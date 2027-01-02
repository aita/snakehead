# SPDX-License-Identifier: MIT
"""Random functions on ints, against CPython: the range rules (docs/design/integers.md section 2)
and the machine arithmetic they choose.

    python tests/ranges_random_test.py [--seed S] [--count N] [--functions F] [-j J] [--cc clang|gcc] [--release] [--no-assert]

Each program has F functions of nested loops, tests that narrow (comparisons, chains, `and`, `or`),
constants near 2**31, 2**62, 2**63, masks, shifts, // and %, min, max, abs and len, called with values
near the same limits. It is built with -X assert-ranges (a wrong proof is a fatal error naming its
line) and without, and what it prints must be CPython's. SNAKEHEAD_TYPED_LOOPS=all has every loop written a second time for ints
within a bound that can be (compiler/ocaml/src/opt/bounds.ml). A program that differs is kept in
build/ranges_random, with the first function that differs.
"""
from __future__ import annotations

import argparse
import os
import random
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build" / "ranges_random"
CONSTANTS = [0, 1, 2, 3, 5, 7, 8, 10, 63, 64, 100, 255, 256, 1000, 65535, 2**31 - 1, 2**31, 2**32 - 1, 2**32, 2**53, 2**61, 2**62 - 1, 2**62,
             2**62 + 1, 2**63 - 1, 2**63, 2**64 - 1, 2**64, 2**70]
ARGS = [0, 1, -1, 2, 5, -7, 63, 100, 2**24, 2**24 + 1, -(2**30) - 1, 2**30, 2**31, 2**47, 2**47 + 1, -(2**47), 2**58, 2**61, -(2**61) - 1, -(2**31) - 1, 2**62 - 1, 2**62, -(2**62), -(2**62) - 1, 2**63 - 1, 2**63, -(2**63), -(2**63) - 1, 2**64, 10**30]


class Gen:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.lines: list[str] = []
        self.locals: list[str] = []
        self.counters: list[str] = []
        self.loops = 0

    def const(self) -> str:
        c = self.r.choice(CONSTANTS) if self.r.random() < 0.5 else self.r.randint(0, 20)
        if self.r.random() < 0.3:
            c += self.r.choice([-1, 1])
        return str(c) if c >= 0 and self.r.random() < 0.75 else f"(-{abs(c)})"

    def name(self) -> str:
        return self.r.choice(self.locals + self.counters)

    def expr(self, depth: int) -> str:
        r = self.r
        if depth == 0 or r.random() < 0.2:
            return self.name() if r.random() < 0.7 else self.const()
        a = self.expr(depth - 1)
        k = r.randrange(20)
        if k < 5:
            return f"({a} {r.choice('+-')} {self.expr(depth - 1)})"
        if k < 8:
            return f"({a} * {self.expr(depth - 1)})"
        if k == 8:
            return f"({a} // {self.const() if r.random() < 0.7 else self.expr(depth - 1)})"
        if k in (9, 10):
            return f"({a} % {self.const() if r.random() < 0.8 else self.expr(depth - 1)})"
        if k == 11:
            return f"({a} & {self.const()})"
        if k == 12:
            return f"({a} {r.choice('&|^')} {self.expr(depth - 1)})"
        if k == 13:
            return f"({a} >> {r.randint(0, 70)})"
        if k == 14:
            return f"({a} << {r.randint(0, 40)})"
        if k == 15:
            return f"({r.choice(['min', 'max'])}({a}, {self.expr(depth - 1)}))"
        if k == 16:
            return f"abs({a})"
        if k == 17:
            return f"(-{a})" if not a.startswith("-") else f"(~{a})"
        if k == 18:
            return f"({a} if {self.cond(1)} else {self.expr(depth - 1)})"
        return f"({a} >> ({self.name()} & {r.choice([3, 31, 63])}))"

    def cond(self, depth: int) -> str:
        r = self.r
        k = r.randrange(8)
        ops = ["<", "<=", ">", ">=", "==", "!="]
        if depth > 0 and k == 0:
            return f"({self.cond(depth - 1)} {r.choice(['and', 'or'])} {self.cond(depth - 1)})"
        if depth > 0 and k == 1:
            return f"(not {self.cond(depth - 1)})"
        if k in (2, 3):
            return f"{self.const()} {r.choice(['<', '<='])} {self.name()} {r.choice(['<', '<='])} {self.const()}"
        return f"{self.name()} {r.choice(ops)} {self.const() if r.random() < 0.7 else self.expr(1)}"

    def put(self, ind: int, s: str) -> None:
        self.lines.append("    " * ind + s)

    def block(self, ind: int, depth: int, in_loop: bool) -> None:
        r = self.r
        for _ in range(r.randint(1, 4)):
            k = r.randrange(14)
            v = r.choice(self.locals)
            if k < 5 or depth == 0:
                self.put(ind, f"{v} = {self.expr(r.randint(1, 3))}")
            elif k < 7:
                op = r.choice(["+", "-", "*", "//", "%", "&", "|", "^", ">>"])
                x = self.const() if op in ("//", "%", "*") else str(r.randint(0, 66)) if op == ">>" else self.expr(1)
                self.put(ind, f"{v} {op}= {x}")
            elif k < 10:
                self.put(ind, f"if {self.cond(1)}:")
                self.block(ind + 1, depth - 1, in_loop)
                if r.random() < 0.5:
                    self.put(ind, "else:")
                    self.block(ind + 1, depth - 1, in_loop)
            elif k == 10 and in_loop:
                self.put(ind, f"if {self.cond(0)}:")
                self.put(ind + 1, r.choice(["break", "continue"]))
            elif k == 11 and in_loop:
                self.put(ind, f"if {self.cond(0)}:")
                self.put(ind + 1, f"return {self.name()}")
            elif self.loops < 4:
                self.loops += 1
                self.loop(ind, depth)
            else:
                self.put(ind, f"{v} = {self.name()} + {self.const()}")

    def loop(self, ind: int, depth: int) -> None:
        r = self.r
        n = f"i{self.loops}"
        kind = r.randrange(6)
        if kind == 5:   # a while whose condition changes what it reads
            self.put(ind, f"{n} = 1")
            self.put(ind, f"l{n} = [0, 3, {self.const()}, 5, 1, 2, 4]")
            self.put(ind, f"while l{n}.pop() != 0:")
            self.counters.append(n)
            self.block(ind + 1, depth - 1, True)
            self.put(ind + 1, f"{n} += len(l{n})")
            self.counters.pop()
            self.put(ind, f"{self.r.choice(self.locals)} += len(l{n})")
            return
        if kind == 4:   # a while with a counter of its own, which the body may read
            self.put(ind, f"{n} = {r.choice(['0', '20', '-3', str(2**62 - 5), str(2**63 - 4)])}")
            self.put(ind, f"w{n} = 0")
            down = r.random() < 0.5
            self.put(ind, f"while w{n} < 9 and {n} {'>' if down else '<'} {self.const()}:")
            self.put(ind + 1, f"w{n} += 1")
            self.counters.append(n)
            self.block(ind + 1, depth - 1, False)
            self.put(ind + 1, f"{n} {'-' if down else '+'}= {r.choice([1, 2, 3, 2**61])}")
            self.counters.pop()
            return
        base = r.choice([0, 0, 0, 1, -5, 2**31 - 3, 2**62 - 4, 2**63 - 5, -(2**62) - 3, -(2**63) - 2])
        span = r.randint(0, 8)
        step = r.choice([1, 1, 1, 2, 3])
        text = f"range({base}, {base + span * step}, {step})" if kind < 3 else f"range({base + span * step}, {base}, {-step})"
        if kind == 2 and step == 1:
            text = f"reversed(range({base}, {base + span}))"
        elif base == 0 and step == 1 and r.random() < 0.4:
            text = f"range({self.name()} % 9)"
        self.put(ind, f"for {n} in {text}:")
        self.counters.append(n)
        self.block(ind + 1, depth - 1, True)
        for v in self.locals:   # (no value may grow without end)
            self.put(ind + 1, f"if abs({v}) > 10**60:")
            self.put(ind + 2, f"{v} %= 1000003")
        self.counters.pop()

    def function(self, k: int) -> str:
        self.lines = []
        self.locals = ["a", "b"]
        self.loops = 0
        self.put(0, f"def f{k}(a: int, b: int) -> int:")
        for n in ("x", "y"):
            self.put(1, f"{n} = {self.expr(1)}")
            self.locals.append(n)
        for _ in range(self.r.randint(1, 3)):
            self.block(1, 3, False)
        self.put(1, f"return {self.expr(2)}")
        return "\n".join(self.lines)


def program(seed: int, functions: int) -> str:
    r = random.Random(seed)
    g = Gen(r)
    parts = [g.function(k) for k in range(functions)]
    calls = []
    for k in range(functions):
        calls.append(f"    if k == {k}:\n        return f{k}(a, b)")
    args = r.sample(ARGS, 7)
    return "\n\n\n".join(parts) + "\n\n\ndef call(k: int, a: int, b: int) -> int:\n" + "\n".join(calls) + f'''
    return 0


def main() -> None:
    args = {args}
    for k in range({functions}):
        for a in args:
            for b in args:
                try:
                    print(k, a, b, call(k, a, b))
                except (ZeroDivisionError, ValueError, OverflowError) as e:
                    print(k, a, b, type(e).__name__, e)


main()
'''


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20)
    ap.add_argument("--functions", type=int, default=25)
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--no-assert", action="store_true", help="only the build without --assert-ranges")
    args = ap.parse_args()
    require_oracle("ranges_random_test")
    os.environ["SNAKEHEAD_TYPED_LOOPS"] = "all"
    build = BUILD / f"{args.cc.split('=')[0]}{'-release' if args.release else ''}"
    build.mkdir(parents=True, exist_ok=True)

    def one(job: tuple[int, int]) -> str | None:
        slot, seed = job
        src = build / f"r{seed}.py"
        src.write_text(program(seed, args.functions), encoding="utf-8")
        try:
            want = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, timeout=60, check=False)
        except subprocess.TimeoutExpired:
            src.unlink()
            return None
        for flags in ([] if args.no_assert else [["-X", "assert-ranges"]]) + [["--release"] if args.release else []]:
            out = build / f"out{slot}{''.join(flags)}"
            b = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "--build-dir", str(out), "-j", "1", '--config=lints.always-raises="off"', *flags],
                               capture_output=True, text=True, check=False)
            if b.returncode != 0:
                return f"seed {seed} {flags}: not built\n{b.stderr[-1500:]}"
            try:
                r = subprocess.run([b.stdout.split()[-1]], capture_output=True, text=True, timeout=60, check=False)
            except subprocess.TimeoutExpired:
                return f"seed {seed} {flags}: timed out"
            if r.stdout != want.stdout or r.returncode != want.returncode:
                pairs = zip(want.stdout.splitlines() + ["(end)"], r.stdout.splitlines() + ["(end)"])
                a, c = next(((x, y) for x, y in pairs if x != y), ("", ""))
                return f"seed {seed} {flags}: {src}\n    CPython   {a}\n    Snakehead {c}\n    {r.stderr[-600:]}"
        src.unlink()
        return None

    seeds = range(args.seed, args.seed + args.count)
    failed = 0
    slots: list[int] = list(range(args.jobs))

    def with_slot(seed: int) -> str | None:
        slot = slots.pop()   # (a build directory each: a build locks its own)
        try:
            return one((slot, seed))
        finally:
            slots.append(slot)

    with ThreadPoolExecutor(args.jobs) as pool:
        for why in pool.map(with_slot, seeds):
            if why is not None:
                failed += 1
                print("FAIL", why, flush=True)
    print(f"{failed} failed" if failed else f"All equal: {args.count} programs of {args.functions} functions, seeds from {args.seed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
