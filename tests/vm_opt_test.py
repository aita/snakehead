# SPDX-License-Identifier: MIT
"""The register VM's optimising tier for loops (an experiment: docs/design/opt-jit.md) on random programs: loops
within loops over ints, floats, lists, Anys and small functions and methods, whose values reach the limits (62 bits of an int, 48 of an Any's,
nan, a zero divisor, an index out of range) and change their type on the way. Each is run interpreted, which is
the reference, and with every loop compiled at once, late, and while tests fail on purpose.

    python tests/vm_opt_test.py --shvm SHVM [--snakehead EXE] [--seeds 60] [--first 0]
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import random
import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

import image_listing

ROOT = Path(__file__).resolve().parent.parent
MODES = [("1", "1"), ("1", "1,fail=2"), ("1", "3,fail=8"), ("5", "20"), ("5", "20,fail=64"), ("1", "2,nohoist"), ("1", "2,norecord"), ("1", "2,nocalls")]
INTS = ["0", "1", "-1", "2", "3", "7", "-5", "64", "1000", "2**31", "2**46", "2**47 - 1", "-(2**47)", "2**60", "2**62 - 1", "-(2**62)", "2**64"]
FLOATS = ["0.0", "-0.0", "0.5", "-1.25", "3.0", "1e10", "1e300", "float('nan')", "float('inf')", "-1e-300"]


# What only functions taken into a loop can get wrong: a traceback through them, the recursion limit, a method hidden
# or a global changed between two runs of the loop, and objects made right after an exit inside one
EDGES = {"typed": '''
import traceback


class Box:
    def __init__(self, items: list[int], name: str) -> None:
        self.items = items
        self.name = name

    def at(self, i: int) -> int:
        return self.items[i]

    def label(self, i: int) -> str:
        v = self.at(i)
        if v % 50 == 0:
            return self.name + str(v)
        return self.name


def inner(b: Box, i: int) -> int:
    got = b.at(i)
    return got * 2


def outer(b: Box, i: int) -> int:
    return inner(b, i) + 1


def walk(b: Box, n: int) -> int:
    t = 0
    for i in range(n):
        t += outer(b, i)
    return t


def small(x: int) -> int:
    return x + 1


def deep(d: int) -> int:
    t = 0
    for i in range(40):
        t = small(t)
    if d == 0:
        return t
    return t + deep(d - 1)


def kept(b: Box, n: int) -> int:
    held: list[str] = []
    size = 0
    for i in range(n):
        s = b.label(i)
        size += i
        held.append(s)
    return size + len("".join(held))


def main() -> None:
    b = Box([k * 3 for k in range(500)], "box")
    for n in (500, 501, 400, 777):
        try:
            print(walk(b, n))
        except IndexError:
            print(traceback.format_exc())
    print(deep(100))
    try:
        print(deep(100000))
    except RecursionError as e:
        print("RecursionError", e)
    print(deep(50), kept(b, 500), kept(b, 500))
    b.items[250] = 2 ** 63
    print(walk(b, 500))


main()
''', "dynamic": '''
# snakehead: dynamic
import traceback


class P:
    def __init__(self, n):
        self.n = n
        self.extra = None

    def bump(self, k):
        self.n = self.n + k
        return self.n


class Q:
    def __init__(self):
        self.n = 0.5

    def bump(self, k):
        self.n = self.n + k * 2
        return self.n


def run(o, n):
    t = 0
    for i in range(n):
        t = t + o.bump(i)
    return t


def fails(o, xs):
    t = 0
    for x in xs:
        t = t + o.bump(x)
    return t


def main():
    held = {"p": P(1), "q": Q(), "s": "text"}
    p = held["p"]
    print(run(p, 300), run(p, 300))
    p.bump = lambda k: 1000
    print(run(p, 300))
    p = P(3)
    print(run(p, 300))
    print(run(held["q"], 300), run(p, 50))
    r = P(2 ** 47 - 100)
    print(run(r, 300), r.n)
    for xs in ([1, 2, 3] * 60, [1] * 90 + ["x"], [0.5] * 100 + [2] * 20):
        try:
            print(fails(Q(), xs))
        except TypeError:
            print(traceback.format_exc())


main()
'''}


class Program:
    def __init__(self, r: random.Random, dynamic: bool, calls: bool) -> None:
        self.with_calls = calls
        self.r = r
        self.dynamic = dynamic
        self.out: list[str] = []
        self.counters = 0
        self.calls = False

    def line(self, depth: int, text: str) -> None:
        self.out.append("    " * depth + text)

    # expressions over a function's variables: i* ints, x* floats, ns a list of ints, fs one of floats, bs one of bools
    def int_(self, d: int) -> str:
        r = self.r
        if d <= 0 or r.random() < 0.25:
            return r.choice(["i0", "i1", "i2", "k", "len(ns)", str(r.choice([0, 1, 2, 3, 5, 8, 100, 1 << 20]))])
        k = r.randrange(12)
        a = self.int_(d - 1)
        if self.calls and r.random() < 0.2:
            b = self.int_(d - 1)
            return r.choice([f"h0({a}, {b})", f"h1({a}, k)", f"o.put({a})", "o.get()", f"p.put({a})", f"o.both({a}, {b})"])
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
            if not self.dynamic and r.random() < 0.5:
                return f"int({r.choice(['us', 'js'])}[{self.index()}])"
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
        if self.calls and r.random() < 0.2:
            return r.choice([f"g0({a}, {b})", f"g1({a}, k)", f"o.scale({a})", "o.x", "p.x"])
        if k < 5:
            return f"({a} {r.choice('+-*')} {b})"
        if k == 5:
            return f"({a} / {b})"
        if k == 6:
            if not self.dynamic and r.random() < 0.4:
                return f"float(ws[{self.index()}])"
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
        elif k == 7 and not self.dynamic and r.random() < 0.6:
            name, how = r.choice([("us", "u8"), ("js", "i32"), ("ws", "f32")])
            self.line(depth, f"{name}[{self.index()}] = {how}({self.float_(1) if how == 'f32' else self.int_(1)})")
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

    # what the loops call: two functions of ints, two of floats, and a class
    def helpers(self) -> None:
        t = (lambda hint: "") if self.dynamic else (lambda hint: hint)
        r = self.r

        def body(ints: list[str], floats: list[str], result: str) -> None:
            def e(d: int) -> str:
                while True:
                    text = self.int_(d) if result == "int" else self.float_(d)
                    if not re.search(r"\b(ns|fs|bs|us|js|ws|o|p)\b", text):
                        return re.sub(r"\b(i\d|k|x\d)\b", lambda m: r.choice(floats if m.group(0)[0] == "x" else ints), text)
            if r.random() < 0.6:
                self.line(1 + self.at, f"if {r.choice(ints)} {r.choice(['<', '==', '>='])} {r.choice(['0', '3', '100'])}:")
                self.line(2 + self.at, f"return {e(1)}")
            self.line(1 + self.at, f"v = {e(2)}")
            self.line(1 + self.at, f"return v {'+ 1' if result == 'int' else '* 0.5'}")
        self.at = 0
        for n in range(2):
            self.line(0, f"def h{n}(a{t(': int')}, b{t(': int')}){t(' -> int')}:")
            body(["a", "b"], ["1.0"], "int")
            self.out += ["", ""]
        for n in range(2):
            second = "float" if n == 0 else "int"
            self.line(0, f"def g{n}(a{t(': float')}, b{t(': ' + second)}){t(' -> float')}:")
            if n == 0:
                body(["7"], ["a", "b"], "float")
            else:
                self.line(1, "b = h0(b, 3) % 1000")
                body(["b"], ["a"], "float")
            self.out += ["", ""]
        self.line(0, "class Obj:")
        self.line(1, f"def __init__(self, n{t(': int')}, x{t(': float')}){t(' -> None')}:")
        self.line(2, "self.n = n")
        self.line(2, "self.x = x")
        self.at = 1
        self.line(1, f"def put(self, a{t(': int')}){t(' -> int')}:")
        self.line(2, "old = self.n")
        self.line(2, r.choice(["self.n = a", "self.n = self.n + a % 100", "self.n = (self.n * 31 + a) % 1000003"]))
        self.line(2, r.choice(["return old", "return self.n", "return old - a"]))
        self.line(1, f"def get(self){t(' -> int')}:")
        self.line(2, "return self.n")
        self.line(1, f"def both(self, a{t(': int')}, b{t(': int')}){t(' -> int')}:")
        self.line(2, "return self.put(a) + h1(b, self.get())")
        self.line(1, f"def scale(self, a{t(': float')}){t(' -> float')}:")
        self.line(2, r.choice(["self.x = self.x * 0.5 + a", "self.x = a"]))
        self.line(2, "return self.x / 3.0" if r.random() < 0.5 else "return a / self.x")
        self.out += ["", ""]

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
        if not self.dynamic:   # (lists of fixed widths)
            self.line(1, "us: list[u8] = [u8(n * 30) for n in range(12)]")
            self.line(1, "js: list[i32] = [i32(n * 400000000 - 2000000000) for n in range(11)]")
            self.line(1, "ws: list[f32] = [f32(n * 0.3) for n in range(12)]")
        if self.calls:
            # (in dynamic code half of them from a dict of all sorts: nobody knows their class)
            held = self.dynamic and self.r.random() < 0.5
            self.line(1, "held = {'o': Obj(1, 0.5), 'p': Obj(2, 1.5), 's': 'x'}" if held else "o = Obj(1, 0.5)")
            self.line(1, "o = held['o']" if held else "p = Obj(2, 1.5)")
            if held:
                self.line(1, "p = held['p']")
        self.line(1, "try:")
        self.loop(2, self.r.choice([0, 1, 1, 2]))
        self.line(1, "except (IndexError, ZeroDivisionError, OverflowError, ValueError, TypeError) as e:")
        self.line(2, "print(type(e).__name__, e)")
        if not self.dynamic:
            self.line(1, "print([int(n) for n in us], [int(n) for n in js], [float(n) for n in ws])")
        # (a big int or a nan ends as itself; long ones are cut)
        if self.calls:
            self.line(1, "print(str(o.n)[:60], o.x, str(p.n)[:60], p.x)")
        self.line(1, "return ' '.join([str(i0 % 1000003), str(i1 % 1000003), str(i2 % 1000003), str(x0), str(x1), str(x2), str(k), str(sum(ns) % 1000003), str(fs[:14]), str(bs)])"
                  if not self.dynamic else "return ' '.join([str(v)[:60] for v in (i0, i1, i2, x0, x1, x2, k, ns[:14], fs[:14], bs)])")
        self.out += ["", ""]

    def text(self) -> str:
        if self.dynamic:
            self.out.append("# snakehead: dynamic")
        else:
            self.out.append("from snakehead import f32, i32, u8")
        if self.with_calls:
            self.helpers()
            self.calls = True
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


# The image's notes (docs/design/typed-bytecode.md) made untrue: whatever they say, the program must do the same
def lie(image: Path, r: random.Random) -> None:
    data = bytearray(image.read_bytes())
    for f in image_listing.read_image(bytes(data)).funcs:
        pc = 0
        while pc < len(f.code):
            op = image_listing.OPS[f.code[pc] & 0xFF]
            if op == "NOP" and f.code[pc] >> 16 != 0 and r.random() < 0.8:
                tag, low, high, kind = r.randint(1, 3), r.choice([0, 0, 1, 9, 48, 63]), r.choice([0, 1, 4, 8, 20, 62, 63]), r.randint(0, 12)
                reg = f.code[pc] >> 8 & 0xFF if r.random() < 0.6 else r.randrange(min(f.nregs, 256))
                struct.pack_into("<I", data, f.code_at + 4 * pc, reg << 8 | (tag | (kind << 2 if tag == 2 else low << 2 | high << 8)) << 16)
            pc += 1 + (2 if op in image_listing.TWO_WORDS else 1 if op in image_listing.ONE_WORD else 0)
    image.write_bytes(data)


def check(seed: int, snakehead: Path, shvm: Path, tmp: Path, lose: bool, more: str, notes: str) -> tuple[str, str]:
    r = random.Random(seed)
    src = tmp / f"loops_{seed}.py"
    src.write_text(list(EDGES.values())[-1 - seed].strip() + "\n" if seed < 0 else Program(r, seed % 2 == 1, seed % 4 >= 2).text())
    image = src.with_suffix(".shbc")
    made = subprocess.run([str(snakehead), "vm", str(src), "-o", str(image)], capture_output=True, text=True, env=dict(os.environ, SNAKEHEAD_VM_NOTES="1") if notes else None)
    if made.returncode != 0:
        return "refused", made.stderr[-300:]
    if notes == "lies":
        lie(image, r)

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
    for jit, opt in [("1", ""), *([("1,kinds", "")] if notes else []), *((j, o + more + ",lose" * lose) for j, o in MODES)]:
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
    ap.add_argument("--more", default="", help="added to each mode: ,range,look,items say (docs/design/typed-bytecode.md)")
    ap.add_argument("--notes", choices=["true", "lies"], default="", help="images with notes of ranges and kinds; lies: with untrue ones")
    a = ap.parse_args()
    count: dict[str, int] = {}
    with tempfile.TemporaryDirectory() as t, concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        tmp = a.keep or Path(t)
        tmp.mkdir(parents=True, exist_ok=True)
        seeds = [*range(-len(EDGES), 0), *range(a.first, a.first + a.seeds)]   # (below 0: EDGES)
        for seed, (what, why) in zip(seeds, pool.map(lambda s: check(s, a.snakehead, a.shvm, tmp, a.lose, a.more, a.notes), seeds)):
            count[what] = count.get(what, 0) + 1
            if (what == "differs" and not a.lose) or (what == "refused" and (seed < 0 or count[what] == 1)):
                print(f"seed {seed}: {what}: {why}")
    print("vm_opt_test:", ", ".join(f"{n} {k}" for k, n in sorted(count.items())))
    if a.lose:
        return 0 if count.get("differs", 0) > a.seeds // 2 else 1
    return 1 if count.get("differs") or not count.get("ok") else 0


if __name__ == "__main__":
    sys.exit(main())
