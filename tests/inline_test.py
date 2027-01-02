# SPDX-License-Identifier: MIT
"""Programs whose small functions the compiler puts in the place of their calls (compiler/ocaml/src/opt/inline.ml): random
ones against CPython (output, tracebacks, the order of evaluation), and the depth of a RecursionError against the same
program compiled without.

    python tests/inline_test.py [--seeds 6] [--first 0] [--release] [--keep DIR]

A program holds 40 random functions with 12 calls each, so few programs try much.
"""
from __future__ import annotations

import argparse
import itertools
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

HEAD = '''import traceback


class Box:
    def __init__(self, items: list[int], d: float) -> None:
        self.items = items
        self.n = 0
        self.d = d
        self.other: Box | None = None

    def at(self, i: int) -> int:
        return self.items[i]

    def put(self, i: int, v: int) -> None:
        self.items[i] = v
        self.n += 1

    def clamp(self, v: int, lo: int, hi: int) -> int:
        if v < lo:
            return lo
        if v > hi:
            return hi
        return v

    def bump(self, k: int) -> int:
        k += self.n
        self.n = k % 7
        return k

    def swap(self, i: int, j: int) -> None:
        t = self.items[i]
        self.items[i] = self.items[j]
        self.items[j] = t

    def count(self) -> int:
        return self.n

    def take(self, i: int) -> int:
        v = self.items[i]
        if v % 3 == 0:
            raise ValueError("a multiple of three")
        elif v % 3 == 1:
            v = v + 1
        else:
            return -v
        return v * 2

    def ratio(self, k: int) -> float:
        return self.d / k

    def inner(self, i: int, j: int) -> int:
        a = self.at(i)
        return a - self.at(
            j)

    def deep(self, n: int, v: int) -> int:
        self.n += 1
        if n > 0:
            return self.deep(n - 1, v + 1) + self.deep(n - 2, v)
        if v % 7 == 6:
            raise ValueError("at the end")
        return self.items[v % 9]

    def down(self, n: int) -> None:
        if n <= 1:
            self.put(n, n // (self.n % 4))
            return
        self.down(n - 2)
        self.swap(n % 5, 1)
        self.down(
            n - 1)

    def link(self) -> "Box | None":
        return self.other


class Sub(Box):
    def at2(self, i: int) -> int:
        return self.at(i) + self.n


def half(n: int) -> int:
    if n % 5 == 4:
        raise KeyError(n)
    return n // 2


def div(a: int, b: int) -> int:
    return a // b


def pick(a: int, b: int, c: bool) -> int:
    return a if c else b


def nothing(a: int) -> None:
    pass


def early(b: Box, i: int) -> None:
    if i > 5:
        return
    b.put(i, i)


def walk(n: int, v: int, b: Box) -> int:
    if n == 0 or v > 90:
        return v
    elif n == 3:
        v = b.at(v % 11)
    return walk(b=b, v=walk(n - 1, v + n, b), n=n - 1) - n


def said(s: str, v: int) -> int:
    print(s, v)
    return v


'''


def expr(r: random.Random, depth: int) -> str:
    if depth == 0:
        return r.choice(["n", "k", "x", "3", "1", "b.n", "b.count()"])

    def e() -> str:
        return expr(r, depth - 1)

    def small() -> str:
        return r.choice([f"({e()}) % 11", f"b.clamp({e()}, 0, {r.choice([7, 8, 10])})", "k"])

    return r.choice([
        lambda: f"b.at({small()})", lambda: f"b.take({small()})", lambda: f"b.bump({e()})", lambda: f"half({e()})",
        lambda: f"div({e()}, {e()})", lambda: f"pick({e()}, {e()}, {e()} > 2)", lambda: f"b.inner({small()}, {small()})",
        lambda: f"b.at2({small()})", lambda: f"b.deep({r.randrange(5)}, {e()})", lambda: f"walk({r.randrange(6)}, {e()}, b)", lambda: f"({e()} + {e()})", lambda: f"({e()} * 2 - {e()})", lambda: f"said('{r.randrange(9)}', {e()})",
        lambda: f"(x := {e()})", lambda: f"({e()} if b.count() > 3 else {e()})", lambda: f"int(b.ratio({e()}))",
        lambda: f"pick(b=x, a=(x := {e()}), c={e()} < 4)",
        # (a call on a line below that of the call it is an argument of moves the outer one's line, with this rewrite or without)
        lambda: f"(\n            {e()}\n            + half(\n                k))"])()


def statement(r: random.Random) -> list[str]:
    e = expr(r, r.choice([1, 1, 2]))
    return r.choice([
        lambda: [f"x = {e}"], lambda: [f"x += {e}"], lambda: [f"b.put({expr(r, 1)}, {e})"], lambda: [f"b.swap(k, {expr(r, 1)})"],
        lambda: [f"nothing({e})"], lambda: [f"b.down({r.randrange(6)})"], lambda: [f"early(b, {e})"], lambda: [f"if {e} > k and b.at(k) > {expr(r, 0)}:", "    x -= 1", "else:", f"    x = {expr(r, 1)}"],
        lambda: ["w = 0", f"while b.clamp({expr(r, 1)}, 0, 3) >= w:", "    w += 1", f"    x += b.at(w % {r.choice([5, 9])})"],
        lambda: ["try:", f"    x = {e}", "except (IndexError, KeyError):", f"    x = {expr(r, 1)}", "finally:", "    b.bump(1)"],
        lambda: ["o = b.link()", "if o is not None:", f"    x += o.at({expr(r, 0)})"],
        lambda: [f"if {expr(r, 1)} == 3:", "    return x"]])()


def program(seed: int) -> str:
    r = random.Random(seed)
    out = [HEAD]
    for f in range(40):
        out.append(f"def g{f}(b: Sub, n: int, k: int) -> int:\n    x = n")
        for _ in range(r.randrange(1, 5)):
            out += ["    " + line for line in statement(r)]
        out.append(f"    return {expr(r, 1)}\n\n")
    out.append("def main() -> None:")
    for f in range(40):
        out += ["    for n in range(12):", f"        b = Sub([i * 7 % 23 for i in range({r.choice([5, 9])})], {r.choice(['7.5', '2.0'])})",
                "        b.other = b if n % 2 else None", "        try:", f"            print({f}, n, g{f}(b, n, n * 5 % 6), b.n, b.items)",
                "        except Exception:", "            print(traceback.format_exc())"]
    return "\n".join([*out, "", "", "main()", ""])


# how deep each function of a recursion gets: it calls small ones alone beside itself, at every depth and at the limit
DEEP = '''def leaf(n: int) -> int:
    if n < 0:
        raise ValueError(n)
    return n + 1


def only_leaves(n: int) -> int:
    t = 0
    for i in range(3):
        t += leaf(n + i)
    return t


class D:
    def __init__(self) -> None:
        self.most = 0

    def note(self, n: int) -> None:
        if n > self.most:
            self.most = n

    def down(self, n: int) -> int:
        self.note(n)
        only_leaves(n)
        return self.down(leaf(n)) + 1

    def even(self, n: int) -> bool:
        self.note(n)
        return self.odd(leaf(n))

    def odd(self, n: int) -> bool:
        return not self.even(leaf(n))


# (its short way is put into it: at which depth it is still taken, and the call made)
def short(n: int) -> int:
    if n == 0:
        return 0
    return short(n - 1) + 1


def ends(n: int) -> str:
    try:
        return str(short(n))
    except RecursionError:
        return "too deep"


def main() -> None:
    for n in range(985, 1005):
        print(n, ends(n))
    print(ends(1000000))
    d = D()
    try:
        d.down(0)
    except RecursionError:
        print("down", d.most >= 1000)
    d.most = 0
    try:
        d.even(0)
    except RecursionError:
        print("even", d.most >= 1000)


main()
'''


def frames(text: str) -> str:
    """A traceback without what is CPython's alone: its lines of carets, and the path."""
    out = []
    for line in text.splitlines():
        if set(line.strip()) <= set("^~") and line.strip():
            continue
        if line.startswith('  File "'):
            line = '  File "' + line[line.index('", line'):]
        elif line.startswith("    "):
            continue   # the source's text, of which CPython shows several lines
        out.append(line)
    return "\n".join(out)


def build(src: Path, inline: str, release: bool) -> Path:
    out = src.parent / f"build{inline}"
    r = subprocess.run([SNAKEHEAD, "build", src, "-X", f"runtime={ROOT / "runtime"}", "--build-dir", out, *(["--release"] if release else [])],
                       capture_output=True, text=True, env=os.environ | {"SNAKEHEAD_INLINE": inline})
    if r.returncode != 0:
        raise RuntimeError(f"{src}: {(r.stdout + r.stderr)[-3000:]}")
    return Path(r.stdout.splitlines()[-1]) if Path(r.stdout.splitlines()[-1]).is_absolute() else Path.cwd() / r.stdout.splitlines()[-1]


def run(cmd: list[str | Path]) -> str:
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    return f"{r.stdout}\n[{r.returncode}]\n{r.stderr}"


def random_one(seed: int, tmp: Path, release: bool) -> str:
    d = tmp / f"s{seed}"
    d.mkdir(exist_ok=True)
    src = d / "p.py"
    src.write_text(program(seed))
    cpp = subprocess.run([SNAKEHEAD, "emit", "cpp", src, "-X", f"runtime={ROOT / "runtime"}", "-o", d / "cpp"], capture_output=True, text=True, env=os.environ | {"SNAKEHEAD_INLINE": "1"})
    if cpp.returncode != 0:
        return f"seed {seed}: {cpp.stderr}"
    taken = (d / "cpp" / "p.cpp").read_text().count("SNK_IN(")
    if taken < 50:
        return f"seed {seed}: only {taken} tests in code that was put in the place of its call"
    want, got = frames(run([sys.executable, src])).splitlines(), frames(run([build(src, "1", release)])).splitlines()
    # (a line that the compiler tells otherwise than CPython without this rewrite too is none of its doing)
    without = want if want == got else frames(run([build(src, "0", release)])).splitlines()
    for i, (a, b, c) in enumerate(itertools.zip_longest(want, got, without)):
        if b not in (a, c):
            return f"seed {seed}: line {i + 1}\n  CPython:   {a}\n  with:      {b}\n  without:   {c}\n  before: {want[max(0, i - 6):i]}"
    return ""


def depth(tmp: Path, release: bool) -> str:
    """The recursion limit's calls are there with the bodies put in and without (their frames differ, so how many more fit does too:
    docs/design/recursion-limit.md), and what no stack holds is the error."""
    d = tmp / "deep"
    d.mkdir(exist_ok=True)
    src = d / "deep.py"
    src.write_text(DEEP)
    without, taken = (run([build(src, v, release)]) for v in "01")
    return "" if without == taken and "too deep\ndown True\neven True" in taken else f"the depth: {without!r} without, {taken!r} with"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=6)
    ap.add_argument("--first", type=int, default=0)
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--keep", type=Path)
    a = ap.parse_args()
    with tempfile.TemporaryDirectory() as t, ThreadPoolExecutor(2) as ex:
        tmp = a.keep or Path(t)
        tmp.mkdir(parents=True, exist_ok=True)
        tasks = [ex.submit(depth, tmp, a.release)] + [ex.submit(random_one, s, tmp, a.release) for s in range(a.first, a.first + a.seeds)]
        bad = [w for w in (x.result() for x in tasks) if w]
    print("\n".join(bad) or f"{a.seeds} random programs and the depth: as they should be")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
