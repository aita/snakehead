# SPDX-License-Identifier: MIT
"""Inference that settles records within a run ends, and gives what starting over at each record gives.

    python tests/infer_random_test.py [--snakehead PATH] [-n PROGRAMS] [--seed N] [-j N] [--keep DIR] [--against PATH]

Random small programs without hints, of what waits for a type: lists, dicts and sets that start empty, names, fields
and parameters that start as None, functions that call each other (themselves too), closures, and arguments whose own type is
not known yet where the call is; a third of them dynamic code, with a value of another type here and there. Each, and the programs of ENDED, is checked with `--report=types` as it is and
with SNAKEHEAD_INFER_RESTART=records (Implicit, "records settled within a run"), under a time limit. Where the
reference takes a program, the other must say the same, word for word. (Not =1, which reuses no instances: dynamic code
may get other types so.) One that only the reference refuses must run in CPython.
As many programs of two modules whose functions call each other in circles (tangled) must end, and say the same.
As many programs have records of a module's top (`xs = []` there, read by functions) and fields that take two classes. A program
with many of both must settle them in a few runs (FEW_RUNS), not a run each.
With --against PATH the reference is another compiler, an older one: what changed in both modes shows only so. Where that one has no end, nothing is compared.
"""
from __future__ import annotations

import argparse
import os
import random
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIMIT = 20

# (inference once came to no end on the first three; it gave the last another error)
ENDED = ['''def show(best, k):
    parts = []
    ages = {}
    parts.append(str(k))
    ages["k"] = k
    if best is None:
        return len(parts)
    return len(ages)


def main(xs):
    best = None
    t = 0
    for x in xs:
        t += show(best, x)
        best = x
    return t


print(main([1, 2]))
''', '''def f(n):
    v = []
    w = []
    v.append(1)
    w.append(1)
    return len(v) + len(w)


def g(again):
    x = []
    t = 0
    for i in range(2):
        if i > 0:
            t += f(x[0])
        x.append(1)
    return t


print(g(1))
''', '''def f(n):
    v = {}
    v["a"] = 0
    return n


def g():
    x = []
    if len(x) > 0:
        f(x[0])
    x.append(1)


g()
''', '''def f(xs):
    return len(xs)


v = f([])
r = f([])
print(v, r)
''']

# (two modules, some names of which are not defined; it had no end in either mode)
ENDLESS = ('''from other import ap, C0, fn4, fn3, fn1
def fn0(n):
        v16 = fn2(n - 1, {'c': fn4({})})
def fn2(n, p22):
        return fn2(n - 1, {})
        if n == 5:
            print(C0())
r35 = fn2(fn4({'b': 8}), {})
''', '''def ap(f, x):
    return f(x)
class C0:
    def __init__(self):
        self.f00 = None
    def m00(self):
        if 6 > 2:
                self.f00 = self.m00() + fn1(6, 'c')
                return fn4({})
        return 4
def fn4(p25):
    v28 = g26([p25['b'], fn1(fn4(p25), 'b')])
    if 6 > 2:
        return p25['a']
def fn3(n):
        return fn2(n - 1, {})
def fn1(n, p18):
        return n
        print(fn4({}))
''')


def tangled(r: random.Random) -> tuple[str, str]:
    """A program of two modules, main and other, whose functions call each other in circles: results of such calls and empty containers
    as arguments, dicts read by several keys, statements after a return, fields that a method's own result sets.
    Few of them have types: what is asked is that inference ends, and says what the reference says."""
    fs = [(f"fn{i}", r.choice(["n", "d", "nd", "nx"])) for i in range(r.randrange(3, 6))]
    here = {n: r.randrange(2) for n, _ in fs}

    def expr(names: str, depth: int = 0) -> str:
        k = r.randrange(12)
        if depth > 2 or k < 3:
            return r.choice([str(r.randrange(9)), "'b'", *(["n - 1", "n"] if "n" in names else []), *(["x"] if "x" in names else [])])
        if k == 3:
            return r.choice(["[]", "{}", "None"])
        if k == 4:
            return "{" + f"'{r.choice('abc')}': {expr(names, depth + 1)}" + "}"
        if k == 5:
            return f"[{expr(names, depth + 1)}, {expr(names, depth + 1)}]"
        if k < 8 and "d" in names:
            return f"d['{r.choice('abc')}']"
        if k == 8:
            return f"{expr(names, depth + 1)} + {expr(names, depth + 1)}"
        if k == 9 and depth == 0:
            return "C0().m00()"
        n, ps = r.choice(fs)
        return f"{n}({', '.join((r.choice(['{}', chr(123) + chr(39) + 'b' + chr(39) + ': ' + expr(names, depth + 1) + '}', *(['d'] if 'd' in names else [])]) if p == 'd' else expr(names, depth + 1)) for p in ps)})"

    out: list[list[str]] = [[], []]
    out[1] += ["class C0:", "    def __init__(self):", "        self.f = None", "        self.g = []", "    def m00(self):",
               *(f"        {r.choice([f'self.f = {expr(chr(32))}', f'self.g.append({expr(chr(32))})', 'self.f = self.m00()', 'self.f = self.m00() + 1'])}" for _ in range(r.randrange(1, 4))),
               f"        return {expr(' ')}", "        return 4"]
    for n, ps in fs:
        body = []
        for _ in range(r.randrange(1, 5)):
            k = r.randrange(6)
            e = expr(ps)
            body += ([f"v = {e}"] if k < 2 else [f"return {e}"] if k == 2 else ["if 6 > 2:", f"    return {e}"] if k == 3 else [f"print({e})"] if k == 4
                     else ["w = []", f"w.append({e})", f"w.append({expr(ps)})"])
        out[here[n]] += [f"def {n}({', '.join(ps)}):", *("    " + s for s in body), f"    return {expr(ps)}"]
    names = ["C0", *(n for n, _ in fs if here[n])]
    for _ in range(r.randrange(1, 4)):
        out[0].append(f"r{len(out[0])} = {expr(' ')}")
    back = [n for n, _ in fs if not here[n]]
    return (f"from other import {', '.join(names)}\n" + "\n".join(out[0]) + "\n",
            "\n".join([*out[1], *([f"from main import {', '.join(back)}"] if back and r.randrange(4) == 0 else [])]) + "\n")


class Program:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.dynamic = r.randrange(3) == 0
        self.out: list[str] = []
        self.functions: list[list[bool]] = []   # of f0, f1, ...: whether each parameter may be None
        self.count = 0

    def name(self, kind: str) -> str:
        self.count += 1
        return f"{kind}{self.count}"

    def value(self, ints: list[str]) -> str:
        r = self.r
        k = r.randrange(6)
        if self.dynamic and r.randrange(12) == 0:
            return r.choice(["1.5", "True", "len(str(2.5))"])
        if k < 2 or not ints:
            return str(r.randrange(9))
        if k < 4:
            return r.choice(ints)
        return f"{r.choice(ints)} + {r.randrange(5)}"

    def call(self, ints: list[str], lists: list[str], nones: list[str], f: int | None = None) -> str:
        r = self.r
        f = r.randrange(len(self.functions)) if f is None else f
        args = []
        for none in self.functions[f]:
            k = r.randrange(6)
            args.append("None" if none and k == 0 else r.choice(nones) if none and k < 4 and nones else f"{r.choice(lists)}[0]" if k > 3 and lists else self.value(ints))
        return f"f{f}({', '.join(args)})"

    def body(self, ints: list[str], maybe: list[str], depth: int, own: list[bool] | None) -> list[str]:
        """The statements of a function whose names hold ints ([maybe]: or None)."""
        r = self.r
        ints, maybe = list(ints), list(maybe)
        lists: list[str] = []
        dicts: list[str] = []
        sets: list[str] = []
        code: list[str] = []
        given = set(maybe)   # (parameters: only read)
        for _ in range(r.randrange(3, 9)):
            k = r.randrange(14)
            if k < 2:
                lists.append(self.name("v"))
                code.append(f"{lists[-1]} = []")
            elif k == 2:
                dicts.append(self.name("d"))
                code.append(f"{dicts[-1]} = {{}}")
            elif k == 3:
                sets.append(self.name("s"))
                code.append(f"{sets[-1]} = set()")
            elif k == 4:
                maybe.append(self.name("b"))
                code.append(f"{maybe[-1]} = None")
            elif k < 7 and lists:
                code.append(f"{r.choice(lists)}.append({self.value(ints)})")
            elif k == 7 and dicts:
                code.append(f'{r.choice(dicts)}["{r.choice("abc")}"] = {self.value(ints)}')
            elif k == 8 and sets:
                code.append(f"{r.choice(sets)}.add({self.value(ints)})")
            elif k == 9 and maybe:
                n = r.choice(maybe)
                if n in given or r.randrange(3) == 0:
                    m = self.name("t")
                    code += [f"{m} = 0", f"if {n} is not None:", f"    {m} = {n} + 1"]
                    ints.append(m)
                else:
                    code += [f"for i in range({r.randrange(1, 4)}):", f"    {n} = i + {self.value(ints)}"]
            elif k < 12 and self.functions:
                n = self.name("t")
                call = self.call(ints, lists, maybe)
                if "[0]" in call:
                    # (what the list holds may be said only after the call)
                    held = call[:call.index("[0]")].split("(")[-1].split(", ")[-1]
                    code += [f"{n} = 0", f"for i in range({r.randrange(1, 4)}):", f"    if len({held}) > 0:", f"        {n} += {call}", f"    {held}.append(i)"]
                else:
                    code.append(f"{n} = {call}")
                ints.append(n)
            elif k == 12 and depth == 0:
                n = self.name("g")
                code += [f"def {n}(q):", *("    " + s for s in self.body([*ints, "q"], [], 1, None))]
                m = self.name("t")
                code.append(f"{m} = {n}({self.value(ints)})")
                ints.append(m)
            elif k == 13 and own is not None and not own[0]:
                n = self.name("t")
                rest = "".join(f", {self.value(ints)}" for _ in own[1:])
                code += [f"{n} = 0", "if p0 > 9 and p0 < 12:", f"    {n} = f{len(self.functions)}(p0 - 1{rest})"]
                ints.append(n)
        # (what is never filled has no type)
        for x in r.sample(lists + dicts + sets, len(lists + dicts + sets)):
            code.append(f"{x}.append({self.value(ints)})" if x[0] == "v" else f"{x}.add({self.value(ints)})" if x[0] == "s" else f'{x}["z"] = {self.value(ints)}')
        for x in maybe:
            if x not in given:
                code += ["for i in range(2):", f"    {x} = i"]
        sizes = [f"len({x})" for x in lists + dicts + sets]
        code.append(f"return {' + '.join([self.value(ints), *sizes])}")
        return code

    def text(self) -> str:
        r = self.r
        for f in range(r.randrange(2, 6)):
            none = [r.randrange(3) == 0 for _ in range(r.randrange(1, 4))]
            names = [f"p{i}" for i in range(len(none))]
            self.out.append(f"def f{f}({', '.join(names)}):")
            self.out += ["    " + s for s in self.body([x for x, y in zip(names, none) if not y], [x for x, y in zip(names, none) if y], 0, none)] + ["", ""]
            self.functions.append(none)
        if r.randrange(2):
            self.out += ["class C:", "    def __init__(self, a):", "        self.a = a", "        self.xs = []", "        self.best = None", "",
                         "    def add(self, x):", "        self.xs.append(x)", "        if self.best is None or x > self.best:", "            self.best = x",
                         "        return " + self.call(["x"], [], ["self.best"]), "",
                         "    def size(self):", "        return len(self.xs) + self.a", "", ""]
            made = ["c = C(1)", *(r.choice(["t += c.size()", "t += c.add(t)", "t += c.add(3)"]) for _ in range(3))]
        else:
            made = []
        if r.randrange(2):
            links = ["Link(i, Link(-i, None))", "Link(i, None)", "Link(i, b.last)"]
            steps = [f"b.last = {r.choice(links)}", f"b.links.append({r.choice(links)})", f"b.ages[i] = {self.call(['i'], [], ['b.last.n'] if r.randrange(4) == 0 else [])}", "b.links.append(b.last)",
                     f"n = {r.choice(links)}"]
            self.out += ["class Link:", "    def __init__(self, n, before):", "        self.n = n", "        self.before = before", "", "",
                         "class Board:", "    def __init__(self):", "        self.last = None", "        self.links = []", "        self.ages = {}", "", "",
                         "def link(b, k):", "    for i in range(k):", *("        " + s for s in r.sample(steps, r.randrange(2, 6))), "    return k + len(b.links)", "", ""]
            made += ["b = Board()", "t += link(b, 3)", *(["t += link(Board(), t)"] if r.randrange(2) else [])]
        self.out += ["def main():", "    t = 0", *("    " + s for s in made)]
        for f in r.sample(range(len(self.functions)), len(self.functions)) * r.randrange(1, 3):
            self.out.append(f"    t += {self.call(['t'], [], [], f)}")
        return "\n".join([*(["# snakehead: mode=python"] if self.dynamic else []), *self.out, "    print(t)", "", "", "main()", ""])


def with_top(seed: int) -> str:
    """A program of Program's whose main() is the module's top, with records of the module's own that functions read, and
    a class whose field gets two others with a common base."""
    r = random.Random(seed)
    text = Program(random.Random(seed)).text()
    at = text.index("def main():\n")
    first, *middle, last = [ln[4:] for ln in text[at + 12:text.index("\n\n\nmain()")].split("\n")]
    names = [(f"G{k}", r.choice(["[]", "{}", "None", "set()"])) for k in range(r.randrange(1, 4))]
    fill: list[str] = []
    looks: list[str] = []
    for k, (n, v) in enumerate(names):
        fill += {"[]": [f"{n}.append({r.choice(['1', 't', '2.5'])})"], "{}": [f"{n}['a'] = {r.choice(['1', 't'])}"], "set()": [f"{n}.add(t)"],
                 "None": ["for i in range(2):", f"    {n} = i"]}[v]
        looks += [f"def look{k}(q):", "    return q + " + (f"(0 if {n} is None else {n})" if v == "None" else f"len({n})"), "", ""]
    fill += [f"t += look{k}(1)" for k in range(len(names))]
    if r.randrange(2):
        looks += JOINED.format(k=0).split("\n")
        fill += r.sample(["t += Box0(Left0(t)).get()", "t += Box0(Right0(2)).get()", "t += use0()"], r.randrange(1, 4))
    body = [first, *fill, *middle, last] if r.randrange(2) else [first, *middle, *fill, last]
    return text[:at] + "\n".join([*(f"{n} = {v}" for n, v in names), "", "", *looks, *body, ""])


JOINED = """class Base{k}:
    def __init__(self, v):
        self.v = v


class Left{k}(Base{k}):
    pass


class Right{k}(Base{k}):
    pass


class Box{k}:
    def __init__(self, a):
        self.a = a

    def get(self):
        return self.a.v


def use{k}():
    x = Box{k}(Left{k}(1))
    y = Box{k}(Right{k}(2))
    return x.get() + y.get()

"""
FEW_RUNS = 4


def many_records(n: int) -> str:
    """[n] each of: a list and a None of the module's top, and a field that joins two classes."""
    top = "LOG{k} = []\nBEST{k} = None\n\n\ndef note{k}(x):\n    LOG{k}.append(x)\n    return len(LOG{k})\n\n\nLOG{k}.append(0)\nfor i in range(2):\n    BEST{k} = i\nprint(note{k}(2), use{k}())\n\n\n"
    return "".join(JOINED.format(k=k) + "\n" + top.format(k=k) for k in range(n))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-n", type=int, default=400, help="random programs (default 400)")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--against", type=Path, metavar="PATH", help="the reference: this compiler, and not a mode of the one tested")
    ap.add_argument("--keep", type=Path, help="write the programs that differ there")
    a = ap.parse_args()
    exe = str(a.snakehead.resolve())
    old = str(a.against.resolve()) if a.against else exe
    seeds = range(a.seed, a.seed + a.n)
    single = [(f"ended {i}", (p,)) for i, p in enumerate(ENDED)] + [(f"seed {s}", (Program(random.Random(s)).text(),)) for s in seeds]
    programs: list[tuple[str, tuple[str, ...]]] = single + [("endless", ENDLESS)] + [(f"tangled {s}", tangled(random.Random(s))) for s in seeds] + [(f"top {s}", (with_top(s),)) for s in seeds]

    with tempfile.TemporaryDirectory() as tmp:
        def one(job: tuple[str, tuple[str, ...]]) -> tuple[str | None, bool, bool]:
            """What is wrong, whether the reference takes the program, and whether a record was settled within a run."""
            what, texts = job
            where = Path(tmp) / what.replace(" ", "_")
            where.mkdir()
            file = where / "main.py"
            for name, text in zip(("main.py", "other.py"), texts):
                (where / name).write_text(text, encoding="utf-8")
            said = []
            settled = False
            for restart in (False, True):
                env = {k: v for k, v in os.environ.items() if k != "SNAKEHEAD_INFER_RESTART"}
                env["SNAKEHEAD_INFER_STATS"] = "1"
                if restart and not a.against:
                    env["SNAKEHEAD_INFER_RESTART"] = "records"
                try:
                    r = subprocess.run([old if restart else exe, "check", "-X", "no-ast-compare", "--report=types", file.name], cwd=where, env=env, capture_output=True, text=True, timeout=4 if restart and a.against else LIMIT)
                except subprocess.TimeoutExpired:
                    if restart and a.against:   # (an older one has no end on some)
                        return None, False, False
                    return f"no end in {LIMIT} s" + (" (the reference)" if restart else ""), False, False
                err = r.stderr.splitlines()
                settled = settled or any(ln.startswith("inference:") and ", 0 records" not in ln for ln in err)
                said.append((r.returncode, r.stdout, "\n".join(ln for ln in err if not ln.startswith("inference:"))))
            taken = said[1][0] == 0
            if said[0] == said[1]:
                return None, taken, settled
            if not taken:
                if said[0][0] != 0:
                    return f"another error:\n{said[0][2]}\nand by starting over:\n{said[1][2]}", False, settled
                r = subprocess.run([sys.executable, file.name], cwd=where, capture_output=True, text=True, timeout=LIMIT)
                return None if r.returncode == 0 else f"taken, and refused by starting over:\n{said[1][2]}\nCPython:\n{r.stderr[-400:]}", False, settled
            return f"exit {said[0][0]}:\n{said[0][1]}{said[0][2]}\nand by starting over, exit 0:\n{said[1][1]}{said[1][2]}", True, settled

        failed = taken = settled = 0
        with ThreadPoolExecutor(a.j) as pool:
            for (what, texts), (wrong, ok, some) in zip(programs, pool.map(one, programs)):
                taken += ok
                settled += some
                if wrong is not None:
                    failed += 1
                    print(f"FAIL {what}: {wrong}")
                    if a.keep:
                        shutil.copytree(Path(tmp) / what.replace(" ", "_"), a.keep / what.replace(" ", "_"), dirs_exist_ok=True)
        many = Path(tmp) / "many.py"
        many.write_text(many_records(40), encoding="utf-8")
        said = subprocess.run([exe, "check", "-X", "no-ast-compare", many.name], cwd=tmp, env={**os.environ, "SNAKEHEAD_INFER_STATS": "1"}, capture_output=True, text=True, timeout=LIMIT)
        runs = [int(ln.split()[1]) for ln in said.stderr.splitlines() if ln.startswith("inference:")]
        if said.returncode != 0 or not runs or max(runs) > FEW_RUNS:
            failed += 1
            print(f"FAIL many records of a module's top and joined fields: {runs} runs, not {FEW_RUNS} at most\n{said.stderr}")
    if not a.against and (taken * 4 < len(single) or settled * 3 < len(single)):
        print(f"FAIL {taken} programs are taken and {settled} settle a record within a run, of {len(single)}: too few to say much")
        failed += 1
    print(f"{len(programs)} programs, {taken} taken, {settled} that settle records within a run: {failed} wrong")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
