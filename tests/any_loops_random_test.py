# SPDX-License-Identifier: MIT
"""Random loops over lists of Anys, whose rounds have a quick way that the loop goes on after (docs/design/any-lists.md), against CPython.

    python tests/any_loops_random_test.py [--seeds A:B] [--loops N] [--release] [--stress] [-j N] [--python PYTHON] [--snakehead PATH] [--keep DIR]

Each program has loops over a list, by item or by index, that add up, compare, keep an item, put items in the list, in another, or in one that may
be the same by another name, and append to a list, now and then the one that they walk; with break, continue, return, names that have no value
after a loop without rounds, and a method whose loop sets a field. The lists are of one kind but for an item at any place: a big int, an int near
the end of 62 bits, a float, nan, a bool, None, a str, an object. Some are longer than a block of rounds. What is printed is each loop's
result, the lists after it, and of an exception its class, its text and its lines. At least half of the loops must have quick rounds, or
the test says little. --stress: a collection at each safe point. CPython 3.14: others word some errors in another way.
"""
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
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

HEAD = '''# snakehead: dynamic
import traceback
from typing import Any


class Thing:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return f"Thing({self.n})"

    def __add__(self, other):
        return Thing(self.n + 1)

    def __radd__(self, other):
        return Thing(self.n + 2)

    def __lt__(self, other):
        return self.n % 2 == 0


class Held:
    def __init__(self, xs):
        self.xs = xs
        self.total = 0
        self.last = None


def shown(xs):
    if len(xs) < 60:
        return repr(xs)
    return repr((len(xs), xs[:4], xs[-4:], len(repr(xs))))


def made(kind, n, at, odd):
    if kind == 0:
        xs: list[Any] = [(i * 7) % 23 - 3 for i in range(n)]
    elif kind == 1:
        xs = [i * 0.5 - 1.0 for i in range(n)]
    elif kind == 2:
        xs = [chr(97 + i % 5) for i in range(n)]
    elif kind == 3:
        xs = [Thing(i) for i in range(n)]
    else:
        xs = [i if i % 3 else i * 0.25 for i in range(n)]
    if at < n:
        xs[at] = odd
    return xs


'''

TAIL = '''

def tried(j, f, a, b, k):
    try:
        got = shown(f(a, b, k)) if j >= 0 else ""
    except Exception as e:
        got = f"{type(e).__name__} {e} {[t.lineno for t in traceback.extract_tb(e.__traceback__)]}"
    print(j, got, shown(a), shown(b))


ODD = [0, 1, 2 ** 61 - 1, -(2 ** 61), 2 ** 80, 0.5, -0.0, float("nan"), float("inf"), True, None, "a", 1e300]


def main():
    for j, (f, long) in enumerate(LOOPS):
        for c in range(26):
            n = [0, 1, 2, 3, 5, 9][(c + j) % 6]
            kind = [0, 0, 1, 1, 0, 4, 2, 3][c % 8]
            odd = ODD[(c * 5 + j) % len(ODD)] if c % 9 != 8 else Thing(c)
            a = made(kind, n, (c * 3 + j) % 9, odd)
            b = a if c % 4 == 3 else made(kind, n if c % 5 else n + 2, (c * 7 + j) % 11, 1.5)
            tried(j, f, a, b, [0, 3, 1.5, 2 ** 62, 7, True, None][(c + j) % 7])
        if long:
            for c in range(4):
                odd = ODD[(c * 5 + j) % len(ODD)]   # (no str, which t += t would make longer and longer)
                a = made(c % 2, 9000, [0, 4095, 4096, 8999][(c + j) % 4], 2 ** 70 if odd == "a" else odd)
                tried(j, f, a, a if c == 3 else made(c % 2, 9000, 5000, 0.25), 3)


main()
'''


def program(seed: int, loops: int) -> str:
    r = random.Random(seed)
    out = [HEAD]
    names = []
    for f in range(loops):
        products = r.random() < 0.5   # (else it is given long lists too, whose products would have no end)
        by_index = r.random() < 0.55
        method = r.random() < 0.15
        guard = "    "
        ops = ["+", "-", "+", "-", "&", "%", "//", "|"] + (["*", "*", "/"] if products else [])
        read = ["x", "x", "t", "u", "k"] + (["i"] if by_index else [])
        lists = ["xs", "xs", "ys"]

        def at() -> str:
            return r.choice(["i", "i", "i", "i", "i - 1", "i + 1", "-1", "0", "2"]) if by_index else r.choice(["n", "0", "-1", "n", "1"])

        def ex(d: int) -> str:
            c = r.random()
            if d == 0 or c < 0.3:
                return r.choice(read)
            if c < 0.42:
                return f"{r.choice(lists)}[{at()}]"
            if c < 0.55:
                return r.choice(["1", "2", "3", "7", "0.5", "-1", "0", "10"])
            if c < 0.92:
                return f"({ex(d - 1)} {r.choice(ops)} {ex(d - 1)})"
            if c < 0.95:
                return f"len({r.choice(lists)})"
            return f"{r.choice(['min', 'max'])}({ex(d - 1)}, {ex(d - 1)})"

        def cond() -> str:
            c = r.random()
            if c < 0.1:
                return f"{r.choice(read)} is {r.choice(['', 'not '])}None"
            return f"{ex(1)} {r.choice(['<', '>', '==', '!=', '<=', '>='])} {ex(1)}"

        def body(ind: str, d: int) -> list[str]:
            lines: list[str] = []
            for _ in range(r.randint(1, 3)):
                c = r.random()
                v = r.choice(["t", "u"])
                if c < 0.28:
                    lines.append(f"{ind}{v} {r.choice(['+=', '-=', '+='])} {ex(1)}")
                elif c < 0.36:
                    lines.append(f"{ind}{v} = {ex(2)}")
                elif c < 0.42:
                    lines.append(f"{ind}y = {ex(1)}")
                elif c < 0.54:
                    lines.append(f"{ind}{r.choice(lists)}[{at()}] = {ex(2)}")
                elif c < 0.60:
                    lines.append(f"{ind}{r.choice(lists)}[{at()}] {r.choice(['+=', '-='])} {ex(1)}")
                elif c < 0.63:
                    a, b, p, q = r.choice(lists), r.choice(lists), at(), at()
                    lines.append(f"{ind}{a}[{p}], {b}[{q}] = {b}[{q}], {a}[{p}]")
                elif c < 0.71:
                    lines.append(f"{ind}out.append({ex(1)})")
                elif c < 0.75:
                    l = r.choice(lists)
                    lines += [f"{ind}if len({l}) < 30:", f"{ind}    {l}.append({ex(1)})"]
                elif c < 0.87 and d > 0:
                    lines += [f"{ind}if {cond()}:"] + body(ind + "    ", d - 1)
                    if r.random() < 0.4:
                        lines += [f"{ind}else:"] + body(ind + "    ", d - 1)
                elif c < 0.93:
                    lines += [f"{ind}if {cond()}:", ind + "    " + r.choice(["break", "continue", "return (t, u, n, 'inside')"])]
                elif method:
                    lines.append(f"{ind}self.{r.choice(['total += ' + ex(1), 'last = ' + ex(1), 'total = self.total + 1'])}")
                else:
                    lines.append(f"{ind}n += 1")
            return lines

        typed = r.random() < 0.6
        hint = ": list[Any]" if typed else ""
        if method:
            out.append(f"class Held{f}(Held):\n    def run(self, ys{hint}, k: Any):\n        xs = self.xs")
            guard = "        "
        else:
            out.append(f"def f{f}(xs{hint}, ys{hint}, k: Any):")
        out += [f"{guard}t = {r.choice(['0', '0', '0.0', '1', 'k', 'None', 'xs[0]'])}", f"{guard}u = {r.choice(['0', '0.5', 'k'])}", f"{guard}n = 0",
                f"{guard}out = []"]
        depth = guard
        if r.random() < 0.12:
            out.append(f"{guard}for _ in range(2):")
            depth += "    "
        if by_index:
            out += [f"{depth}for i in range({r.choice(['len(xs)', 'len(xs)', 'len(xs)', '1, len(xs)', '-2, len(xs)', '4'])}):", f"{depth}    x = xs[i]"]
        else:
            out.append(f"{depth}for x in {'self.xs' if method and r.random() < 0.5 else 'xs'}:")
        lines = body(depth + "    ", 1)
        out += lines
        given = "t, u, n, out" + (", self.total, self.last" if method else "")
        c = r.random()
        if c < 0.3 and any("y = " in s for s in lines):
            given += ", y"
        elif c < 0.45:
            given += ", x"
        elif c < 0.5 and by_index:
            given += ", i"
        out.append(f"{guard}return ({given})\n\n")
        if method:
            out.append(f"def f{f}(xs, ys, k):\n    return Held{f}(xs).run(ys, k)\n\n")
        names.append(f"(f{f}, {not products})")
    out.append("LOOPS = [" + ", ".join(names) + "]")
    return "\n".join(out) + TAIL


def run(cmd, **kw):
    return subprocess.run([str(c) for c in cmd], capture_output=True, text=True, encoding="utf-8", timeout=900, **kw)


def one(a: argparse.Namespace, tmp: Path, seed: int) -> tuple[str, int, int]:
    where = tmp / str(seed)
    where.mkdir(parents=True, exist_ok=True)
    path = where / "program.py"
    path.write_text(program(seed, a.loops), encoding="utf-8")
    env = {**os.environ, "PYTHONIOENCODING": "utf-8"}
    if a.stress:
        env |= {"SNAKEHEAD_CLANG_FLAGS": "-DSNAKEHEAD_GC_STRESS -DSNAKEHEAD_GC_POISON=1 -ftrivial-auto-var-init=pattern", "SNAKEHEAD_SHADOW_STACK": "check"}
    cpp = run([a.snakehead, "cpp", path, "-o", where / "cpp"], env=env)
    if cpp.returncode != 0:
        return f"seed {seed}: {cpp.stdout}{cpp.stderr}", 0, 0
    text = (where / "cpp" / "program.cpp").read_text(encoding="utf-8")
    quick = len({int(n) for n in re.findall(r"\b(?:f|Held)(\d+)\b(?=[^\n]*\n\{(?:(?!\n\}).)*?bool more_)", text, re.S)})
    made = run([a.snakehead, "build", path, "-o", where / "out", "-j", "1", *(["--release"] if a.release else [])], env=env)
    if made.returncode != 0:
        return f"seed {seed}: {made.stdout}{made.stderr[-3000:]}", quick, a.loops
    want = run([a.python, path], env=env)
    got = run([made.stdout.strip().splitlines()[-1]], env=env)
    if got.stdout == want.stdout and got.returncode == want.returncode:
        return "", quick, a.loops
    said = [f"seed {seed}: DIFFERS ({path})"]
    apart = [(x, y) for x, y in zip(want.stdout.splitlines(), got.stdout.splitlines()) if x != y]
    for x, y in apart[:4]:
        said.append(f"  CPython   {x[:500]}\n  Snakehead {y[:500]}")
    said.append(f"  {len(apart)} lines, {len(want.stdout)} and {len(got.stdout)} characters; exits {want.returncode}, {got.returncode} {got.stderr[-800:]}{want.stderr[-300:]}")
    return "\n".join(said), quick, a.loops


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seeds", default="0:4")
    ap.add_argument("--loops", type=int, default=30)
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--stress", action="store_true")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--snakehead", default=str(SNAKEHEAD))
    ap.add_argument("--keep", type=Path)
    a = ap.parse_args()
    lo, hi = map(int, a.seeds.split(":"))
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(a.j) as pool:
        results = list(pool.map(lambda seed: one(a, a.keep or Path(tmp), seed), range(lo, hi)))
    for text, _, _ in results:
        if text:
            print(text)
    quick, loops = sum(q for _, q, _ in results), sum(n for _, _, n in results)
    print(f"{hi - lo} programs, {sum(1 for t, _, _ in results if t)} differ; {quick} of {loops} loops have quick rounds")
    sys.exit(any(t for t, _, _ in results) or quick * 2 < loops)


if __name__ == "__main__":
    main()
