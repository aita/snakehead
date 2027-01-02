# SPDX-License-Identifier: MIT
"""Random programs that read and store attributes by names that they compute, against CPython.

    python tests/computed_reach_random_test.py [--seeds A:B] [--cc] [--keep DIR] [--print SEED]

What getattr(o, n) and setattr(o, n, v) reach is found by the flow of types (docs/design/flow-types.md, 22), and a class that they do not reach
keeps the types of its fields, parameters and results. A store that is missed there is a type too narrow: a TypeError, or another
value, where CPython goes on. So each program has a few classes with fields of one type each, above and below one another, and stores values of
other types into some of them: by whole names and by names that begin with a text, in functions that take any object, through lists, dicts,
other objects' fields and library calls (functools, copy, argparse), by properties and into classes' methods. It reads everything back. The
register VM runs each; --cc builds them in C++ too.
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

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
VALUES = ["1", "2.5", "'s'", "None", "True", "[1]", "(1, 'a')", "{'k': 2}"]
IMPORTS = ["import functools", "import copy", "import argparse", "import pprint"]


def program(seed: int) -> str:
    r = random.Random(seed)
    out = ["# snakehead: mode=python", *r.sample(IMPORTS, r.randint(0, 2)), ""]
    used = set("\n".join(out).split())
    names = ["a_one", "a_two", "b_one", "b_two", "name", "default"]
    classes: list[str] = []
    for i in range(r.randint(2, 4)):
        c = f"C{i}"
        base = r.choice(classes) if classes and r.random() < 0.4 else ""
        fields = r.sample(names, r.randint(2, 4))
        out += [f"class {c}({base}):" if base else f"class {c}:"]
        if r.random() < 0.3:
            out += [f"    {r.choice(names)} = {r.choice(VALUES)}"]
        if r.random() < 0.2 and not base:
            out += [f"    __slots__ = {tuple(names)!r}"] if f"{c}:" == out[-1].split()[-1] else []
        out += ["    def __init__(self, x):"]
        if base:
            out += ["        super().__init__(x)"]
        out += [f"        self.{f} = {r.choice(['x', r.choice(VALUES), 'x'])}" for f in fields]
        for f in ("a_get", "b_get"):
            if r.random() < 0.6:
                out += [f"    def {f}(self, k):", f"        return (show(k), show(getattr(self, {r.choice(fields)!r}, 'none')))"]
        if r.random() < 0.3:
            out += ["    @property", "    def a_prop(self):", f"        return self.{fields[0]}",
                    "    @a_prop.setter", "    def a_prop(self, v):", f"        self.{fields[0]} = v"]
        if r.random() < 0.3:
            out += ["    def put(self, n, v):", f"        setattr(self, {r.choice(['n', repr('a_') + ' + n', 'f' + repr('b_{n}')])}, v)"]
        out += [""]
        classes.append(c)
    out += ["""def show(x):
    return type(x).__name__ if isinstance(x, tuple(ALL)) else x
def every(o):
    return [show(getattr(o, n, "none")) for n in NAMES]
def get(o, n):
    return getattr(o, n, "none")
def get_a(o, n):
    return getattr(o, "a_" + n, "none")
def put(o, n, v):
    setattr(o, n, v)
def put_b(o, n, v):
    setattr(o, "b_%s" % n, v)
def put_name(n):
    return "".join(list(n))
SET = setattr
def tries(f, *a):
    try:
        return show(f(*a))
    except (AttributeError, TypeError) as e:
        return type(e).__name__
""", f"ALL = [{', '.join(classes)}]", f"NAMES = {names!r}", ""]
    objects = []
    for i in range(r.randint(3, 6)):
        out += [f"o{i} = {r.choice(classes)}({r.choice(VALUES)})"]
        objects.append(f"o{i}")
    out += [f"held = [{', '.join(r.sample(objects, 2))}]", f"table = {{'k': {r.choice(objects)}, 'n': 1}}"]
    for _ in range(r.randint(5, 14)):
        o = r.choice([*objects, *objects, "held[0]", "table['k']"])
        v = r.choice([*VALUES, *objects])
        n = r.choice(names)
        out += [r.choice([
            f"tries(put, {o}, {n!r}, {v})", f"tries(put_b, {o}, {r.choice(['one', 'two', 'new'])!r}, {v})",
            f"print(tries(get, {o}, {n!r}), tries(get_a, {o}, 'one'))", f"print(tries(lambda: get_a({o}, 'get')({v!s} if {r.randint(0, 1)} else 3)))",
            f"for n in {tuple(r.sample(names, 2))!r}:\n    tries(setattr, {o}, n, {v})" if False else f"for n in {tuple(r.sample(names, 2))!r}:\n    tries(put, {o}, n, {v})",
            f"for n in {tuple(r.sample(names, 2))!r}:\n    print(show(getattr({o}, n, 0)))",
            f"print(tries(lambda: {o}.put('one', {v})))", f"held.append({o})", f"print([every(x) for x in held][:2])",
            f"print(tries(lambda: {o}.a_get({v})), tries(lambda: {o}.b_get(2)))", f"tries(put, {o}, 'a_prop', {v})",
            f"print(tries(lambda: type({o})({v}).{n}))",
            f"print([x for x in dir({o}) if x in NAMES] == sorted(set(dir({o})) & set(NAMES)))",
            f"for n in dir({o}):\n    if n in NAMES: print(n, show(getattr({o}, n, 0)))",
            f"print([show(x) for x in map(getattr, [{o}, {r.choice(objects)}], [{n!r}] * 2, [0] * 2)])",
            f"tries(SET, {o}, {n!r}, {v})",
            f"tries(lambda: object.__setattr__({o}, {n!r}, {v}))",
            f"tries(lambda: object.__setattr__({o}, {r.choice(['put_name(' + repr(n) + ')', 'NAMES[1]'])}, {v}))",
            f"print(sorted(k for k in vars({r.choice(classes)}) if k in NAMES))",
            f"print(show(globals()[{o.split('[')[0]!r}]) == show({o.split('[')[0]}))",
            f"print(show(globals().get(put_name({r.choice(objects)!r}), 0)))",
            f"globals()['o0'] = {v}; print(show(o0)); o0 = {r.choice(classes)}(1)",
            f"print(every(copy.copy({o})))" if "copy" in used else f"print(every({o}))",
            f"print(show(functools.reduce(get, [{n!r}], {o})))" if "functools" in used else f"print(hasattr({o}, {n!r}))",
            (f"p = argparse.ArgumentParser(); p.add_argument('--a_one', default={r.choice([o, '3'])}, type=int); q = p.parse_args([]); "
             f"print(show(q.a_one), tries(get, q, 'a_one')); {r.choice(['held.append(q)', 'pass'])}") if "argparse" in used else f"print(every({o}))",
        ])]
    out += [f"print({', '.join(f'every({o})' for o in objects)})", "print([every(x) for x in held])"]
    return "\n".join(out) + "\n"


def run(seed: int, where: Path, cc: bool) -> tuple[int, str]:
    path = where / f"computed_{seed}.py"
    path.write_text(program(seed), encoding="utf-8")
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1"}

    def of(cmd: list[str]) -> tuple[int, str, str]:
        p = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=where, env=env, timeout=600)
        return p.returncode, p.stdout, p.stderr
    status, expected, _ = of([sys.executable, str(path)])
    for how in (["run"], ["run", "--native"]) if cc else (["run"],):
        got, text, errors = of([str(SNAKEHEAD), *how, str(path)])
        if "error:" in errors and not text:
            return seed, "refused: " + next(x for x in errors.splitlines() if "error:" in x)
        if text != expected or (got == 0) != (status == 0):
            at = next((i for i, (x, y) in enumerate(zip(text.splitlines(), expected.splitlines())) if x != y), -1)
            lines = (text.splitlines()[at:at + 1], expected.splitlines()[at:at + 1])
            return seed, f"FAIL {' '.join(how)}: line {at + 1}: {lines[0]}, not {lines[1]}; {errors.strip().splitlines()[-1:]}"
    return seed, ""


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--seeds", default="0:120")
    ap.add_argument("--cc", action="store_true")
    ap.add_argument("--keep", type=Path)
    ap.add_argument("--print", type=int)
    a = ap.parse_args()
    if a.print is not None:
        print(program(a.print), end="")
        return 0
    first, last = map(int, a.seeds.split(":"))
    with tempfile.TemporaryDirectory() as t:
        where = a.keep or Path(t)
        where.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            found = [x for x in pool.map(lambda s: run(s, where, a.cc), range(first, last)) if x[1]]
    for seed, why in found:
        print(f"{seed}: {why}")
    failed = [x for x in found if x[1].startswith("FAIL")]
    print(f"{last - first} programs: {len(failed)} fail, {len(found) - len(failed)} refused")
    return bool(failed)


if __name__ == "__main__":
    sys.exit(main())
