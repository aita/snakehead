# SPDX-License-Identifier: MIT
"""The register VM's optimising tier for loops (an experiment: docs/design/opt-jit.md) on random programs: loops
within loops over ints, floats, lists and Anys, whose values reach the limits (62 bits of an int, 48 of an Any's,
nan, a zero divisor, an index out of range) and change their type on the way. Each is run interpreted, which is
the reference, and with every loop compiled at once, late, and while tests fail on purpose.

    python tests/vm_opt_test.py --shvm SHVM [--snakehead EXE] [--seeds 60] [--first 0]
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import random
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODES = [("1", "1"), ("1", "1,fail=2"), ("1", "3,fail=8"), ("5", "20"), ("5", "20,fail=64"), ("1", "2,nohoist"), ("1", "2,norecord")]
INTS = ["0", "1", "-1", "2", "3", "7", "-5", "64", "1000", "2**31", "2**46", "2**47 - 1", "-(2**47)", "2**60", "2**62 - 1", "-(2**62)", "2**64"]
FLOATS = ["0.0", "-0.0", "0.5", "-1.25", "3.0", "1e10", "1e300", "float('nan')", "float('inf')", "-1e-300"]


class Program:
    def __init__(self, r: random.Random, dynamic: bool) -> None:
        self.r = r
        self.dynamic = dynamic
        self.out: list[str] = []
        self.counters = 0

    def line(self, depth: int, text: str) -> None:
        self.out.append("    " * depth + text)

    # expressions over a function's variables: i* ints, x* floats, ns a list of ints, fs one of floats, bs one of bools
    def int_(self, d: int) -> str:
        r = self.r
        if d <= 0 or r.random() < 0.25:
            return r.choice(["i0", "i1", "i2", "k", "len(ns)", str(r.choice([0, 1, 2, 3, 5, 8, 100, 1 << 20]))])
        k = r.randrange(12)
        a = self.int_(d - 1)
        if k < 3:
            return f"({a} + {self.int_(d - 1)})"
        if k < 5:
            return f"({a} - {self.int_(d - 1)})"
        if k == 5:
            return f"({a} * {self.int_(d - 1)})"
        if k == 6:
            return f"({a} % {r.choice(['7', '8', '1000', '2147483648', 'i1', '(k + 1)'])})"
        if k == 7:
            return f"({a} // {r.choice(['3', '16', '10', 'i2', '(k + 1)'])})"
        if k == 8:
            return f"({a} {r.choice('&|^')} {self.int_(d - 1)})"
        if k == 9:
            return f"({a} {r.choice(['<<', '>>'])} {r.choice(['1', '3', '20', '(k % 9)'])})"
        if k == 10:
            return f"ns[{self.index()}]"
        return f"(-{a})"

    def index(self) -> str:
        return self.r.choice(["k", "k", "k % len(ns)", "i0 % len(ns)", "0", "-1", "3", "k - 1", "i1"])

    def float_(self, d: int) -> str:
        r = self.r
        if d <= 0 or r.random() < 0.3:
            return r.choice(["x0", "x1", "x2", "0.5", "1.0", "-2.0", "1e-3"])
        k = r.randrange(9)
        a, b = self.float_(d - 1), self.float_(d - 1)
        if k < 5:
            return f"({a} {r.choice('+-*')} {b})"
        if k == 5:
            return f"({a} / {b})"
        if k == 6:
            return f"fs[{self.index()}]"
        if k == 7:
            return f"(-{a})" if r.random() < 0.5 else f"abs({a})"
        return f"({a} + {self.int_(1)})" if self.dynamic else f"({a} + float({self.r.choice(['k', 'i0 % 1000'])}))"

    def cond(self) -> str:
        r = self.r
        op = r.choice(["<", "<=", ">", ">=", "==", "!="])
        k = r.randrange(6)
        if k < 3:
            return f"{self.int_(1)} {op} {self.int_(1)}"
        if k < 5:
            return f"{self.float_(1)} {op} {self.float_(1)}"
        return f"bs[k % len(bs)]" if r.random() < 0.6 else f"not bs[k % len(bs)]"

    def any_(self, d: int) -> str:   # (dynamic code: an int or a float)
        return self.int_(d) if self.r.random() < 0.5 else self.float_(d)

    def statement(self, depth: int, left: int) -> None:
        r = self.r
        k = r.randrange(14)
        if k < 4:
            self.line(depth, f"i{r.randrange(3)} = {self.int_(2)}")
        elif k < 7:
            self.line(depth, f"x{r.randrange(3)} = {self.float_(2)}")
        elif k == 7:
            self.line(depth, f"ns[{self.index()}] = {self.int_(1)}")
        elif k == 8:
            self.line(depth, f"fs[{self.index()}] = {self.float_(1)}")
        elif k == 9:
            self.line(depth, f"bs[k % len(bs)] = {self.cond()}")
        elif k == 10 and self.dynamic:
            self.line(depth, f"{r.choice(['i0', 'x0', 'x1', 'i2'])} = {self.any_(1)}")
        elif k == 11:
            self.line(depth, r.choice(["ns.append(i0)", "fs.append(x1)", "if len(ns) > 60: break", "i0 = i0 % 1000", "x0 = x0 * 0.5"]))
        elif left > 0:
            self.line(depth, f"if {self.cond()}:")
            for _ in range(r.randint(1, 2)):
                self.statement(depth + 1, left - 1)
            if r.random() < 0.5:
                self.line(depth, "else:")
                self.statement(depth + 1, left - 1)
        else:
            self.line(depth, f"if {self.cond()}: {r.choice(['break', 'i1 += 1', 'x2 = x2 + 1.0'])}")

    def loop(self, depth: int, left: int) -> None:
        r = self.r
        self.counters += 1
        c = f"c{self.counters}"
        n = r.choice([3, 10, 25]) if left == 0 else r.choice([3, 8])
        kind = r.randrange(3)
        if kind == 0:
            self.line(depth, f"for {c} in range({n}):")
        elif kind == 1:
            self.line(depth, f"for {c} in range({n}, 0, -1):")
        else:
            self.line(depth, f"{c} = 0")
            self.line(depth, f"while {c} < {n}:")
            self.line(depth + 1, f"{c} += 1")
        self.line(depth + 1, f"k = {c}")
        for _ in range(r.randint(1, 5)):
            self.statement(depth + 1, 2)
        if left > 0:
            for _ in range(r.randint(1, 2)):
                self.loop(depth + 1, left - 1)
                if r.random() < 0.6:
                    self.statement(depth + 1, 1)

    def function(self, name: str) -> None:
        hint = "" if self.dynamic else ": int, i1: int, x0: float, x1: float"
        self.line(0, f"def {name}(i0{hint}):" if hint else f"def {name}(i0, i1, x0, x1):")
        if hint:
            self.out[-1] = f"def {name}(i0: int, i1: int, x0: float, x1: float) -> str:"
        self.line(1, "i2 = 3")
        self.line(1, "x2 = 1.5")
        self.line(1, "k = 0")
        self.line(1, "ns = [n * 3 for n in range(12)]")
        self.line(1, "fs = [n * 0.25 for n in range(12)]")
        self.line(1, "bs = [n % 3 == 0 for n in range(7)]")
        self.line(1, "try:")
        self.loop(2, self.r.choice([0, 1, 1, 2]))
        self.line(1, "except (IndexError, ZeroDivisionError, OverflowError, ValueError, TypeError) as e:")
        self.line(2, "print(type(e).__name__, e)")
        # (a big int or a nan ends as itself; long ones are cut)
        self.line(1, "return ' '.join([str(i0 % 1000003), str(i1 % 1000003), str(i2 % 1000003), str(x0), str(x1), str(x2), str(k), str(sum(ns) % 1000003), str(fs[:14]), str(bs)])"
                  if not self.dynamic else "return ' '.join([str(v)[:60] for v in (i0, i1, i2, x0, x1, x2, k, ns[:14], fs[:14], bs)])")
        self.out += ["", ""]

    def text(self) -> str:
        if self.dynamic:
            self.out.append("# snakehead: dynamic")
        names = [f"f{n}" for n in range(6)]
        for n in names:
            self.function(n)
        self.line(0, "def main()" + ("" if self.dynamic else " -> None") + ":")
        for n in names:
            for _ in range(5):
                a = [self.r.choice(INTS), self.r.choice(INTS), self.r.choice(FLOATS), self.r.choice(FLOATS)]
                if self.dynamic and self.r.random() < 0.3:
                    self.r.shuffle(a)
                self.line(1, f"print('{n}', {n}({', '.join(a)}))")
        self.out += ["", "", "main()"]
        return "\n".join(self.out) + "\n"


def check(seed: int, snakehead: Path, shvm: Path, tmp: Path, lose: bool) -> tuple[str, str]:
    r = random.Random(seed)
    src = tmp / f"loops_{seed}.py"
    src.write_text(Program(r, seed % 2 == 1).text())
    image = src.with_suffix(".shbc")
    made = subprocess.run([str(snakehead), "vm", str(src), "-o", str(image)], capture_output=True, text=True)
    if made.returncode != 0:
        return "refused", made.stderr[-300:]

    def run(jit: str, opt: str) -> tuple[int, str]:
        env = {k: v for k, v in os.environ.items() if k != "SNAKEHEAD_VM_OPT"} | {"SNAKEHEAD_VM_JIT": jit} | ({"SNAKEHEAD_VM_OPT": opt} if opt else {})
        try:
            p = subprocess.run([str(shvm), str(image)], capture_output=True, text=True, env=env, timeout=10)
        except subprocess.TimeoutExpired:
            return -99, ""
        return p.returncode, p.stdout + p.stderr[-2000:]
    want = run("off", "")
    if want[0] == -99:
        return "slow", ""
    for jit, opt in [("1", ""), *((j, o + ",lose" * lose) for j, o in MODES)]:
        got = run(jit, opt)
        if got != want:
            lines = [(x, y) for x, y in zip(want[1].splitlines(), got[1].splitlines()) if x != y][:1]
            return "differs", f"JIT={jit} OPT={opt}: status {got[0]} (want {want[0]}) {lines}"
    return "ok", ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path, required=True)
    ap.add_argument("--seeds", type=int, default=60)
    ap.add_argument("--first", type=int, default=0)
    ap.add_argument("--keep", type=Path)
    ap.add_argument("--lose", action="store_true", help="a test of this test: each exit leaves a register out, so most programs must differ")
    a = ap.parse_args()
    count: dict[str, int] = {}
    with tempfile.TemporaryDirectory() as t, concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        tmp = a.keep or Path(t)
        tmp.mkdir(parents=True, exist_ok=True)
        seeds = range(a.first, a.first + a.seeds)
        for seed, (what, why) in zip(seeds, pool.map(lambda s: check(s, a.snakehead, a.shvm, tmp, a.lose), seeds)):
            count[what] = count.get(what, 0) + 1
            if (what == "differs" and not a.lose) or (what == "refused" and count[what] == 1):
                print(f"seed {seed}: {what}: {why}")
    print("vm_opt_test:", ", ".join(f"{n} {k}" for k, n in sorted(count.items())))
    if a.lose:
        return 0 if count.get("differs", 0) > a.seeds // 2 else 1
    return 1 if count.get("differs") or not count.get("ok") else 0


if __name__ == "__main__":
    sys.exit(main())
