#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""How much `snakehead check` checks again, counted (SNAKEHEAD_CHECK_STATS=1): no clock, so the machine does not matter.

    python tests/check_counts_test.py [--update] [-j N]

Inference takes a program in rounds, and a round that finds one more name to be an Any loads and checks all of it again.
For each program of BOUNDS: the loads of the whole program and the statements checked, its own and the standard library's,
each counted every time. None may pass its bound by a tenth. A change that lowers them by a tenth has its bounds lowered
(--update prints them).

A program that grows: the same classes once, twice and four times, and a function in functions, two and six deep. The loads
stay, and the statements checked grow as the program does.

A program of modules that each run code at their top, 10 and 40 of them: the functions that the check of the order of
initialisation follows (Check.check_init_order) for each module's top grow as the program does.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
# (loads, the program's statements checked, the standard library's)
# (The first load of a program with dynamic code is that of an ordinary one, and what it finds is kept only where the program
# passes it: docs/design/flow-types.md, 9. That is a load more for each of these, and the names that an Any reached are tried once
# more at the end.)
# (re and collections are typed code's until an Any comes to them, which is a load more where one does: Semantic.Std_uses.)
BOUNDS = {
    "tests/cases/dynamic_field_of_base_joined.py": (13, 244, 0),   # (7 and 125 without the copies of its two classes: Class_copies)
    # (18 and 133407 where one error ended in a load with every name of the program an Any: now its names keep their types, and the
    # place of the error is found to be one that no name is left for, docs/design/dynamic-speed.md, 3)
    "tests/cases/dynamic_paths_files.py": (22, 1614, 189274),
    # (twice that where the Any hints that the compiler itself writes for sockets counted as the program's: Bare_hints.writes_any)
    "tests/cases/std_urllib_request.py": (5, 3928, 97160),
    "tests/cases/dynamic_csv_writer.py": (9, 426, 35201),
    "tests/cases/dynamic_program_parser.py": (5, 418, 27176),
    "tests/cases/dynamic_re_lexer.py": (10, 434, 59320),
    "tests/cases/dynamic_sort_calls.py": (10, 3109, 12976),
    "tests/cases/dynamic_list_of_tuples.py": (34, 3603, 0),
    "tests/vm/cases/dynamic_range_past_memory.py": (19, 3103, 0),
    "tests/vm/cases/dynamic_cycles.py": (7, 924, 0),
    "tests/vm/cases/dynamic_library.py": (14, 6190, 7693),   # (one load more: a None may come to a hint, Wider_hints)
    "compiler/python/print_checker_parts.py": (1, 10515, 2624),
}

GROWN = '''
class Node{k}:
    def __init__(self, name, link):
        self.name = name
        self.link = link
        self.items = []
        self.seen = None

    def add(self, x):
        self.items.append(x)
        if self.seen is None:
            self.seen = x
        return self

    def walk(self, f):
        node = self
        while node is not None:
            for x in node.items:
                f(x)
            node = node.link


def use{k}(n):
    out = []
    first = Node{k}("a", None)
    second = Node{k}("b", first)
    for i in range(n):
        first.add(i).add(str(i))
        second.add((i, None))
    second.walk(lambda x: out.append(x))
    return len(out), first.seen, second.seen


print(use{k}(3))
'''


def counts(program: Path) -> tuple[int, int, int]:
    env = {**os.environ, "SNAKEHEAD_CHECK_STATS": "1"}
    r = subprocess.run([str(SNAKEHEAD), "check", "-X", "no-ast-compare", str(program)], capture_output=True, text=True, encoding="utf-8", env=env, cwd=ROOT)
    m = re.search(r"^check: (\d+) loads, .*?program: \d+ statements, (\d+) checked.*?standard library: \d+ statements, (\d+) checked", r.stderr, re.M)
    if r.returncode != 0 or m is None:
        raise SystemExit(f"FAIL {program}: {r.stdout[-1000:]}{r.stderr[-2000:]}")
    return int(m[1]), int(m[2]), int(m[3])


def nested(depth: int) -> str:
    """A def in a def, so deep, each with a statement that makes a field an Any."""
    lines = ["class P:", "    def __init__(self):", "        self.a = None", "        self.n = 0", "", "", "def top(x, q):"]
    for k in range(depth):
        pad = "    " * (k + 1)
        lines += [f"{pad}y{k} = [x]", f"{pad}q.a = y{k}", f"{pad}q.n += len(y{k})", f"{pad}def f{k}(z{k}):"]
    lines += ["    " * (depth + 1) + "q.a = x", "    " * (depth + 1) + f"return z{depth - 1}"]
    lines += ["    " * (k + 1) + f"return f{k}(x)" for k in reversed(range(depth))]
    return "\n".join([*lines, "", "", 'print(top(1, P()), top("a", P()))', ""])


def grown(to: Path) -> list[str]:
    """What is wrong with how the work grows with the program."""
    wrong = []
    found = []
    for n in (1, 2, 4):
        p = to / f"grown{n}.py"
        p.write_text("# snakehead: mode=python\n" + "".join(GROWN.replace("{k}", str(k)) for k in range(n)), encoding="utf-8")
        found.append(counts(p))
    print("a program once, twice and four times:", ", ".join(f"{a} loads and {b} statements" for a, b, _ in found))
    for n, (loads, own, _) in zip((2, 4), found[1:]):
        if loads > found[0][0] + 1:
            wrong.append(f"{n} times the program: {loads} loads, once {found[0][0]}")
        if own > 1.25 * n * found[0][1]:
            wrong.append(f"{n} times the program: {own} statements checked, once {found[0][1]}")
    deep = []
    for n in (2, 6):
        p = to / f"nested{n}.py"
        p.write_text("# snakehead: mode=python\n" + nested(n), encoding="utf-8")
        deep.append(counts(p))
    print("a function two and six deep:", ", ".join(f"{a} loads and {b} statements" for a, b, _ in deep))
    if deep[1][0] > deep[0][0] + 1 or deep[1][1] > 3 * deep[0][1]:
        wrong.append(f"a function six deep: {deep[1][0]} loads and {deep[1][1]} statements checked, two deep {deep[0][0]} and {deep[0][1]}")
    return wrong


MODULE = '''
from core import Base, everything


class Part{k}(Base):
    def go(self, n: int) -> int:
        return self.helped(n) + LIMIT{k}

    def helped(self, n: int) -> int:
        return self.shared(n) + 1


LIMIT{k} = {k}
MADE{k}: list[Base] = [Part{k}()]
everything.append(MADE{k}[0])
SCORE{k} = sum([b.go(1) for b in MADE{k}])
'''
CORE = '''
class Base:
    def go(self, n: int) -> int:
        return self.shared(n)

    def shared(self, n: int) -> int:
        return first(n) + second(n)


def first(n: int) -> int:
    return second(n) * 2


def second(n: int) -> int:
    return n + 1


everything: list[Base] = []
'''


def modules(to: Path) -> list[str]:
    """What is wrong with how the check of the order of initialisation grows with the number of modules: each module's top calls a
    method that every module before it overrides, so that what is followed is the number of modules times the overrides, and
    no more: not again for each set of modules imported by then."""
    found = []
    for n in (10, 40):
        d = to / f"modules{n}"
        d.mkdir()
        (d / "core.py").write_text(CORE.lstrip("\n"), encoding="utf-8")
        for k in range(n):
            (d / f"m{k}.py").write_text(MODULE.lstrip("\n").replace("{k}", str(k)), encoding="utf-8")
        (d / "app.py").write_text("".join(f"import m{k}\n" for k in range(n)) + "\nprint(" + " + ".join(f"m{k}.SCORE{k}" for k in range(n)) + ")\n", encoding="utf-8")
        env = {**os.environ, "SNAKEHEAD_CHECK_STATS": "1"}
        r = subprocess.run([str(SNAKEHEAD), "check", str(d / "app.py")], capture_output=True, text=True, encoding="utf-8", env=env, cwd=ROOT)
        m = re.search(r"(\d+) functions followed for the order of initialisation", r.stderr)
        if r.returncode != 0 or m is None:
            raise SystemExit(f"FAIL {n} modules: {r.stdout[-1000:]}{r.stderr[-2000:]}")
        found.append(int(m[1]) / (n * n))
    print("the order of initialisation of 10 and 40 modules: {:.1f} and {:.1f} functions followed for each two modules".format(*found))
    return [f"40 modules: {found[1]:.1f} functions followed for each two of them, of 10 modules {found[0]:.1f}"] if found[1] > 1.25 * found[0] else []


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--update", action="store_true", help="print the counts as BOUNDS")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    args = ap.parse_args()
    with ThreadPoolExecutor(args.j) as pool:
        found = dict(zip(BOUNDS, pool.map(lambda n: counts(ROOT / n), BOUNDS)))
    failed = []
    for name, now in found.items():
        if args.update:
            print(f'    "{name}": {now},')
        for what, n, bound in zip(("loads", "statements of its own checked", "statements of the standard library checked"), now, BOUNDS[name]):
            if n > bound * 1.1:
                failed.append(f"{name}: {n} {what}, at most {bound}")
            elif n < bound * 0.9 and not args.update:
                print(f"{name}: {n} {what}, fewer than its {bound}: lower the bound (--update)")
    with tempfile.TemporaryDirectory() as tmp:
        failed += grown(Path(tmp)) + modules(Path(tmp))
    for f in failed:
        print("FAIL", f)
    print(f"{len(found)} programs, {len(failed)} counts too high")
    return 1 if failed and not args.update else 0


if __name__ == "__main__":
    sys.exit(main())
