# SPDX-License-Identifier: MIT
"""Int arithmetic against CPython, on random programs (docs/design/integers.md section 9).

    python tests/int_fuzz_test.py [--count N] [--functions N] [--seed S] [--cc clang] [--release] [-j J] [--keep DIR]

Each program has functions of random int expressions (+ - * // % & | ^ ~ << >> **, masks, comparisons,
conditional expressions, locals, compound assignments, a field a method updates, an index into a
list), called on values around 0, 2**31, 2**32, 2**61 ... 2**64, 2**90 and their negatives. Built by Snakehead, in the default profile and with --release the optimised one, its output must be CPython's: one
line a function and set of values, so that a difference names the function. The masks and the divisors
are chosen to reach what the compiler computes in machine arithmetic: the low bits of a result, an
overflow that a wider mask reads back, a divisor of either sign.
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

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe"

EDGES = [1 << k for k in (31, 32, 61, 62, 63, 64, 90)]
VALUES = sorted({s * (e + d) for e in EDGES for d in (-1, 0, 1) for s in (1, -1)} | set(range(-3, 4)) | {97, 255, -1000, 1103515245, 6364136223846793005})


def constant(r: random.Random) -> int:
    return r.choice([r.randrange(1, 10), r.randrange(1, 1000), 1103515245, 12345, r.choice(EDGES) + r.randrange(-2, 3), r.getrandbits(62), r.getrandbits(70)])


def mask(r: random.Random) -> int:
    return r.choice([(1 << r.choice([1, 8, 16, 31, 32, 33, 61, 62, 63, 64, 65])) - 1, r.getrandbits(r.choice([8, 31, 62, 63, 64, 66])), 0])


def expr(r: random.Random, names: list[str], depth: int) -> str:
    if depth == 0 or r.random() < 0.1:
        return r.choice(names) if r.random() < 0.75 else str(constant(r))

    def sub() -> str:
        return expr(r, names, depth - 1)
    k = r.randrange(20)
    if k < 9:
        return f"({sub()} {r.choice(['+', '-', '*'])} {sub()})"
    if k < 11:
        return f"({sub()} & {mask(r)})"
    if k == 11:
        return f"({mask(r)} & {sub()})"
    if k == 12:
        return f"({sub()} % {r.choice([1 << r.randrange(0, 70), constant(r), -constant(r)])})"
    if k == 13:
        return f"({sub()} // {r.choice([constant(r), -constant(r)])})"
    if k == 14:
        return f"({sub()} {r.choice(['//', '%'])} ({sub()} | 1))"
    if k == 15:
        return f"({sub()} {r.choice(['&', '|', '^'])} {sub()})"
    if k == 16:
        return f"({r.choice(['~', '-'])}{sub()})"
    if k == 17:
        return f"({sub()} {r.choice(['<<', '>>'])} {r.choice([0, 1, 7, 13, 31, 32, 62, 63, 64, 65])})"
    if k == 18:
        return f"(({sub()} << ({sub()} & {r.choice([7, 63, 127])})) & {mask(r)})"
    return f"({sub()} if {sub()} {r.choice(['<', '<=', '>', '>=', '==', '!='])} {sub()} else {sub()})"


def function(r: random.Random, n: int) -> list[str]:
    names = ["a", "b", "c"]
    out = [f"def f{n}(a: int, b: int, c: int) -> int:"]
    kind = r.randrange(5)
    if kind == 0:
        return [*out, f"    return {expr(r, names, 4)}"]
    if kind == 1:      # locals and compound assignments
        out.append(f"    x = {expr(r, names, 3)}")
        out.append(f"    y = {expr(r, [*names, 'x'], 2)}")
        for _ in range(3):
            op = r.choice(["+=", "-=", "*=", "&=", "|=", "^="])
            out.append(f"    {r.choice('xy')} {op} {mask(r) if op == '&=' else expr(r, [*names, 'x', 'y'], 2)}")
        return [*out, "    return x ^ y"]
    if kind == 2:      # a value kept in a range round a loop
        m, k, d = mask(r) | 1, constant(r), constant(r)
        return [*out, f"    x = a & {m}", "    n = 0", "    for i in range(12):",
                f"        x = (x * {k} + b + {d}) & {m}", f"        n += x % ((c & 1023) + 1) + (i if x < {k} else 1)", "    return n * 2 + (x & 1)"]
    if kind == 3:      # a field and a method's result as an index
        return [*out, f"    g = Gen(a, {constant(r)}, {mask(r) | 7})", "    xs = [a, b, c, 5, 7]", "    t = 0", "    for _ in range(9):",
                "        t += xs[g.below(len(xs))]", f"    return t + {expr(r, ['g.state', 'b', 't'], 2)}"]
    return [*out, f"    if {expr(r, names, 2)} {r.choice(['<', '<=', '>', '>=', '==', '!='])} {expr(r, names, 2)}:",
            f"        return {expr(r, names, 3)}", f"    return {expr(r, names, 3)}"]


HEAD = '''class Gen:
    def __init__(self, seed: int, mul: int, mask: int) -> None:
        self.state = seed & 0x7FFFFFFF
        self.mul = mul
        self.mask = mask

    def below(self, n: int) -> int:
        self.state = (self.state * 1103515245 + 12345) & 0x7FFFFFFF
        self.mul = (self.mul * 6364136223846793005 + self.state) & self.mask
        return (self.state ^ self.mul) % n
'''


def program(seed: int, functions: int) -> str:
    r = random.Random(seed)
    out = [HEAD]
    for n in range(functions):
        out += [*function(r, n), "", ""]
    out.append("def main() -> None:")
    out.append("    cases: list[tuple[int, int, int]] = [")
    out += [f"        ({r.choice(VALUES)}, {r.choice(VALUES)}, {r.choice(VALUES)})," for _ in range(40)]
    out.append("    ]")
    out.append("    for a, b, c in cases:")
    out += [f'        print("f{n}", f{n}(a, b, c))' for n in range(functions)]
    return "\n".join([*out, "", "", 'if __name__ == "__main__":', "    main()", ""])


def run(cmd: list[str], **env: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", env={**os.environ, **env})


def one(seed: int, args: argparse.Namespace, root: Path) -> str | None:
    d = root / f"s{seed}"
    d.mkdir(parents=True, exist_ok=True)
    src = d / "fuzz.py"
    src.write_text(program(seed, args.functions), encoding="utf-8")
    want = run([sys.executable, str(src)])
    if want.returncode:
        return f"seed {seed}: CPython failed\n{want.stderr[-800:]}"
    got = run([str(SNAKEHEAD), "run", str(src), "--cc", args.cc, "-o", str(d / "build"), *(["--release"] if args.release else [])])
    if got.returncode:
        return f"seed {seed}: exit status {got.returncode}\n{(got.stdout + got.stderr)[-1500:]}"
    for i, (w, g) in enumerate(zip(want.stdout.splitlines(), got.stdout.splitlines())):
        if w != g:
            return f"seed {seed}: line {i + 1} of the output: CPython {w!r}, Snakehead {g!r} ({src})"
    return None if want.stdout == got.stdout else f"seed {seed}: outputs of different lengths"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--count", type=int, default=8, help="programs")
    ap.add_argument("--functions", type=int, default=60, help="functions in each")
    ap.add_argument("--seed", type=int, default=1, help="the first program's seed")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--keep", help="write the programs and their builds here")
    args = ap.parse_args()
    require_oracle("tests/int_fuzz_test.py")
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(args.j) as pool:
        root = Path(args.keep or tmp).resolve()
        found = [e for e in pool.map(lambda s: one(s, args, root), range(args.seed, args.seed + args.count)) if e]
    print("\n".join(found))
    print(f"{args.count - len(found)} of {args.count} random programs equal CPython's")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
