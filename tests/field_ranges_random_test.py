# SPDX-License-Identifier: MIT
"""Random classes with int fields, against CPython: the ranges of fields over the whole program
(docs/design/program-ranges.md, Semantic.Field_ranges) and the machine integers they become.

    python tests/field_ranges_random_test.py [--seed S] [--count N] [-j J] [--cc clang|gcc] [--release] [--no-assert] [--stores N]

Each program has a class, a class below it and methods that store into the fields of `self` and of another object,
which may be the same one: sums that a clamp, a mask or a remainder brings back, before or after a call, a loop, a
return or an operation that raises, and some that grow without end; and methods and functions of int parameters, which
call themselves with one more or less. Of every few programs one is dynamic code, which
sets a field by name too, and one runs its methods on a thread. It is built with -X assert-ranges (a store outside the
field's range is a fatal error naming its line) and without, and what it prints must be CPython's. The programs
together must have fields and parameters of both kinds, machine integers and ints. A program that differs is kept in
build/field_ranges_random.

With --stores N, N more programs are not built: CPython runs each, and every value it stores in a field must be in the
range that the compiler found for it, every value a field has where a function is entered in its settled range, and every argument in its parameter's.
"""
from __future__ import annotations

import argparse
import os
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build" / "field_ranges_random"
FIELDS = ["f0", "f1", "f2", "f3", "f4", "f5"]
COUNTERS = ["g0", "g1"]   # (constants stored, added and taken away, and nothing brings them back)
LIMITS = [1, 7, 100, 255, 500, 65535, 2**31 - 1, 2**31, 2**32, 2**53, 2**62 - 1, 2**62, 2**63 - 501, 2**63 - 1]
SMALL = [0, 1, 2, 3, 5, 9, 31, 150]


class Gen:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.lines: list[str] = []
        self.method = 0
        self.names = 0
        self.loops: list[str] = []
        self.given = 0   # (the methods and functions with int parameters made so far)
        # each field's own bound: the clamps of it use it, so that some stay inside it
        # (the fields that may take any value; what is stored in another is made of the others alone, nearly always)
        self.wild = r.sample(FIELDS, 2)
        near = r.random() < 0.25
        self.limit = {f: r.choice(LIMITS if near or f in self.wild else LIMITS[:-5]) for f in FIELDS}

    def put(self, ind: int, s: str) -> None:
        self.lines.append("    " * ind + s)

    def tame_atom(self) -> str:
        k = self.r.randrange(10)
        f = self.r.choice([f for f in FIELDS if f not in self.wild])
        return f"self.{f}" if k < 5 else f"other.{f}" if k == 5 else self.r.choice([*self.loops, "3"]) if k == 6 else str(self.r.choice(SMALL))

    def tame(self) -> str:
        r = self.r
        if r.random() < 0.03:
            return self.expr(1)
        a = self.tame_atom()
        k = r.randrange(7)
        if k == 0:
            return f"abs({a})"
        if k == 1:
            return f"(-{a})" if not a.startswith("-") else a
        if k == 2:
            return f"({self.atom()} {r.choice(['%', '&'])} {r.choice([7, 300, 65535])})"
        if k == 3:
            return f"({a} if {self.cond()} else {self.tame_atom()})"
        if k == 4:
            return f"({a} {r.choice('+-')} {self.tame_atom()})"
        return a

    def atom(self) -> str:
        if self.r.random() < 0.06:
            return f"{self.r.choice(['self', 'other'])}.{self.r.choice(COUNTERS)}"
        k = self.r.randrange(10)
        if k < 5:
            return f"self.{self.r.choice(FIELDS)}"
        if k == 5:
            return f"other.{self.r.choice(FIELDS)}"
        if k == 6:
            return self.r.choice(["x", "n", *self.loops])
        return str(self.r.choice(SMALL)) if k < 9 else str(self.r.choice(LIMITS))

    def expr(self, depth: int) -> str:
        r = self.r
        if depth == 0 or r.random() < 0.25:
            return self.atom()
        a = self.expr(depth - 1)
        k = r.randrange(12)
        if k < 4:
            return f"({a} {r.choice('+-')} {self.expr(depth - 1)})"
        if k == 4:
            return f"({a} * {self.expr(depth - 1)})"
        if k == 5:
            return f"({a} {r.choice(['%', '//'])} {r.choice([2, 7, 300, -5, 65536])})"
        if k == 6:
            return f"({a} & {r.choice([1, 255, 65535, 2**31 - 1])})"
        if k == 7:
            return f"abs({a})"
        if k == 8:
            return f"{r.choice(['min', 'max'])}({a}, {self.expr(depth - 1)})"
        if k == 9:
            return f"(-{a})" if not a.startswith("-") else f"(~{a})"
        if k == 10:
            return f"({a} {r.choice(['^', '|', '>> 3 ^', '<< 2 |'])} {self.expr(depth - 1)})"
        return f"({a} if {self.cond()} else {self.expr(depth - 1)})"

    def cond(self) -> str:
        r = self.r
        one = f"{self.atom()} {r.choice(['<', '<=', '>', '>=', '==', '!='])} {self.atom()}"
        k = r.randrange(6)
        return f"({one} {r.choice(['and', 'or'])} {self.atom()} < {r.choice(LIMITS)})" if k == 0 else f"(not {one})" if k == 1 else one

    def call(self) -> str | None:
        """A method made before this one, of self or of the other object."""
        if self.given and (self.method == 0 or self.r.random() < 0.5):
            return self.gives(self.r.randrange(self.given), str(self.r.randint(0, 3)))
        if self.method == 0:
            return None
        o, p = self.r.choice([("self", "other"), ("other", "self"), ("self", "self")])
        return f"{o}.m{self.r.randrange(self.method)}({p}, {self.atom()})"

    def gives(self, k: int, d: str) -> str:
        """A call of the method q or the function h of the number: its parameters have the ranges of what is given here."""
        r = self.r
        a, b = (r.choice([self.tame(), self.tame(), self.tame_atom(), str(r.choice(SMALL)), self.atom()]) for _ in range(2))
        rest = "" if r.random() < 0.2 else f", {b}" if r.random() < 0.7 else f", b={b}"
        return f"h{k}({d}, {a}{rest})" if k % 2 else f"{r.choice(['self', 'other'])}.q{k}({r.choice(['self', 'other'])}, {d}, {a}{rest})"

    def takes(self, ind: int, k: int, int_: str, node: str, value: str) -> None:
        """A method or a function of int parameters, which calls itself with one more or less, or with another value."""
        r = self.r
        first = "" if k % 2 else f"self, other{node}, "
        self.put(ind, f"def {'h' if k % 2 else 'q'}{k}({first}d{int_}, a{int_}, b{int_}{' = ' if int_ else '='}{r.choice([0, 5, -7, 2**20])}){value}:")
        self.put(ind + 1, r.choice(["x = a", "x = b", "x = a % 1009"]))
        again = f"{r.choice(['a - 1', 'a + 1', 'a', 'b', 'a + 256', 'a - 257', '(a * 3) % 1000'])}, {r.choice(['b', 'b + 2', 'a', 'a - 1', 'b & 255'])}"
        self.put(ind + 1, r.choice(["if d > 0:", "if d != 0:", "if 0 < d < 9:"]))
        self.put(ind + 2, f"x = {'' if k % 2 else 'self.'}{'h' if k % 2 else 'q'}{k}({'' if k % 2 else 'other, '}d - 1, {again})")
        if not k % 2:
            self.put(ind + 1, "n = d")
            self.put(ind + 1, f"p{node} = other")
            self.loops += ["a", "b"]
            tame = [f for f in FIELDS if f not in self.wild]
            self.put(ind + 1, f"self.{r.choice(self.wild if r.random() < 0.7 else tame)} = {r.choice(['a', 'b', 'a - 1', 'a - b'])}")
            self.moved(ind + 1, leaves=False)
            self.loops = self.loops[:-2]
        for _ in range(r.randint(0, 2)):
            self.put(ind + 1, f"if {r.choice('ab')} {r.choice(['<', '>=', '=='])} {r.choice([*SMALL, *LIMITS])}:")
            self.put(ind + 2, f"x = x - {r.choice(['a', 'b', '1'])}")
        self.put(ind + 1, f"return x {r.choice('+-')} {r.choice(['a', 'b', 'a * b', 'b // 3', '1'])}")
        self.given = k + 1

    def back(self, ind: int, o: str, f: str) -> None:
        """What brings a field back inside its bound."""
        m, r = self.limit[f], self.r
        k = r.randrange(6)
        if k == 0:
            self.put(ind, f"{o}.{f} = min({o}.{f}, {m})")
            self.put(ind, f"{o}.{f} = max({o}.{f}, {r.choice([0, -m])})")
        elif k == 1:
            self.put(ind, f"{o}.{f} {r.choice(['%=', '&='])} {m}")
        elif k == 2:
            self.put(ind, f"if {o}.{f} > {m} or {o}.{f} < -{m}:")
            self.put(ind + 1, f"{o}.{f} = {r.choice([0, 1, m])}")
        else:
            self.put(ind, f"if {o}.{f} > {m}:")
            self.put(ind + 1, f"{o}.{f} = {m}")
            self.put(ind, f"{r.choice(['if', 'if', 'elif'])} {o}.{f} < {(low := r.choice([0, -m]))}:")
            self.put(ind + 1, f"{o}.{f} = {low}")

    def moved(self, ind: int, leaves: bool = True) -> None:
        """A field changed, and brought back at once, later, or never."""
        r = self.r
        f = r.choice(FIELDS)
        o = r.choices(["self", "other", "p"], [6, 2, 2])[0]   # (p: a local, which is self or the other)
        if r.random() < 0.15:
            self.put(ind, f"{o}.{r.choice(COUNTERS)} {r.choice(['+=', '+=', '-=', '='])} {r.choice([1, 1, 2, 200, 256, '-3'])}")
            return
        k = r.randrange(5)
        wild = f in self.wild
        if k < 3:
            # (by its own bound: a second time before it is back is past what one statement gives it)
            by = self.expr(1) if wild else str(self.limit[f]) if r.random() < 0.5 else self.tame()
            self.put(ind, f"{o}.{f} {r.choice(['+=', '+=', '-='])} {by}")
        elif k == 3:
            self.put(ind, f"{o}.{f} = {self.expr(2) if wild else self.tame()}")
        else:
            self.put(ind, f"x = {o}.{f} {r.choice('+-')} {self.atom() if wild else self.tame_atom()}")
            self.put(ind, f"{o}.{f} = x")
        k = r.randrange(16 if wild else 40)
        c = self.call()
        if k == 0 and c is not None:
            self.put(ind, f"x = {c}")
        elif k == 1 and leaves:
            self.put(ind, f"if {self.cond()}:")
            self.put(ind + 1, r.choice(["return x", "return self.f0", "raise ValueError(n)"]))
        elif k == 2:
            self.put(ind, f"x = {self.atom()} // {self.atom()}")   # (which may raise, before the field is back)
        elif k == 4:
            self.put(ind, r.choice(["p = other", "p = self"]))
        elif k == 3 or (k < 8 and wild):
            return
        self.back(ind, o, f)

    def block(self, ind: int, depth: int) -> None:
        r = self.r
        for _ in range(r.randint(1, 3)):
            k = r.randrange(16)
            if k < 7 or depth == 0:
                self.moved(ind)
            elif k == 7:
                f = r.choice(FIELDS)
                self.put(ind, f"self.{f} = {self.expr(2)} {r.choice(['%', '&'])} {self.limit[f]}")
            elif k == 8:
                f, g = r.sample(self.wild if r.random() < 0.3 else [f for f in FIELDS if f not in self.wild], 2)
                self.put(ind, f"self.{f}, self.{g} = self.{g}, self.{f}")
            elif k == 9 and (c := self.call()) is not None:
                self.put(ind, f"x = {self.atom()} if {self.cond()} else {c} + {self.atom()}")
            elif k == 10:
                self.put(ind, "try:")
                self.block(ind + 1, depth - 1)
                self.put(ind, "except (ZeroDivisionError, ValueError):")
                self.block(ind + 1, depth - 1)
                if r.random() < 0.4:
                    self.put(ind, "finally:")
                    self.moved(ind + 1, leaves=False)
            elif k in (11, 12):
                self.names += 1
                i = f"i{self.names}"
                if k == 11:
                    self.put(ind, f"for {i} in range({r.randint(1, 4)}):")
                    self.loops.append(i)
                else:
                    self.put(ind, f"{i} = 0")
                    self.put(ind, f"while {i} < 3 and {self.cond()}:")
                    self.put(ind + 1, f"{i} += 1")
                self.block(ind + 1, depth - 1)
                if r.random() < 0.3:
                    self.put(ind + 1, f"if {self.cond()}:")
                    self.put(ind + 2, r.choice(["break", "continue"]))
                if k == 11:
                    self.loops.pop()
            elif k == 13:
                self.put(ind, f"x = {self.expr(2)} % 1000003")
                self.put(ind, f"p = {r.choice(['self', 'other'])}")
            else:
                self.put(ind, f"if {self.cond()}:")
                self.block(ind + 1, depth - 1)
                if r.random() < 0.6:
                    self.put(ind, "else:")
                    self.block(ind + 1, depth - 1)

    def program(self, methods: int, dynamic: bool, threads: bool) -> str:
        r = self.r
        int_, node, none = ("", "", "") if dynamic else (": int", ': "Node"', " -> None")
        value = "" if dynamic else " -> int"
        if dynamic:
            self.put(0, "# snakehead: mode=python")
        if threads:
            self.put(0, "from threading import Thread")
        self.put(0, "class Node:")
        functions: list[str] = []
        self.put(1, f"def __init__(self){none}:")
        for f in FIELDS:
            self.put(2, f"self.{f} = {r.choice([0, 1, -1, r.choice(SMALL), self.limit[f]])}")
        for g in COUNTERS:
            self.put(2, f"self.{g} = {r.choice([0, 0, 1, -1, 2**32, -(2**47)])}")
        cut = r.randint(1, methods)
        over = r.sample(range(cut), cut)
        for k in range(r.randint(0, 4)):
            before = len(self.lines)
            self.takes(0 if k % 2 else 1, k, int_, node, value)
            if k % 2:
                functions += self.lines[before:]
                del self.lines[before:]
        for k in range(methods):
            self.method = k
            if k == cut:
                self.put(0, "class Below(Node):")
                self.put(1, f"def __init__(self){none}:")
                self.put(2, "super().__init__()")
                self.put(2, f"self.{r.choice(FIELDS)} = {r.choice(SMALL)}")
            if k >= cut and over and r.random() < 0.5:   # (a method of the class above, overridden: it calls those before that one)
                self.method = over.pop()
                self.put(1, f"def m{self.method}(self, other{node}, n{int_}){value}:")
            else:
                self.put(1, f"def m{k}(self, other{node}, n{int_}){value}:")
            self.put(2, "x = n % 1009")
            self.put(2, f"p{node} = {r.choice(['self', 'other'])}")
            self.block(2, 2)
            self.put(2, f"return x + {self.atom()}")
        known = sorted(set(re.findall(r"^    def (m\d+)", "\n".join(self.lines), re.M)), key=lambda m: int(m[1:]))
        text = "\n".join(self.lines)
        above = set(re.findall(r"^    def (m\d+)", text.split("class Below")[0], re.M))
        # (a call of a method that only the class below has, or none has: of the first instead)
        text = re.sub(r"\b(self|other)\.(m\d+)\(", lambda m: m[0] if m[2] in above else f"{m[1]}.m0(", text)
        self.lines = [text, *functions]
        self.put(0, f"def show(o{node}){none}:")
        self.put(1, "print(" + ", ".join(f"o.{f}" for f in FIELDS + COUNTERS) + ")")
        for f in FIELDS:   # (no value may grow without end)
            self.put(1, f"if abs(o.{f}) > 10**60:")
            self.put(2, f"o.{f} = 1")
        self.put(0, f"def run(a{node}, b{node}{(', c' if dynamic else ', c: Below') if 'class Below' in text else ''}){none}:")
        self.put(1, f"for n in {r.sample([0, 1, 3, 77, 2**31, 2**62, -5, -(2**63) - 9], 5)} * 3:")
        for m in known:
            targets = ["a", "b"] if m in above else []
            if "class Below" in text:
                targets.append("c")
            for t in targets:
                self.put(2, "try:")
                self.put(3, f"print({t!r}, {m!r}, n, {t}.{m}({r.choice(['a', 'b'])}, n))")
                self.put(2, "except (ZeroDivisionError, ValueError) as e:")
                self.put(3, "print(type(e).__name__)")
                self.put(2, f"show({t})")
        self.put(0, "a = Node()")
        self.put(0, "b = Node()")
        if dynamic:
            self.put(0, f'setattr(b, "{r.choice(FIELDS)}", {r.choice(LIMITS)})')
        given = "a, b, Below()" if "class Below" in text else "a, b"
        if threads:
            self.put(0, f"t = Thread(target=run, args=({given}))")
            self.put(0, "t.start()")
            self.put(0, "t.join()")
        else:
            self.put(0, f"run({given})")
        return "\n".join(self.lines) + "\n"


# Run by CPython before a program's text, with the ranges found: name -> (settled low and high, held low and high)
WATCH = """import sys
RANGES = {ranges}
def wrong(what, name, v, frame):
    print("OUTSIDE", what, name, v, "line", frame.f_lineno, file=sys.stderr)
    sys.exit(3)
class Watched:
    def __setattr__(self, name, v):
        if name in RANGES and not RANGES[name][2] <= v <= RANGES[name][3]:
            wrong("held", name, v, sys._getframe(1))
        object.__setattr__(self, name, v)
PARAMS = {params}
def entered(frame, event, arg):
    if event == "call":
        for name in ("d", "a", "b"):
            lo, hi = PARAMS.get(frame.f_code.co_name + "." + name, (0, 0))
            if (lo, hi) != (0, 0) and not lo <= frame.f_locals[name] <= hi:
                wrong("given", name, frame.f_locals[name], frame.f_back)
    if event == "call" and "self" in frame.f_locals and frame.f_code.co_name != "__setattr__":
        for o in (frame.f_locals["self"], frame.f_locals.get("other")):
            for name, (lo, hi, _, _) in RANGES.items():
                v = getattr(o, name, 0)
                if o is not None and not lo <= v <= hi:
                    wrong("settled", name, v, frame.f_back)
"""


parameters = [0]   # (those with a range, of all programs)
narrower: list[tuple[int, int]] = []   # of each program's fields with a range, those whose range less one at its upper end is found wrong


def outside(args: argparse.Namespace, build: Path, seeds: range) -> tuple[list[str], int]:
    """The programs of [seeds] that store or show a value outside the ranges found, and how many fields have one."""
    listed = []
    for seed in seeds:
        src = build / f"s{seed}.py"
        src.write_text(program(seed, args.methods), encoding="utf-8")
        doc = src.with_suffix(".json")
        r = subprocess.run([str(args.snakehead), "emit", "hir", "-X", "no-relations", '--config=lints.always-raises="off"', str(src), "-o", str(doc)], capture_output=True, text=True, check=False)
        if r.returncode != 0:
            return [f"seed {seed}: {r.stderr[-600:]}"], 0
        listed.append(f"{doc} {src.with_suffix('.found')}\n")
    jobs = build / f"list{seeds.start}"
    jobs.write_text("".join(listed), encoding="utf-8")
    subprocess.run([str(args.analyses), str(jobs)], check=True)
    failed = []
    fields = 0
    # the table as a checker reads it: every store inside its field's range, and a store left out of the walk is missed
    jobs.write_text("".join(line.replace(".found\n", ".fields\n") for line in listed), encoding="utf-8")
    subprocess.run([str(args.analyses), "--fields", str(jobs)], check=True)
    for seed in seeds:
        said = (build / f"s{seed}.fields").read_text(encoding="utf-8")
        n = re.search(r"^table: (\d+) fields, \d+ stores, 0 outside$", said, re.M)
        controls = re.search(r"^controls: (\d+) narrower found, (\d+) overlooked found$", said, re.M)
        if n is None or controls is None or controls[2] != n[1]:
            failed.append(f"seed {seed}: {said[:200]}")
        else:
            narrower.append((int(controls[1]), int(n[1])))
            (build / f"s{seed}.fields").unlink()
    for seed in seeds:
        src = build / f"s{seed}.py"
        found = src.with_suffix(".found").read_text(encoding="utf-8")
        ranges = {}
        for name, *bounds in re.findall(r"^field s\d+\.Node\.(f\d): \[(.*), (.*)\]; \[(.*), (.*)\]$", found, re.M):
            ranges[name] = tuple(eval(b) for b in bounds)   # (2**62 - 1)
        for name, *bounds in re.findall(r"^counter s\d+\.Node\.(g\d): \[(.*), (.*)\]$", found, re.M):
            ranges[name] = tuple(eval(b) for b in bounds) * 2
        params = {f"{f}.{n}": tuple(eval(b) for b in bounds) for f, n, *bounds in re.findall(r"^param s\d+\.(?:Node\.)?(\w+)\((\w+)\): \[(.*), (.*)\]", found, re.M)}
        fields += len(ranges)
        parameters[0] += len(params)
        text = src.read_text(encoding="utf-8").replace("class Node:", "class Node(Watched):", 1)
        watched = src.with_suffix(".watched.py")
        start = "import threading\nthreading.setprofile(entered)\nsys.setprofile(entered)\n" if ranges or params else ""
        watched.write_text(WATCH.replace("{ranges}", repr(ranges)).replace("{params}", repr(params)) + start + text, encoding="utf-8")
        r = subprocess.run([sys.executable, str(watched)], capture_output=True, text=True, timeout=60, check=False)
        if r.returncode != 0 or "OUTSIDE" in r.stderr:
            failed.append(f"seed {seed}: {watched}\n    {r.stderr[-600:]}")
        else:
            for p in (src, watched, src.with_suffix(".json"), src.with_suffix(".found")):
                p.unlink()
    return failed, fields


def program(seed: int, methods: int) -> str:
    return Gen(random.Random(seed)).program(methods, dynamic=seed % 4 == 0, threads=seed % 7 == 0)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20)
    ap.add_argument("--methods", type=int, default=6)
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--stores", type=int, default=0, metavar="N", help="check the stores of N more programs, which are not built")
    ap.add_argument("--analyses", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "tests" / "analyses" / "analyses.exe")
    ap.add_argument("--no-assert", action="store_true", help="only the build without --assert-ranges")
    args = ap.parse_args()
    require_oracle("field_ranges_random_test")
    build = BUILD / f"{args.cc.split('=')[0]}{'-release' if args.release else ''}"
    build.mkdir(parents=True, exist_ok=True)
    kinds = {"std::int64_t": 0, "Int": 0}
    taken = dict(kinds)   # (of the parameters)

    def one(slot: int, seed: int) -> str | None:
        src = build / f"c{seed}.py"
        src.write_text(program(seed, args.methods), encoding="utf-8")
        want = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, timeout=60, check=False)
        if want.returncode != 0:
            return f"seed {seed}: CPython fails\n{want.stderr[-600:]}"
        for flags in ([] if args.no_assert else [["-X", "assert-ranges"]]) + [["--release"] if args.release else []]:
            out = build / f"out{slot}{''.join(flags)}"
            b = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "--build-dir", str(out), "-j", "1", '--config=lints.always-raises="off"', *flags],
                               capture_output=True, text=True, check=False)
            if b.returncode != 0:
                return f"seed {seed} {flags}: not built\n{b.stderr[-1500:]}"
            r = subprocess.run([b.stdout.split()[-1]], capture_output=True, text=True, timeout=60, check=False)
            if r.stdout != want.stdout or r.returncode != want.returncode:
                pairs = zip(want.stdout.splitlines() + ["(end)"], r.stdout.splitlines() + ["(end)"])
                a, c = next(((x, y) for x, y in pairs if x != y), ("", ""))
                return f"seed {seed} {flags}: {src}\n    CPython   {a}\n    Snakehead {c}\n    {r.stderr[-600:]}"
        for header in out.rglob(f"c{seed}.hpp"):
            for ty in re.findall(r"\b[hq]\d\(.*\b(std::int64_t|Int) a\b", header.read_text(encoding="utf-8")):
                taken[ty] += 1
            for ty in re.findall(r"^    (std::int64_t|Int) [fg]\d\{\};", header.read_text(encoding="utf-8"), re.M):
                kinds[ty] += 1
        src.unlink()
        return None

    slots: list[int] = list(range(args.jobs))

    def with_slot(seed: int) -> str | None:
        slot = slots.pop()   # (a build directory each: a build locks its own)
        try:
            return one(slot, seed)
        finally:
            slots.append(slot)

    failed = 0
    with ThreadPoolExecutor(args.jobs) as pool:
        for why in pool.map(with_slot, range(args.seed, args.seed + args.count)):
            if why is not None:
                failed += 1
                print("FAIL", why, flush=True)
        first = args.seed + args.count
        parts = [range(k, min(k + 25, first + args.stores)) for k in range(first, first + args.stores, 25)]
        fields = 0
        for whys, n in pool.map(lambda part: outside(args, build, part), parts):
            fields += n
            failed += len(whys)
            for why in whys:
                print("FAIL", why, flush=True)
        if args.stores:
            print(f"the stores of {args.stores} programs: {fields} fields and {parameters[0]} parameters with a range; less one at the upper end, {sum(n for n, _ in narrower)} of {sum(n for _, n in narrower)} are found wrong")
    if not failed and args.count >= 10 and 0 in [*kinds.values(), *taken.values()]:
        failed = 1
        print("FAIL the programs have fields or parameters of one kind only")
    print(f"{failed} failed" if failed else f"All equal: {args.count} programs, seeds from {args.seed}; {kinds['std::int64_t']} fields are machine integers, {kinds['Int']} are ints; of the parameters {taken['std::int64_t']} and {taken['Int']}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
