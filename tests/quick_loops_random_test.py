# SPDX-License-Identifier: MIT
"""Random loops over arrays of floats, whose rounds have a quick copy (docs/design/quick-loops.md), against CPython.

    python tests/quick_loops_random_test.py [--snakehead PATH] [--seeds A:B] [--release] [-j N] [--keep DIR]

Each program has a class with an index of its own over an array("d"), its checks written in one of several ways, now and then a class
below that overrides a method or leaves a field out, and loops that store what they compute of items near the one stored: of
the same array, of another, of one that may be the same, of a row of a list of arrays, at an index that an array of ints gives; or that add
them up in a local. They are called with ranges inside, over either end, empty and past 64 bits, and
with sizes that are not the array's. What is printed is each array, and of an exception its class, its text and the functions and lines it
passed. At least three of four loops must have a quick copy, or the test says little.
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
LOOPS = 6
HEAD = '''import traceback
from array import array
from collections.abc import Callable


def raised(f: Callable[[], None]) -> None:
    try:
        f()
    except Exception as e:
        print(type(e).__name__, e, [(t.name, t.lineno) for t in traceback.extract_tb(e.__traceback__)][2:])


def shown(xs: array[float]) -> None:
    print([str(v) for v in xs])


'''


def indent(lines: list[str], by: int = 1) -> list[str]:
    return ["    " * by + ln for ln in lines]


def index_body(r: random.Random) -> list[str]:
    at = r.choice(["y * self.w + x", "x + y * self.w", "self.w * y + x", "y * self.w + x + self.off", "(y + self.off) * self.w + x"])
    error = r.choice(["IndexError", 'IndexError("not there")', "ValueError(x)", 'KeyError("k")'])
    shape = r.randrange(5)
    if shape == 0:
        return ["if 0 <= x < self.w and 0 <= y < self.h:", f"    return {at}", f"raise {error}"]
    if shape == 1:
        return ["if x < 0 or x >= self.w or y < 0 or not y < self.h:", f"    raise {error}", f"return {at}"]
    if shape == 2:
        return ["if x < 0:", f"    raise {error}", f"if {r.choice(['x == 3', 'y > self.h', 'x + y == 7'])}:", f"    raise {error}", f"i = {at}", "return i"]
    if shape == 3:
        return [f"return {at}"]
    return [f"i = {at}", "if i >= 0 and x != self.w:", "    return i", "else:", f"    raise {error}"]


def grid(r: random.Random) -> list[str]:
    store = r.choice([["self.data[self.at(x, y)] = v"], ["i = self.at(x, y)", "self.data[i] = v"], ["w = v * self.k", "self.data[self.at(x, y)] = w - v"]])
    out = ["class Grid:", *indent(["def __init__(self, w: int, h: int, off: int) -> None:", *indent(["self.w = w", "self.h = h", "self.off = off", f"self.k = {r.choice(['1.5', '-0.25'])}",
                                    'self.data = array("d", [float(i * 5 % 11) - 3.5 for i in range(w * h)])']),
           "", "def at(self, x: int, y: int) -> int:", *indent(index_body(r)),
           "", "def __getitem__(self, x_y: tuple[int, int]) -> float:", *indent(["(x, y) = x_y", "return self.data[self.at(x, y)]"]),
           "", "def __setitem__(self, x_y: tuple[int, int], v: float) -> None:", *indent(["(x, y) = x_y", *store])]), "", ""]
    kind = r.randrange(4)
    below = ["def __init__(self, w: int, h: int, off: int) -> None:"]
    if kind == 0:   # (another method)
        out += ["class Below(Grid):", *indent(["def at(self, x: int, y: int) -> int:", "    return super().at(y, x)"]), "", ""]
    elif kind == 1:   # (a field that is not set, or late)
        left = r.choice(["h", "off", "k"])
        out += ["class Below(Grid):", *indent([*below, *indent([ln for name, ln in (("w", "self.w = w"), ("h", "self.h = h"), ("off", "self.off = off"), ("k", "self.k = 2.0"),
                                                                                  ("data", 'self.data = array("d", [1.25]) * (w * h)')) if name != left])]), "", ""]
    elif kind == 2:
        out += ["class Below(Grid):", *indent(["def __setitem__(self, x_y: tuple[int, int], v: float) -> None:", "    super().__setitem__(x_y, v + 1.0)"]), "", ""]
    else:
        out += ["class Below(Grid):", "    pass", "", ""]
    return out


def near(r: random.Random, name: str) -> str:
    return r.choice([name, name, f"{name} - 1", f"{name} + 1", f"{name} - 2", f"2 * {name}", f"{name} - y"] if name == "x" else [name, name, f"{name} - 1", f"{name} + 1"])


def value(r: random.Random, items: list[str], depth: int = 0) -> str:
    if depth > 2 or r.randrange(3) == 0:
        return r.choice([*items, *items, *items, "k", "0.5", "-1.25"])
    a, b = value(r, items, depth + 1), value(r, items, depth + 1)
    return r.choice([f"({a} + {b})", f"({a} - {b})", f"{a} * {b}", f"-{a}" if not a.startswith("-") else a])


PARAMS = "g: Grid, o: Grid, xs: array[float], ys: array[float], ns: array[int], rows: list[array[float]], k: float, a: int, b: int, y: int"
ARGS = "g, o, xs, ys, ns, rows, k, a, b, y"


def loop(r: random.Random, n: int) -> list[str]:
    """def loopN(g, o, xs, ys, ns, rows, k, a, b, y): one loop over x."""
    items = [r.choice([f"g[{near(r, 'x')}, {near(r, 'y')}]", f"o[{near(r, 'x')}, {near(r, 'y')}]", f"xs[{near(r, 'x')}]", f"ys[{near(r, 'x')}]", "g[x - 1, y]", "xs[x - 1]",
                       "xs[ns[x]]", f"ys[ns[{near(r, 'x')}] + y]", f"rows[y][{near(r, 'x')}]", "rows[1][x]", "rows[ns[0]][x]", "rows[y][1]"]) for _ in range(r.randrange(1, 5))]
    if not re.search(r"\bx\b", items[0].split("[", 1)[1]):   # (a loop past 64 bits ends at the first index that is not there)
        items[0] = "xs[x]"
    summed = f"{items[0]} * k + {value(r, items)}"
    op = r.choice(["+=", "-=", "*="])
    head = f"def loop{n}({PARAMS}) -> None:"
    kind = r.randrange(5)
    if kind == 0:
        return [head, *indent(["total = k", "try:", "    for x in range(a, b):", f"        total {op} {summed}", "finally:", "    print(total)"]), "", ""]
    target = r.choice(["g[x, y]", "g[x, y]", "g[x + 1, y]", "g[y, x]", "xs[x]", "xs[x]", "xs[x + y]", "xs[y]", "rows[y][x]", "rows[1][x - 1]"])
    if kind == 1:
        target = r.choice(["xs[x]", "xs[x - 1]", "xs[y]", "rows[y][x]", "rows[0][x + 1]", "xs[ns[x]]", "rows[y][1]"])
    return [head, "    for x in range(a, b):", f"        {target} {op if kind == 1 else '='} {summed}", "", ""]


def program(seed: int) -> str:
    r = random.Random(seed)
    out = grid(r)
    for n in range(LOOPS):
        out += loop(r, n)
    out += ["def main() -> None:", "    g = Grid(1, 1, 0)"]
    for n in range(LOOPS):
        for _ in range(9):
            w, h = r.randrange(3, 8), r.randrange(3, 7)
            a = r.choice([0, 1, 1, 1, 2, -1, -3, -2 ** 63, 2 ** 62 - 2, 2 ** 70])
            b = r.choice([w - 1, w - 1, w - 1, w, w + 2, 1, 2 ** 62 + 1, 2 ** 70]) if a > -2 ** 60 else 3
            if a >= 2 ** 60:
                b = a + 2
            y = r.choice([0, 1, 1, 1, 1, 2, h - 1, h, -1, 2 ** 62, 2 ** 70])
            kind = r.choice(["Grid", "Grid", "Grid", "Below"])
            out += ["", *indent([f"g = {kind}({w}, {h}, {r.choice([0, 0, 0, 1, -1])})", f"o = {r.choice(['g', 'Grid(5, 5, 0)'])}", f'xs = {r.choice(["g.data", "o.data", ONE])}',
                    f'ys = {r.choice(["xs", "g.data", ONE, FLOATS])}',
                    f'ns = {r.choice(INTS)}', f'rows = {r.choice(["[xs, ys, g.data]", "[xs, xs]", "[ys, xs, xs, ys]", "[xs]", "[g.data, o.data, ys]"])}'])]
            change = r.randrange(9)
            if change < 4:
                out += indent([["g.w = 2 ** 40", "g.w = 2 ** 70", "g.h = 2 ** 70", "g.data = o.data"][change]])
            out += indent([f"call{n}(g, o, xs, ys, ns, rows, {r.choice(['0.5', '1.0', '-2.0', '1e300'])}, {a}, {b}, {y})"])
    calls = []
    for n in range(LOOPS):
        calls += [f"def call{n}({PARAMS}) -> None:",
                  *indent([f"raised(lambda: loop{n}({ARGS}))", "for shared in [g.data, o.data, xs, ys] + rows:", "    shown(shared)"]), "", ""]
    at = out.index("def main() -> None:")
    return HEAD + "\n".join([*out[:at], *calls, *out[at:], "", "", "main()", ""])


ONE = 'array("d", [0.5, 1.5, -2.0, 4.0, 0.0, 3.0, 7.5])'
INTS = ['array("i", [0, 2, 1, 1, 3, 0, 4, 2])', 'array("i", [1, 0, 2, 9, 1])', 'array("q", [0, 1, 2, 3, 2 ** 63 - 1, 1])', 'array("b", [2, 1, 0, -1, 3, 1])',
        'array("Q", [1, 2, 0, 2 ** 64 - 1, 1])', 'array("H", [1, 0, 3, 2, 1, 5])', 'array("i", [1, 2])']
FLOATS = 'array("f", [0.1, 0.2, 0.3, 0.4, 0.5, 0.6])'


def check(seed: int, snakehead: str, flags: list[str], where: Path) -> tuple[int, int, str]:
    """The seed, how many of its loops have a copy, and what is wrong."""
    path = where / f"quick{seed}.py"
    path.write_text(program(seed), encoding="utf-8")
    want = subprocess.run([sys.executable, "-B", str(path)], capture_output=True, text=True, timeout=60)
    if want.returncode != 0:
        return seed, 0, "CPython refuses it: " + want.stderr.strip().splitlines()[-1]
    out = where / f"out{seed}"
    built = subprocess.run([snakehead, "build", str(path), "--build-dir", str(out), *flags], capture_output=True, text=True, timeout=600)
    if built.returncode != 0:
        return seed, 0, "it does not build: " + "\n".join(ln for ln in (built.stdout + built.stderr).splitlines() if "error" in ln)[:600]
    copies = next(out.glob(f"*/{path.stem}.cpp")).read_text(encoding="utf-8").count("_quick_1 = 0;")
    exe = next(p for p in out.glob("*/*") if p.stem == path.stem and p.suffix in ("", ".exe"))
    got = subprocess.run([str(exe)], capture_output=True, text=True, timeout=60)
    if got.returncode != 0 or got.stdout != want.stdout:
        lines = zip([*want.stdout.splitlines(), ""], [*got.stdout.splitlines(), ""])
        first = next(((n, a, b) for n, (a, b) in enumerate(lines, 1) if a != b), None)
        return seed, copies, f"exit status {got.returncode}, first difference (line, CPython, Snakehead): {first} {got.stderr[-300:]}"
    return seed, copies, ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    ap.add_argument("--seeds", default="0:12")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 2) // 2))
    ap.add_argument("--keep", type=Path, help="write the programs and their builds here")
    a = ap.parse_args()
    lo, hi = (int(n) for n in a.seeds.split(":"))
    flags = ["--cc", a.cc] + (["--release"] if a.release else [])
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(a.j) as pool:
        where = a.keep or Path(tmp)
        where.mkdir(parents=True, exist_ok=True)
        found = list(pool.map(lambda s: check(s, a.snakehead, flags, where), range(lo, hi)))
    bad = [(s, why) for s, _, why in found if why]
    for s, why in bad:
        print(f"seed {s}: {why}")
    copies, loops = sum(n for _, n, _ in found), LOOPS * len(found)
    print(f"{len(found) - len(bad)} of {len(found)} programs as CPython; {copies} of {loops} loops with a quick copy")
    return 1 if bad or 4 * copies < 3 * loops else 0


if __name__ == "__main__":
    sys.exit(main())
