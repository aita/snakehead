# SPDX-License-Identifier: MIT
"""Random programs whose functions index lists that their callers gave them, or that a field of `self` holds, against CPython
(compiler/ocaml/src/semantic/entry_facts.ml, docs/design/program-ranges.md, "Lengths at a call").

    python tests/entry_facts_random_test.py [--seed S] [--count N] [-j J] [--classes N] [--cc clang|gcc]

An index that is proven has no test in the C++, so a wrong proof reads or writes outside a list. The methods here take items
away, put other lists under the fields, keep one list under two names, call each other and themselves, and catch IndexErrors.
Each program must print what CPython prints, which has an IndexError where such a read goes on. How many
of the indexes were proven is printed: where none is, nothing is tested."""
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

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
FIELDS = ("a", "b")


class Class:
    """One class: its methods' bodies are made from the numbers of `r`."""

    def __init__(self, r: random.Random, name: str, methods: int) -> None:
        self.r, self.name = r, name
        self.takes = [r.random() < 0.6 for _ in range(methods)]   # whether a method has a list parameter

    def index(self) -> str:
        r = self.r
        return r.choice(["i", "i", "i", "0", "1", "2", "3", "i + 1", "3 - i", "-1", "i - 1", "i % 3", "i & 3"])

    def lists(self, k: int) -> str:
        r = self.r
        return r.choice([f"self.{f}" for f in FIELDS] * 2 + (["xs"] * 4 if k >= 0 and self.takes[k] else []))

    def number(self, k: int) -> str:
        return f"{self.lists(k)}[{self.index()}]"

    def fresh(self, k: int) -> str:
        r = self.r
        n = r.randint(0, 6)
        return r.choice([str([r.randint(0, 9) for _ in range(n)]), f"[{r.randint(0, 9)}] * {n}", f"{self.lists(k)}[:]", f"{self.lists(k)}[:{r.randint(0, 5)}]",
                         f"{self.lists(k)} + [{r.randint(0, 9)}]", f"[x + 1 for x in {self.lists(k)}]"])

    def call(self, k: int) -> str:
        """A call of a method: of a later one, or of any with less left to do."""
        r = self.r
        j = r.randrange(len(self.takes))
        left = "left" if j > k else "left - 1"
        args = [r.choice(["i", "i", str(r.randint(0, 5)), "i + 1", "i - 1"]) if k >= 0 else str(r.randint(0, 4)), left if k >= 0 else str(r.randint(0, 3))]
        if self.takes[j]:
            args.append(self.lists(k) if r.random() < 0.7 else self.fresh(k))
        return f"self.m{j}({', '.join(args)})"

    def statement(self, k: int, depth: int) -> list[str]:
        r, xs = self.r, self.lists(k)
        kind = r.choice(["read", "read", "read", "write", "write", "call", "call", "call", "append", "pop", "fresh", "share", "if", "for", "try", "clear", "del"])
        if kind == "read":
            return [f"self.sum += {self.number(k)}"]
        if kind == "write":
            return [f"{xs}[{self.index()}] = {self.number(k)} + 1"]
        if kind == "call":
            return [f"self.sum += {self.call(k)}"]
        if kind == "append":
            return [f"if len({xs}) < 8:", f"    {xs}.append({r.randint(0, 9)})"]
        if kind == "pop" and r.random() < 0.5:
            return [f"if len({xs}) > {r.randint(0, 4)}:", f"    {xs}.pop()"]
        if kind == "clear" and r.random() < 0.3:
            return [f"{xs}.clear()"]
        if kind == "del" and r.random() < 0.3:
            return [f"del {xs}[{r.randint(0, 5)}:]"]
        if kind == "fresh":
            return [f"self.{r.choice(FIELDS)} = {self.fresh(k)}"]
        if kind == "share" and r.random() < 0.5:
            return [f"self.{r.choice(FIELDS)} = {xs}"]
        if kind == "if" and depth > 0:
            c = r.choice(["i > 0", "i != 0", "i < 4", "i == 3", f"len({xs}) > i", f"len({xs}) > 3", "self.sum % 2 == 0"])
            return [f"if {c}:", *self.indented(k, depth - 1), *([] if r.random() < 0.6 else ["else:", *self.indented(k, depth - 1)])]
        if kind == "for" and depth > 0:
            return [f"for i in range({r.choice(['4', '3', 'i', f'len({xs})'])}):", *self.indented(k, depth - 1)]
        if kind == "try" and depth > 0:
            return ["try:", *self.indented(k, depth - 1), "except IndexError:", *(self.indented(k, 0) if r.random() < 0.4 else ["    self.sum += 1"])]
        return [f"self.sum += {self.number(k)}"]

    def indented(self, k: int, depth: int) -> list[str]:
        return ["    " + s for _ in range(self.r.randint(1, 3)) for s in self.statement(k, depth)]

    def text(self) -> list[str]:
        r, out = self.r, [f"class {self.name}:", "    def __init__(self) -> None:"]
        for f in FIELDS:
            out.append(f"        self.{f}: list[int] = {[r.randint(0, 9) for _ in range(r.choice([0, 4, 4, 5]))]}")
        out += ["        self.sum = 0", "", "    def run(self) -> None:"]
        for _ in range(r.randint(1, 2)):
            for f in FIELDS:
                if r.random() < 0.8:
                    out.append(f"        self.{f} = {[r.randint(0, 9) for _ in range(r.randint(3, 6))]}")
            out.append(f"        self.sum += {self.call(-1)}")
        for k, takes in enumerate(self.takes):
            out += ["", f"    def m{k}(self, i: int, left: int{', xs: list[int]' if takes else ''}) -> int:", "        spend()", "        if left < 0:", "            return 0"]
            out += ["        " + s for _ in range(r.randint(2, 4)) for s in self.statement(k, 2)]
            out.append(f"        return {r.choice(['i', self.number(k), self.number(k)])}")
        return out


def program(seed: int, classes: int) -> str:
    r = random.Random(seed)
    out = ["class Spent(Exception):", "    pass", "", "", "class Clock:", "    def __init__(self) -> None:", "        self.left = 0", "", "", "clock = Clock()", "", "",
           "def spend() -> None:", "    clock.left -= 1", "    if clock.left < 0:", "        raise Spent()", ""]
    for n in range(classes):
        out += ["", *Class(r, f"C{n}", r.randint(1, 4)).text(), "", "",
                f"def try{n}() -> None:", "    clock.left = 300", f"    c = C{n}()", "    try:", "        c.run()", f"        print({n}, c.sum % 1000003, c.a, c.b)",
                "    except IndexError as e:", f"        print({n}, e, c.sum % 1000003, c.a, c.b)", "    except Spent:", f"        print({n}, 'spent', c.sum % 1000003, c.a, c.b)", ""]
    return "\n".join([*out, "", *(f"try{n}()" for n in range(classes))]) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=6)
    ap.add_argument("--classes", type=int, default=40)
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--cc", default="clang")
    args = ap.parse_args()
    require_oracle("tests/entry_facts_random_test.py")

    def one(seed: int) -> tuple[str, int, int]:
        with tempfile.TemporaryDirectory() as tmp:
            source, build = Path(tmp) / "p.py", Path(tmp) / "build"
            source.write_text(program(seed, args.classes), encoding="utf-8")
            want = subprocess.run([sys.executable, str(source)], capture_output=True, text=True, timeout=120)
            if want.returncode != 0:
                return f"seed {seed}: CPython failed:\n{want.stderr[-1000:]}", 0, 0
            made = subprocess.run([str(args.snakehead), "build", str(source), "--cc", args.cc, "--config=profile.dev.debug-checks=true", "--build-dir", str(build)], capture_output=True, text=True)
            if made.returncode != 0:
                return f"seed {seed}: not built:\n{made.stderr[-1500:]}", 0, 0
            exe = Path(made.stdout.split("\n")[-2])
            got = subprocess.run([str(exe)], capture_output=True, text=True, timeout=120)
            cpp = next(build.glob("*/p.cpp")).read_text(encoding="utf-8")
            proven, tested = len(re.findall(r"unchecked\(", cpp)), len(re.findall(r"\.(?:item|put)\(", cpp))
            if got.returncode != 0 or got.stdout != want.stdout:
                bad = next(((a, b) for a, b in zip(want.stdout.splitlines(), got.stdout.splitlines()) if a != b), ("", ""))
                return f"seed {seed}: exit {got.returncode}, CPython {bad[0]!r}, compiled {bad[1]!r}\n{got.stderr[-800:]}", proven, tested
            return "", proven, tested

    with ThreadPoolExecutor(args.jobs) as pool:
        results = list(pool.map(one, range(args.seed, args.seed + args.count)))
    failed = [r for r, _, _ in results if r]
    for r in failed:
        print("FAIL", r)
    proven, tested = sum(p for _, p, _ in results), sum(t for _, _, t in results)
    print(f"{args.count} programs of {args.classes} classes: {proven} list items read or written without a test, {tested} with one; {len(failed)} failed")
    return 1 if failed or proven == 0 else 0


if __name__ == "__main__":
    sys.exit(main())
