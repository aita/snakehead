# SPDX-License-Identifier: MIT
"""Attributes that no __init__ sets, in random programs without hints: declared with a type where every store agrees
(Semantic.Late_fields), or left in the object's own dictionary. Each program runs on the register VM, and with --cpp as compiled
C++ too, and prints what CPython prints. One that the compiler refuses is counted.

    python tests/late_fields_random_test.py [--seeds A:B] [--cpp] [--keep DIR]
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
SNAKEHEAD = ROOT / "_build/default/compiler/ocaml/src/cli/main.exe"
FIELDS = ["p", "q", "r1", "kids"]
# values of one type for the most part, and now and then of another, which CPython keeps as it is
USUAL = ["1", "2", "7", "-3", "len('abc')"]
OTHERS = ["True", "2.5", "'s'", "None", "[1]", "[]", "(1, 2)", "2**70", "{'a': 1}"]


class Program:
    def __init__(self, seed: int) -> None:
        self.r = random.Random(seed)
        self.odd = self.r.choice([0.0, 0.05, 0.2])
        self.kind = {f: self.r.choice(["int", "int", "float", "str", "list", "object"]) for f in FIELDS}

    def value(self, f: str, given: str = "") -> str:
        r = self.r
        if r.random() < self.odd:
            return r.choice([*OTHERS, *([given] if given else [])])
        kind = self.kind[f]
        if kind == "int":
            return r.choice([*USUAL, "self.x", "self.x * 2", "self.x + 1", *([given] if given else [])])
        if kind == "float":
            return r.choice(["0.5", "1.5", "self.x * 0.5", "self.x / 2"])
        if kind == "str":
            return r.choice(["'a'", "'b' * 2", "str(self.x)"])
        if kind == "list":
            return r.choice(["[]", "[1]", "[self.x]", "[1] * 2"])
        return r.choice(["A(1)", "self", "None", "A(self.x)"])

    def step(self, given: str) -> str:
        r = self.r
        f, g = r.choice(FIELDS), r.choice(FIELDS)
        kind = r.randrange(12)
        if kind < 5:
            return f"self.{f} = {self.value(f, given)}"
        if kind == 5 and f != g:
            return f"self.{f}, self.{g} = {self.value(f, given)}, {self.value(g, given)}"
        if kind == 6 and self.kind[f] in ("int", "float"):
            return f"self.{f} = {self.value(f)}\n        self.{f} += {r.choice(['1', 'self.x', given, '0.5'] if r.random() < 0.3 else ['1', '2'])}"
        if kind == 7 and self.kind[f] == "list":
            return f"self.{f} = []\n        self.{f}.append({r.choice(['1', 'self.x', given])})"
        if kind == 8:
            return f"for each in ({self.value(f, given)}, {self.value(f)}):\n            self.{f} = each"
        if kind == 9:
            return f"if hasattr(self, '{f}'):\n            self.{g} = self.{f}"
        if kind == 10:
            return f"self.{f} = self.{g} = {self.value(f, given)}"
        return f"self.x = {r.choice(['self.x + 1', '3', given])}"

    def method(self, name: str) -> list[str]:
        out = [f"    def {name}(self, v):"]
        for _ in range(self.r.randint(1, 3)):
            out.append("        " + self.step("v"))
        return [*out, f"        return self.{self.r.choice(FIELDS)}" if self.r.random() < 0.6 else "        return v", ""]

    def argument(self) -> str:
        return self.r.choice(OTHERS) if self.r.random() < self.odd else self.r.choice(["1", "2", "5"])

    def action(self, n: int) -> list[str]:
        r = self.r
        o, f = r.choice(["a", "b", "c"]), r.choice(FIELDS)
        kind = r.randrange(12)
        if kind < 6:
            return [f"    show(lambda: {o}.{r.choice(['m0', 'm1', 'm2'])}({self.argument()}))"]
        if kind == 6:
            return ["    try:", f"        {o}.{f} = {self.value(f).replace('self', o)}", "    except AttributeError as e:", "        print(e)"]
        if kind == 7 and self.kind[f] == "list":
            return [f"    held{n} = getattr({o}, '{f}', None)", f"    if isinstance(held{n}, list):", f"        held{n}.append({self.argument()})"]
        if kind == 8 and r.random() < 0.3:
            return [f"    for name in ['{f[:1]}' + '{f[1:]}']:", f"        setattr({o}, name, {self.argument()})"]
        if kind == 9:
            return [f"    show(lambda: {o}.{f} == {self.value(f).replace('self', o)})"]
        return [f"    show(lambda: {o}.{f})"]

    def text(self) -> str:
        out = ["# snakehead: mode=python", "class A:", "    def __init__(self, x):", "        self.x = x", ""]
        for m in ("m0", "m1"):
            out += self.method(m)
        out += ["    def __repr__(self):", "        return 'A(' + repr(self.x) + ')'", "", "", "class B(A):", *self.method("m2"), *self.method("m1"), ""]
        out += ["def show(f):", "    try:", "        print(repr(f()))", "    except (AttributeError, TypeError) as e:", "        print(type(e).__name__)", "", ""]
        out += ["def main():", f"    a, b, c = A({self.argument()}), B(2), A(3)"]
        for n in range(self.r.randint(4, 10)):
            out += self.action(n)
        for o in "abc":
            out += [f"    show(lambda: {o}.{f})" for f in FIELDS]
        return "\n".join([*out, "", "", "main()", ""])


def run(command: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, check=False, capture_output=True, text=True, timeout=300)


def check(seed: int, where: Path, cpp: bool) -> str:
    source = where / f"late{seed}.py"
    source.write_text(Program(seed).text(), encoding="utf-8")
    want = run([sys.executable, str(source)])
    if want.returncode != 0:
        return "skipped"
    commands = [["run", str(source), "--build-dir", str(where / f"vm{seed}")]]
    if cpp:
        commands.append(["run", "--native", str(source), "--build-dir", str(where / f"out{seed}")])
    for command in commands:
        got = run([str(SNAKEHEAD), *command])
        if got.stdout != want.stdout:
            if " error: " in got.stderr and "Traceback" not in got.stderr:
                return "refused"
            pairs = zip(want.stdout.splitlines(), got.stdout.splitlines(), strict=False)
            first = next((f"want {a}, got {b}" for a, b in pairs if a != b), got.stderr[-300:])
            return f"FAIL {" ".join(command[:2]) if command[1] == "--native" else "run"}: {first}"
    return "same"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seeds", default="0:60")
    parser.add_argument("--cpp", action="store_true")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    seeds = range(*(int(x) for x in args.seeds.split(":")))
    count = {"same": 0, "refused": 0, "skipped": 0, "FAIL": 0}
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(os.cpu_count()) as pool:
        where = args.keep or Path(tmp)
        where.mkdir(parents=True, exist_ok=True)
        for seed, result in zip(seeds, pool.map(lambda s: check(s, where, args.cpp), seeds), strict=True):
            count[result.split(" ")[0]] += 1
            if result.startswith("FAIL"):
                print(f"FAIL seed {seed}: {result[5:]}")
    print(", ".join(f"{n} {s}" for s, n in count.items()))
    return 1 if count["FAIL"] or not count["same"] else 0


if __name__ == "__main__":
    sys.exit(main())
