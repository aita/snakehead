# SPDX-License-Identifier: MIT
"""Random programs without hints that mix types on purpose, as dynamic code, against CPython.

    python tests/dynamic_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Each program has two classes, some functions, methods and module variables, and values of several types
(int, float, bool, None, str, objects, functions, dicts, lists that two names share) that reach the same names on some paths.
Every statement that may raise prints the exception's type. Every other seed is a program of two or three modules
instead, whose names keep one type until a few statements mix them: the modules share lists, dicts, tuples and
objects, change them through names of either side, through iterators and through functions that take anything, compare
them with `is` and id(), and print them from each module. The register VM runs each; with --cpp the C++ path
too. A program the compiler refuses is counted, and is a failure only if it says so of a type.
"""

import argparse
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from os import cpu_count
from pathlib import Path
from shutil import which

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

HEAD = '''# snakehead: mode=python
class P:
    def __init__(self, x, y):
        self.x = x
        self.y = y
        self.items = []
        self.link = None

    def add(self, v):
        self.items.append(v)
        return self

    def total(self):
        n = 0
        for v in self.items:
            n = n + v
        return n

    def scale(self, k):
        self.x = self.x * k
        return self.x

    def __repr__(self):
        return "P(%r, %r, %r)" % (self.x, self.y, self.items)


class Q(P):
    def scale(self, k):
        self.y = k
        return self.y

    def only(self, a, b=2):
        return a + b


def attempt(f, *args):
    try:
        return f(*args)
    except Exception as e:
        return type(e).__name__


'''


class Gen:
    def __init__(self, seed: int) -> None:
        self.r = random.Random(seed)
        self.functions: list[tuple[str, int]] = []
        self.globals: list[str] = []

    def constant(self) -> str:
        return self.r.choice(["0", "1", "2", "3", "7", "-1", "0.5", "1.5", "2.0", "True", "False", '"a"', '"bc"', "None", "10**19"])

    def number(self) -> str:
        return self.r.choice(["0", "1", "2", "3", "5", "0.5", "2.0", "True"])

    def expr(self, names: list[str], depth: int = 2) -> str:
        r = self.r
        if depth == 0 or r.random() < 0.3:
            pick = r.random()
            if names and pick < 0.65:
                return r.choice(names)
            return self.constant() if pick < 0.85 else self.number()
        sub = lambda: self.expr(names, depth - 1)  # noqa: E731
        kind = r.randrange(21)
        if kind < 5:
            return f"({sub()} {r.choice(['+', '-', '*', '+', '//', '/', '%'])} {sub()})"
        if kind == 5:
            return f"({sub()} {r.choice(['<', '<=', '==', '!=', '>'])} {sub()})"
        if kind == 16 and names:
            return f"({r.choice(names)} {r.choice(['is', 'is not'])} {r.choice([*names, 'None'])})"
        if kind == 6:
            return f"({sub()} if {sub()} else {sub()})"
        if kind == 7:
            return f"[{', '.join(sub() for _ in range(r.randrange(4)))}]"
        if kind == 8:
            return f"({sub()}, {sub()})"
        if kind == 9 and self.functions:
            name, n = r.choice(self.functions)
            return f"{name}({', '.join(sub() for _ in range(n))})"
        if kind == 10:
            return f"{r.choice(['P', 'Q'])}({sub()}, {sub()})"
        if kind == 11 and names:
            return f"{r.choice(names)}.{r.choice(['x', 'y', 'items', 'link', 'total()', 'z'])}"
        # (CPython looks a method up before the arguments: an argument that raises too would tell)
        if kind == 12 and names:
            return f"{r.choice(names)}.{r.choice(['scale', 'add', 'only'])}({r.choice([*names, self.constant()])})"
        if kind == 13 and names:
            name, key = r.choice(names), r.choice(["0", "1", "-1", "0:2", "'a'", "'b'"])
            return f"({name} if isinstance({name}, dict) else {name}[0:2])" if key == "0:2" else f"{name}[{key}]"
        if kind == 14:
            return f"{r.choice(['len', 'str', 'repr', 'bool', 'int', 'float', 'abs'])}({sub()})"
        if kind == 15:
            return f"({sub()} {r.choice(['and', 'or'])} {sub()})"
        if kind == 17 and self.functions:
            return r.choice([name for name, _ in self.functions])
        if kind == 18:
            return f"(lambda q: {self.expr(['q'], depth - 1)})"
        if kind == 19 and names:
            return f"{r.choice([*names, r.choice(names) + '.' + r.choice(['x', 'y'])])}({r.choice([*names, self.constant()])})"
        if kind == 20:
            return f"{{{', '.join(repr(k) + ': ' + sub() for k in r.sample(['a', 'b', 'c'], r.randrange(1, 4)))}}}"
        return f"(not {sub()})"

    def block(self, names: list[str], own: list[str], depth: int, indent: str) -> list[str]:
        out: list[str] = []
        for _ in range(self.r.randrange(1, 4)):
            out += self.statement(names, own, depth, indent)
        return out

    def statement(self, names: list[str], own: list[str], depth: int, indent: str) -> list[str]:
        r = self.r
        kind = r.randrange(14)
        if kind < 5 or not own:
            fresh = f"v{len(own)}"
            name = fresh if not own or r.random() < 0.4 else r.choice(own)
            line = f"{indent}{name} = {self.expr(names)}"
            if name not in own:
                own.append(name)
            if name not in names:
                names.append(name)
            return [line]
        if kind == 5:
            return [f"{indent}{r.choice(own)} {r.choice(['+=', '-=', '*='])} {self.expr(names, 1)}"]
        if kind == 6:
            name = r.choice(names)   # (a function takes attributes in CPython, not here: docs/differences.md)
            return [f"{indent}if hasattr({name}, 'link'):", f"{indent}    {name}.{r.choice(['x', 'y', 'link', 'items'])} = {self.expr(names, 1)}"]
        if kind == 7:
            return [f"{indent}{r.choice(names)}.append({r.choice([*names, self.constant()])})"]
        if kind == 8:
            return [f"{indent}{r.choice(names)}[{r.choice(['0', '0', repr('a')])}] = {self.expr(names, 1)}"]
        if kind == 9:
            return [f"{indent}print({', '.join(self.expr(names, 1) for _ in range(2))})"]
        if depth == 0:
            return [f"{indent}pass"]
        if kind == 10:
            out = [f"{indent}if {self.expr(names, 1)}:", *self.block(list(names), own, depth - 1, indent + "    ")]
            if r.random() < 0.5:
                out += [f"{indent}else:", *self.block(list(names), own, depth - 1, indent + "    ")]
            return out
        if kind == 11:
            i = f"i{depth}"
            return [f"{indent}for {i} in range({r.randrange(1, 4)}):", *self.block([*names, i], own, depth - 1, indent + "    ")]
        if kind == 12:
            i = f"e{depth}"
            return [f"{indent}for {i} in {r.choice(names)}:", *self.block([*names, i], own, depth - 1, indent + "    ")]
        return [f"{indent}try:", *self.block(list(names), own, depth - 1, indent + "    "),
                f"{indent}except Exception as e:", f"{indent}    print(type(e).__name__)"]

    def program(self) -> str:
        r = self.r
        out = [HEAD]
        for g in range(r.randrange(3)):
            out.append(f"g{g} = {self.constant()}\n")
            self.globals.append(f"g{g}")
        out.append("\n\n")
        for k in range(r.randrange(2, 5)):
            n = r.randrange(1, 4)
            params = [f"p{i}" for i in range(n)]
            names = [*params, *self.globals]
            body = self.block(names, [], 2, "    ")
            body.append(f"    return {self.expr([x for x in names], 1)}")
            out.append(f"def f{k}({', '.join(params)}):\n" + "\n".join(body) + "\n\n\n")
            self.functions.append((f"f{k}", n))
        out.append("def main():\n    p = P(1, 2.5)\n    q = Q(2, 3)\n    xs = [1, 2]\n    ys = xs\n")
        names = ["p", "q", "xs", "ys"]
        for _ in range(r.randrange(4, 9)):
            name, n = r.choice(self.functions)
            out.append(f"    try:\n        print(attempt({name}, {', '.join(self.expr(names, 1) if r.random() < 0.3 else r.choice([*names, self.constant(), self.number()]) for _ in range(n))}))\n    except Exception as e:\n        print(type(e).__name__)\n")
        name, n = r.choice(self.functions)
        out.append(f"    try:\n        print({name}({', '.join(self.constant() for _ in range(n))}))\n    except Exception as e:\n        print(type(e).__name__)\n")
        out.append("    print(p, q, xs, ys, xs is ys)\n\n\nmain()\n")
        return "".join(out)


LIB = '''# snakehead: mode=python
class Box:
    def __init__(self, n):
        self.count = n
        self.xs = [n, n + 1]
        self.rows = [[n], [n + 1]]
        self.pair = (n, n + 1)

    def push(self, v):
        self.xs.append(v)
        return self.xs


nums = [1, 2]
rows = [[1], [2, 3]]
table = {"k": [4], "j": [5]}
pair = (1, 2)
words = ["a", "b"]
total = 0
box = Box(3)
counts: list[int] = [1, 2]
sizes: list[float] = [0.5]


class Held:
    def __init__(self):
        self.ints: list[int] = [4]
        self.all: list[int] = counts


held = Held()


def typed_sum(xs: list[int]) -> int:
    xs.append(1)
    return sum(xs)


def get():
    return nums


def last():
    return rows[-1]


def walk():
    for r in rows:
        yield r


def show(who):
    print(who, nums, rows, table, pair, words, total)
    print(who, box.count, box.xs, box.rows, box.pair)
    print(who, counts, sizes, held.ints, held.all, held.all is counts)


'''

SHARED = '''def first(it):
    return next(it)


def either(a, b, c):
    return a if c else b


def push(l, v):
    l.append(v)
    return l


def same(a, b):
    return a is b


'''


class Shared:
    """Modules that share what they change."""

    def __init__(self, seed: int) -> None:
        self.r = random.Random(seed)
        self.n = 0

    def value(self) -> str:
        return self.r.choice(["7", "8", "9", "7", "8", "0.5", '"t"', "None", "True", "[6]"])

    def items(self) -> str:
        m, r = self.module(), self.r
        return r.choice([f"{m}nums", f"{m}box.xs", f"{m}table['k']", f"{m}rows[0]", f"{m}rows[-1]", f"{m}box.rows[1]", f"{m}get()", f"{m}last()", f"{m}box.push(1)",
                         *self.names, *self.names])

    def rows(self) -> str:
        return self.module() + self.r.choice(["rows", "box.rows"])

    def pair(self) -> str:
        return self.module() + self.r.choice(["pair", "box.pair"])

    def module(self) -> str:
        return self.r.choice(self.modules)

    def iterator(self) -> str:
        rows = self.rows()
        return self.r.choice([f"iter({rows})", f"(y for y in {rows})", f"map(lambda y: y, {rows})", f"reversed({rows})", f"{self.module()}walk()",
                              f"filter(None, {rows})", f"iter({self.module()}table.values())"])

    def fresh(self) -> str:
        self.n += 1
        return f"a{self.n}"

    def statement(self) -> list[str]:
        r = self.r
        kind = r.randrange(18)
        if kind < 2:
            line, name = self.items(), self.fresh()
            self.names.append(name)
            return [f"{name} = {line}"]
        if kind < 5:
            return [f"{self.items()}{r.choice(['.append(' + self.value() + ')', '[0] = ' + self.value(), '.extend([' + self.value() + '])', '.insert(0, 1)', '.reverse()'])}"]
        if kind == 5:
            return [f"for l in [{self.items()}, {r.choice([chr(34) + 's' + chr(34), 'None', self.items()])}]:",
                    "    if l is not None and not isinstance(l, str):", f"        l.append({self.value()})"]
        if kind == 6:
            return [f"push({self.items()}, {self.value()})"]
        if kind == 7:
            name, taken = self.fresh(), r.choice([f"either({self.items()}, {self.value()}, True)", f"either({self.items()}, {self.items()}, {r.randrange(2)})"])
            self.names.append(name)
            return [f"{name} = {taken}"]
        if kind == 8:
            name, it = self.fresh(), self.iterator()
            self.names.append(name)
            return ['print(first(iter("ab")))'] * r.randrange(2) + [f"{name} = first({it})", f"{name}.append({self.value()})"]
        if kind == 9:
            i, it = self.fresh(), r.choice([f"zip({self.rows()}, {self.rows()})", f"enumerate({self.rows()})"])
            return [f"{i} = first({it})", f"{i}[1].append({self.value()})"]
        if kind == 10:
            a, b = r.choice([(self.items(), self.items()), (self.pair(), self.pair()), (self.rows(), self.rows())])
            name = self.fresh()
            return [f"{name} = {a}", f"print({name} is {b}, {name} is {a}, same({name}, {a}), same({a}, {b}), id({name}) == id({a}))"]
        if kind == 11:
            return [f"{self.module()}{r.choice(['box.count', 'box.pair', 'box.xs'])} = {r.choice([self.value(), self.items(), self.pair()])}"]
        if kind == 12:
            return [f"for y in {r.choice([self.iterator(), self.rows()])}:", f"    y.append({self.value()})"]
        if kind == 13:
            pair, items, name = self.pair(), self.items(), self.fresh()   # (one tuple held in two places)
            return [f"{name} = {pair}", f"{items}.append({name})", f"{self.items()}.append({pair})", f"print({items}[-1] is {name}, {items}[-1] is {self.items()}[-1])"]
        if kind >= 16:   # (a list with a hint takes the values of its type alone)
            m, name, n = self.module(), self.fresh(), r.randrange(3, 9)
            ints = r.choice([f"{m}counts", f"{m}held.ints", f"{m}held.all"])
            return [r.choice([
                f"push({ints}, {n})",
                f"{ints}.append({n})",
                f"{name} = either({ints}, None, True)\n{name}[0] = {n}\n{name}.extend([{n}, 1])",
                f"for l in [{ints}, 's']:\n    if not isinstance(l, str):\n        l.insert(1, {n})\n        l.sort()\n        print(len(l), l[-1], {n} in l)",
                f"print({m}typed_sum({ints}), first(iter({ints})), same({ints}, {ints}), {ints} + [{n}])",
                f"{name} = [{ints}, {n}]\n{name}[0].pop()\n{name}[0].reverse()\nprint({name}, {name}[0] is {ints})",
                f"push({m}sizes, {n}.5)",
            ])]
        if kind == 14:
            return [f"print({self.r.randrange(2)} if {self.items()} else 0.5, {self.items()}[0] if {self.r.randrange(2)} else {self.value()})"]
        return [f"print({self.items()}, {self.pair()}, len({self.items()}))"]

    def body(self, modules: list[str]) -> list[str]:
        self.modules, self.names = modules, []
        out: list[str] = []
        for _ in range(self.r.randrange(3, 7)):
            out += ["try:", *("    " + line for s in self.statement() for line in s.split("\n")), "except Exception as e:", "    print(type(e).__name__)"]
        return out

    def program(self) -> dict[str, str]:
        r = self.r
        n = r.randrange(1, 3)
        files: dict[str, str] = {}
        for k in range(n):
            others = [f"lib{j}." for j in range(k)]
            head = "# snakehead: mode=python\n" + "".join(f"import lib{j}\n" for j in range(k))
            steps = "".join(f"def step{i}():\n" + "\n".join("    " + s for s in self.body(["", *others])) + "\n\n\n" for i in range(2))
            files[f"lib{k}.py"] = head + LIB.split("\n", 1)[1] + SHARED + steps
        libs = [f"lib{j}." for j in range(n)]
        # (names the main module imports are the same objects)
        taken = r.sample(["nums", "rows", "box", "get"], r.randrange(3))
        main = "# snakehead: mode=python\n" + "".join(f"import lib{j}\n" for j in range(n)) + "".join(f"from lib0 import {t}\n" for t in taken) + "\n\n" + SHARED
        calls = [f"lib{j}.step{i}()" for j in range(n) for i in range(2)]
        lines: list[str] = []
        for call in r.sample(calls, len(calls)):
            lines += [*self.body(libs), call, *(f"lib{j}.show({j})" for j in range(n)), *(f"print({t})" for t in taken if t in ("nums", "rows"))]
        files["main.py"] = main + "def main():\n" + "\n".join("    " + s for s in lines) + "\n\n\nmain()\n"
        return files


def run(command: list[str], cwd: Path, *, bounded: bool = True) -> tuple[int, str, str]:
    # (a program may loop for ever, and print or grow as it does: its output goes to a file of bounded size)
    limits = ["prlimit", "--fsize=8000000", "--as=4000000000"] if bounded and which("prlimit") else []
    with tempfile.TemporaryFile("w+", encoding="utf-8", errors="replace") as out:
        try:
            r = subprocess.run([*limits, *command], stdout=out, stderr=subprocess.PIPE, text=True, cwd=cwd, timeout=30 if bounded else 300)
        except subprocess.TimeoutExpired:
            return 124, "", "timeout"
        out.seek(0)
        return r.returncode, re.sub(r"0x[0-9a-f]+", "0x", out.read(8_000_000)), r.stderr   # (an object's address)


def one(shvm: Path, seed: int, cpp: bool, keep: Path | None) -> tuple[str, str]:
    """'same', 'refused', 'skipped' (CPython fails, takes too long or recurses) or 'FAIL', and why."""
    files = Shared(seed).program() if seed % 2 else {f"r{seed}.py": Gen(seed).program()}
    main = "main.py" if seed % 2 else f"r{seed}.py"
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        path = d / main
        for name, text in files.items():
            (d / name).write_text(text, encoding="utf-8")
        code, want, _ = run([sys.executable, str(path)], d)
        # (print() writes what comes before the argument whose repr() recurses; here it writes nothing)
        if code or len(want) > 100_000 or "RecursionError" in want:
            return "skipped", ""
        state, why = "same", ""
        for way in ["vm", "build"] if cpp else ["vm"]:
            image = d / "image.shbc"
            code, got, err = run([str(SNAKEHEAD), "build", str(path), *(["--vm", "-o", str(image)] if way == "vm" else ["--build-dir", str(d / "build")])], d, bounded=False)
            if code == 0:
                code, got, err = run([str(shvm), str(image)] if way == "vm" else [str(next((d / "build").glob("*/*.exe")))], d)
            if got == want and code == 0:
                continue
            errors = [x for x in err.splitlines() if "error" in x]
            if code and not got and errors:
                state, why = "refused", errors[-1]
            else:
                state, why = "FAIL", f"{way}: exit {code}, {err.strip().splitlines()[-1:] or ''}"
            if keep:
                (keep / str(seed)).mkdir(exist_ok=True)
                for name, text in files.items():
                    (keep / str(seed) / name).write_text(text, encoding="utf-8")
            break
        return state, why


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seeds", default="0:60")
    parser.add_argument("--cpp", action="store_true")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    a, b = map(int, args.seeds.split(":"))
    if args.keep:
        args.keep.mkdir(parents=True, exist_ok=True)
    built = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
    if built.returncode:
        print("FAIL: shvm does not build")
        return 1
    shvm = Path(built.stdout.strip().splitlines()[-1])
    with ThreadPoolExecutor(cpu_count()) as pool:
        results = list(pool.map(lambda s: one(shvm, s, args.cpp, args.keep), range(a, b)))
    for seed, (state, why) in zip(range(a, b), results, strict=True):
        if state in ("FAIL", "refused"):
            print(f"{state} seed {seed}: {why}")
    count = {s: sum(r[0] == s for r in results) for s in ("same", "refused", "skipped", "FAIL")}
    print(", ".join(f"{n} {s}" for s, n in count.items()))
    return 1 if count["FAIL"] or not count["same"] else 0


if __name__ == "__main__":
    sys.exit(main())
