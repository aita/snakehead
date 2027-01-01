# SPDX-License-Identifier: MIT
"""Ints at the edges of a machine integer, compiled, against CPython, on random programs.

    python tests/int_word_fuzz_test.py [--int big|64|32]... [--count N] [--functions N] [--seed S] [--cc clang] [--release] [--plain] [-j J] [--keep DIR]

What the verified range rules (formal/theories/Ranges.v) leave as given is tested here: that the C++ computes a proven range
in a machine integer that holds it, that a constant is the value an int of N bits has (`2**64` is 0 with 64), and what len(), and
conversions between int and the fixed widths, give or raise. int_fuzz_test.py has deeper expressions; its literals are cut
to N bits and its functions have none of these.

Each function aims at an edge (2**7, 2**15, 2**31, 2**32, 2**63, 2**64, a step to either side of each): a sum in a loop, a counter, a
masked product that ends there, constants folded past it, lengths, conversions there and back. CPython runs the same
program with each int operation's result taken modulo 2**N, int() of a value that does not fit an OverflowError, and
the fixed widths of cpython-compat. An exception's class is part of the output.

With clang the program is built with UBSan's checks of signed overflow, shifts and division (not with --plain): a range computed in
an integer too small for it stops there (a trap, which needs no runtime of UBSan's), also where the result would look right.
"""
from __future__ import annotations

import argparse
import ast
import os
import random
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from int_fuzz_test import SNAKEHEAD, run, wrap
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
SANITIZE = "-fsanitize=signed-integer-overflow,shift,integer-divide-by-zero -fsanitize-trap=all"
EDGES = [7, 8, 15, 16, 31, 32, 62, 63, 64, 65]
WIDTHS = ["i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64"]


class Maker:
    def __init__(self, r: random.Random, bits: int | None) -> None:
        self.r = r
        self.bits = bits

    def near(self) -> int:
        """A number at an edge, one a literal may be."""
        while True:
            v = self.r.choice([1, -1]) * ((1 << self.r.choice(EDGES)) + self.r.randrange(-2, 3))
            if self.fits(v):
                return v

    def edge(self) -> int:
        """The place just past an int's own largest, more often than the other edges."""
        own = [self.bits - 1] * 6 if self.bits else [31, 62, 63]
        return (1 << self.r.choice([*own, 31, 32])) + self.r.randrange(-2, 3)

    def fits(self, v: int) -> bool:
        return self.bits is None or wrap(v, self.bits) == v

    def lit(self, v: int) -> str:
        """A literal; of a number an int does not hold, what it wraps to."""
        return str(v if self.bits is None else wrap(v, self.bits))

    def small(self) -> int:
        return self.r.choice([1, 2, 3, 5, 7, 10, 100, 1000])

    def const(self, depth: int = 2) -> str:
        """A constant expression, whose steps may pass the word."""
        r = self.r
        if depth == 0 or r.random() < 0.3:
            return r.choice([f"2**{r.choice(EDGES)}", f"(1 << {r.choice(EDGES)})", self.lit(self.near()), str(self.small())])
        a, b = self.const(depth - 1), self.const(depth - 1)
        return r.choice([f"({a} + {b})", f"({a} - {b})", f"({a} * {b})", f"({a} - 1)", f"(-({a}))", f"({a} // {self.small()})", f"({a} % {self.small()})",
                         f"({a} & {b})", f"({a} | {b})", f"(~({a}))"])

    def after(self, x: str) -> str:
        """Something small done to a value at an edge."""
        r = self.r
        return r.choice([x, f"{x} + 1", f"{x} - 1", f"-({x})", f"abs({x})", f"{x} * 2", f"{x} // -1", f"{x} // 3", f"{x} % 1000", f"~({x})", f"{x} << 1", f"{x} >> 1",
                         f"({x}) ^ c", f"{x} + (c & 1)", f"min({x}, c) - 1", f"max({x}, c) + 1", f"divmod({x}, -7)[0]", f"{x} - {self.const(1)}", f"{x} % {self.const(1)}",
                         f"{x} // {self.const(1)}"])

    def loop_sum(self) -> list[str]:
        r = self.r
        count, sign = r.randrange(2, 41), r.choice(["+", "-"])
        end = self.edge()
        step = end // count
        start = end - step * count
        times = r.random() < 0.4
        if times:      # the sum of step * i
            step = max(1, end * 2 // (count * (count - 1)))
            start = end - step * (count * (count - 1) // 2)
        start = start if sign == "+" else -start
        out = [f"    t = {self.lit(start)}", f"    for i in range({count}):", f"        t {sign}= {self.lit(step)}{' * i' if times else ''}"]
        if r.random() < 0.3:
            out.insert(2, "        if i == (a & 63):\n            continue")
        return [*out, f"    return {self.after('t')}"]

    def counter(self) -> list[str]:
        r = self.r
        e = (1 << r.choice([15, 31, (self.bits or 64) - 1])) - 1
        k = r.randrange(6)
        n = r.randrange(1, 9)
        span = {0: f"range({self.lit(e - n)}, {self.lit(e)})", 1: f"range({self.lit(-e - 1 + n)}, {self.lit(-e - 1)}, -1)",
                2: f"range(0, {self.lit(e)}, {self.lit(e // n + r.randrange(0, 3))})", 3: f"range({self.lit(e)}, {self.lit(-e)}, {self.lit(-(e // n) - 1)})",
                4: f"range({self.lit(-e)}, {self.lit(e)}, {self.lit(e // n + 1)})", 5: f"range({self.lit(e - 20)}, {self.lit(e)}, (a & 7) + 1)"}[k]
        return ["    t = 0", f"    for i in {span}:", f"        t ^= {self.after('i')}", "        t += i", f"    return {self.after('t')}"]

    def masked(self) -> list[str]:
        """x * k + y, whose greatest value is at the edge."""
        r = self.r
        m = (1 << r.randrange(1, 31)) - 1
        end = self.edge()
        k = end // m
        rest = (1 << max(1, (end - m * k).bit_length())) - 1 if r.random() < 0.5 else r.choice([0, 1, 3])
        x = f"(a & {m})" if r.random() < 0.6 else f"(a % {m + 1})"
        return [f"    x = {x}", f"    y = b & {self.lit(rest)}", f"    z = x * {self.lit(k)} {r.choice(['+', '-', '|'])} y", f"    if x == {m}:", "        z += c & 3",
                f"    return {self.after('z')}"]

    def folded(self) -> list[str]:
        r = self.r
        k, j = self.const(3), self.const()
        return [f"    k = {k}", f"    t = a {r.choice(['+', '-', '*', '//', '%', '&', '|', '^'])} {j}",
                f"    if b {r.choice(['<', '<=', '>', '>=', '==', '!='])} {self.const()}:", "        t += 1", f"    return t ^ {self.after('k')}"]

    def divided(self) -> list[str]:
        """By a constant an int of N bits may have as 0, and something after it that must not run then."""
        r = self.r
        k = r.choice([31, 32, 63, 64, *([self.bits] * 4 if self.bits else [])])
        d = r.choice([f"2**{k}", f"(1 << {k})", f"(2**{k} * {self.small()})", f"(-(2**{k}))", f"(2**{k} + 1)", f"(2**{k} - 1)", self.const()])
        if r.random() < 0.3:
            return [f"    x = float(a) {r.choice(['/', '//', '%'])} float({d})", "    return 1 if x < 0.5 else 2 if x < 1e9 else 3"]
        return ["    xs = [1]", f"    x = {r.choice(['a', '(a & 1023)', '(b ^ c)'])} {r.choice(['//', '%'])} {d}", "    xs[0] = x", "    print('went on', x)",
                f"    return {self.after('xs[0]')}"]

    def lengths(self) -> list[str]:
        r = self.r
        n = r.randrange(1, 20)
        k = self.edge() // n
        return [f"    xs = [a, b] * {n}", f"    s = 'ab' * (c & {r.choice([1, 7, 15])})", f"    t = len(xs) * {self.lit(k // 2)} + len(s) {r.choice(['+', '-', '*'])} {self.small()}",
                "    for i in range(len(xs)):", "        t ^= xs[len(xs) - 1 - i]", f"    t += len(s) - len(xs) {r.choice(['', '* 100000', '* 200000000'])}",
                f"    return {self.after('t')}"]

    def converted(self) -> list[str]:
        r = self.r
        w, v = r.choice(WIDTHS), r.choice(WIDTHS)
        op = r.choice(["+", "-", "*", "&", "|", "^"])
        x = f"{w}({r.choice(['a', self.after('a'), self.const()])})"
        tail = r.choice(["int(x)", f"int({v}(int(x)))", f"int({v}(b)) + int(x)", f"(1 if x < {v}(b) else 0)", "(1 if x == b else 0) + (2 if x > c else 0)", "int(float(x) / 4.0)",
                         f"int(x // {w}(3))", "int(x) * int(x)", f"int(x % {w}(7)) - 1", "len(str(x))"])
        return [f"    x = {x}", f"    x = x {op} {w}({self.lit(self.near())})", f"    x {r.choice(['+', '-', '*'])}= {w}({r.randrange(1, 100)})", f"    return {tail}"]

    def stored(self) -> list[str]:
        r = self.r
        return [f"    xs = [a, {self.lit(self.edge() - 1)}, c]", f"    xs[a & 1] {r.choice(['+', '-', '*'])}= {self.small()}", f"    d = {{0: b, 1: {self.lit(-self.edge())}}}",
                f"    d[b & 1] {r.choice(['+', '-', '*'])}= {self.small()}", f"    t = {r.choice(['sum(xs)', 'max(xs)', 'min(xs)', 'xs[1]'])}", "    p, q = t + 1, d[1] - 1", "    p, q = q, p",
                f"    return p {r.choice(['+', '-', '^', '*'])} q"]

    def counted(self) -> list[str]:
        r = self.r
        k = r.randrange(2, 9)
        return [f"    x = a & {self.lit((1 << r.choice([15, 30, 31, 62, 63])) - 1)}", "    n = 0", "    while x > 0 and n < 200:", f"        x //= {k}",
                f"        n += {self.lit(max(1, self.edge() // r.randrange(5, 60)))}", f"    return {self.after('n')}"]

    def program(self, functions: int) -> str:
        kinds = [self.loop_sum, self.counter, self.masked, self.folded, self.divided, self.lengths, self.converted, self.stored, self.counted]
        out = [f"from snakehead.types import {', '.join(WIDTHS)}", "", ""]
        for n in range(functions):
            out += [f"def f{n}(a: int, b: int, c: int) -> int:", *kinds[n % len(kinds)](), "", ""]
        out += ["def main() -> None:", "    cases: list[tuple[int, int, int]] = ["]
        out += [f"        ({self.near()}, {self.near()}, {self.near()})," for _ in range(14)]
        out += ["        (-1, -1, -1),", "        (0, 0, 0),", "    ]", "    for a, b, c in cases:"]
        for n in range(functions):
            out += ["        try:", f'            print("f{n}", f{n}(a, b, c))', "        except (ZeroDivisionError, OverflowError, ValueError, IndexError) as e:",
                    f'            print("f{n}", type(e).__name__)']
        return "\n".join([*out, "", "", 'if __name__ == "__main__":', "    main()", ""])


HELP = '''

def wrap_(v):
    """What an int of the program's size holds of a result; a fixed width's has wrapped by its own."""
    if isinstance(v, tuple):
        return tuple(map(wrap_, v))
    return v if type(v) is not int else HALF and (v + HALF) % (2 * HALF) - HALF


def int_(v):
    v = int(v)
    if not -HALF <= v < HALF:
        raise OverflowError
    return v


'''


class Wrapped(ast.NodeTransformer):
    """Each int operation's result as an int of N bits gives it; int() as it converts."""

    def made(self, node: ast.expr) -> ast.expr:
        self.generic_visit(node)
        return ast.Call(ast.Name("wrap_", ast.Load()), [node], [])

    visit_BinOp = visit_UnaryOp = made

    def visit_Call(self, node: ast.Call) -> ast.expr:
        self.generic_visit(node)
        if isinstance(node.func, ast.Name) and node.func.id == "int":
            node.func.id = "int_"
        return ast.Call(ast.Name("wrap_", ast.Load()), [node], []) if isinstance(node.func, ast.Name) and node.func.id in ("abs", "sum", "divmod") else node

    def visit_AugAssign(self, node: ast.AugAssign) -> ast.stmt:
        self.generic_visit(node)
        read = ast.parse(ast.unparse(node.target), mode="eval").body
        return ast.Assign([node.target], ast.Call(ast.Name("wrap_", ast.Load()), [ast.BinOp(read, node.op, node.value)], []))


def oracle(text: str, bits: int | None) -> str:
    if bits is None:
        return text
    tree = ast.parse(text)
    return HELP.replace("HALF", str(1 << (bits - 1))) + ast.unparse(ast.fix_missing_locations(Wrapped().visit(tree))) + "\n"


def one(seed: int, size: str, args: argparse.Namespace, root: Path) -> str | None:
    bits = None if size == "big" else int(size)
    d = root / f"{size}_{seed}"
    d.mkdir(parents=True, exist_ok=True)
    src = d / "fuzz.py"
    text = Maker(random.Random(seed), bits).program(args.functions)
    src.write_text(text, encoding="utf-8")
    wanted = d / "oracle.py"
    wanted.write_text(oracle(text, bits), encoding="utf-8")
    want = run([sys.executable, str(wanted)], PYTHONPATH=str(ROOT / "cpython-compat"))
    at = f"--int {size}, seed {seed}"
    if want.returncode:
        return f"{at}: CPython failed\n{want.stderr[-800:]}"
    flags = os.environ.get("SNAKEHEAD_CLANG_FLAGS", "")
    env = {} if args.plain or "clang" not in args.cc else {"SNAKEHEAD_CLANG_FLAGS": f"{flags} {SANITIZE}".strip()}
    got = run([str(SNAKEHEAD), "run", "--native", str(src), "--cc", args.cc, "--build-dir", str(d / "build"), '--config=lints.cpython-diff="off"', *(["--release"] if args.release else []), f"--config=build.int={size if size.isdigit() else repr(size)}"], **env)
    for i, (w, g) in enumerate(zip(want.stdout.splitlines(), got.stdout.splitlines())):
        if w != g:
            return f"{at}: line {i + 1} of the output: CPython {w!r}, Snakehead {g!r} ({src})"
    if got.returncode or want.stdout != got.stdout:
        said = "\n".join(line for line in got.stderr.splitlines() if "warning: " not in line and not line.startswith("  hint: "))
        return f"{at}: exit status {got.returncode} after {len(got.stdout.splitlines())} lines of {len(want.stdout.splitlines())} ({src})\n{said[-1500:]}"
    return None


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--int", action="append", choices=["big", "64", "32"], help="the size of int (all three)")
    ap.add_argument("--count", type=int, default=4, help="programs of each size")
    ap.add_argument("--functions", type=int, default=72, help="functions in each")
    ap.add_argument("--seed", type=int, default=1, help="the first program's seed")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--plain", action="store_true", help="without UBSan's checks")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--keep", help="write the programs and their builds here")
    args = ap.parse_args()
    require_oracle("tests/int_word_fuzz_test.py")
    jobs = [(s, size) for size in args.int or ["big", "64", "32"] for s in range(args.seed, args.seed + args.count)]
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(args.j) as pool:
        root = Path(args.keep or tmp).resolve()
        found = [e for e in pool.map(lambda job: one(*job, args, root), jobs) if e]
    print("\n".join(found))
    print(f"{len(jobs) - len(found)} of {len(jobs)} random programs equal CPython's")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
