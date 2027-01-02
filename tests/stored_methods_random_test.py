# SPDX-License-Identifier: MIT
"""Random classes of dynamic code whose methods are stored over, against CPython.

    python tests/stored_methods_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Three names, each a def, a function, a lambda, a number, a property or nothing in each class of a small tree, a field that an __init__
sets, or an attribute that an object is given; called and read by self, by a variable whose class is known and by one of any class, with
arguments that store another value under the name (semantic/dynamic.ml, note_stores). The register VM runs each; with --cpp the C++
path too.
"""

from __future__ import annotations

import argparse
import os
import random
import re
import subprocess
import sys
import tempfile
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = (
    ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
)

HEAD = """# snakehead: mode=python
def function(self, x=1):
    return "function", type(self).__name__, x


def many(*a, **k):
    return "many", len(a), sorted(k)


def one(x=1):
    return "one", x if isinstance(x, int) else type(x).__name__


def tries(what):
    try:
        return what()
    except (TypeError, AttributeError) as e:
        return type(e).__name__, str(e)


"""

NAMES = ["m", "n", "p"]

# A seed's program: its text, or that of each of its modules by the file's name
Program = Callable[[int], "str | dict[str, str]"]

# Stores through a `self` that is no object of the class Other: the lines of its method `put`, which stores v under the name N
STORES = [
    ["@staticmethod", "def put(self, v):", "    self.N = v"],
    ["@classmethod", "def put(cls, self, v):", "    self.N = v"],
    ["@staticmethod", "def put(self, v, n='N'[:1]):", "    setattr(self, n, v)"],
    [
        "def put(self, o, v):",
        "    f = lambda self: setattr(self, 'N', v)",
        "    f(o)",
    ],
    ["def put(self, o, v):", "    [setattr(self, 'N', v) for self in [o]]"],
    ["def put(self, o, v):", "    list(setattr(self, 'N', v) for self in [o])"],
    ["def put(self, o, v):", "    for self in [o]:", "        self.N = v"],
    [
        "def put(self, o, v):",
        "    def inner(self):",
        "        self.N = v",
        "",
        "    inner(o)",
    ],
    ["def put(self, o, v):", "    self = o", "    self.N = v"],
]


def a_class(r: random.Random, name: str, base: str | None) -> list[str]:
    out = [f"class {name}({base}):" if base else f"class {name}:"]
    for n in NAMES:
        # (p alone may be a property: one cannot override a method, which is an error)
        kinds = ["function", "many", "lambda", "number", "none", "none"]
        match r.choice([*kinds, *["property" if n == "p" else "def"] * 2]):
            case "def":
                out += [
                    f"    def {n}(self, x=1):",
                    f'        return "{name}.{n}", x',
                    "",
                ]
            case "property":
                out += [
                    "    @property",
                    f"    def {n}(self):",
                    f'        return "{name}.{n}"',
                    "",
                ]
            case "lambda":
                out += [
                    f'    {n} = lambda self: ("{name}.lambda", type(self).__name__)',
                    "",
                ]
            case "number":
                out += [f"    {n} = {r.randint(1, 9)}", ""]
            case "none":
                pass
            case kind:
                out += [f"    {n} = {kind}", ""]
    if r.random() < 0.5:
        out += ["    def __init__(self, k=0):"]
        out += ["        super().__init__()"] if base else []
        out += ["        self.k = k"]
        if r.random() < 0.6:
            test = "if k: " if r.random() < 0.5 else ""
            # (never p: a property without a setter takes none)
            out += [
                f"        {test}self.{r.choice(NAMES[:2])} = {r.choice(['one', 'many', '3'])}"
            ]
        out.append("")
    for n in NAMES:
        if r.random() < 0.5:
            given = r.choice(["", "a", "a + 1", "x=a", "touch(self)"])
            out += [
                f"    def call_{n}(self, a):",
                f'        return self.{n}({given}) if hasattr(self, "{n}") else None',
                "",
            ]
        if r.random() < 0.4:
            out += [
                f"    def read_{n}(self):",
                f"        v = self.{n}",
                "        return v() if callable(v) else v",
                "",
            ]
    return [*out, "    def last(self):", "        return 0", "", ""]


def program(seed: int) -> str:
    r = random.Random(seed)
    out: list[str] = []
    # (or none, for the programs where only an object's own class stores)
    store, stored = r.choice([[], *STORES]), r.choice(NAMES[:2])
    if store:
        out += ["class Other:"]
        out += [f"    {line}".rstrip().replace("N", stored) for line in store]
        out += ["", ""]
    classes: list[str] = []
    for name in "ABCD"[: r.randint(2, 4)]:
        base = r.choice(classes) if classes and r.random() < 0.85 else None
        out += a_class(r, name, base)
        classes.append(name)
    out += [
        "def touch(o):",
        f"    o.{r.choice(NAMES[:2])} = one",
        "    return 7",
        "",
        "",
    ]
    out += ["def of_any(o):"]
    for n in NAMES:
        calls = [f"o.{n}()", f"o.{n}(5)", f"o.call_{n}(2)", f"o.read_{n}()"]
        out += [
            f'    print("{n}", hasattr(o, "{n}"), {", ".join(f"tries(lambda: {c})" for c in calls)})'
        ]
    if r.random() < 0.5:
        out += [f"    print(tries(lambda: o.{r.choice(NAMES)}(touch(o))))"]
    out += ["", ""]
    for c in classes:
        out += [f"def known_{c}():", f"    o = {c}()"]
        call = [
            "    try:",
            "        print(o.{}(4))",
            "    except (TypeError, AttributeError) as e:",
            "        print(e)",
        ]
        for n in NAMES[:2]:
            out += [line.format(n) for line in call]
        out += [
            "    of_any(o)",
            f"    Other{'()' if 'def put(self, o, v):' in store else ''}.put(o, {r.choice(['one', 'many', '1'])})"
            if store
            else f"    o.{r.choice(NAMES[:2])} = {r.choice(['one', 'many', '1'])}",
            "    of_any(o)",
        ]
        out += [line.format(r.choice(NAMES[:2])) for line in call]
        out += ["", "", f"known_{c}()", "", ""]
    return HEAD + "\n".join(out)


# What Snakehead says it does not do yet, in dynamic code, as the program runs: a class's attribute set from outside,
# an object's __dict__ by a computed name or under a property
NOT_YET = re.compile(
    r"^AttributeError: ('\w+' object has no attribute '__dict__'|property '\w+' of '\w+' object has no setter)"
    r"|^TypeError: (removing an attribute through __dict__|setting the attribute '\w+' of the class '\w+' is not supported)",
    re.MULTILINE,
)


def check(
    seed: int, where: Path, cpp: bool, program: Program
) -> tuple[str, str]:
    """(same, skipped or FAIL, why)"""
    text = program(seed)
    source = where / f"random{seed}.py"
    if isinstance(text, dict):  # (several modules: main.py is the program)
        source = where / f"random{seed}" / "main.py"
        source.parent.mkdir(exist_ok=True)
        for name, module in text.items():
            (source.parent / name).write_text(module, encoding="utf-8")
    else:
        source.write_text(text, encoding="utf-8")
    want = subprocess.run(
        [sys.executable, str(source)], check=False, capture_output=True, text=True
    )
    if want.returncode != 0:
        return "skipped", want.stderr[-300:]
    commands = [["run", str(source), "--build-dir", str(where / f"vm{seed}")]]
    if cpp:
        commands.append(["run", "--native", str(source), "--build-dir", str(where / f"out{seed}")])
    for command in commands:
        got = subprocess.run(
            [str(SNAKEHEAD), *command],
            check=False,
            capture_output=True,
            text=True,
            timeout=600,
        )
        refused = re.search(r"\d: error: (.*)", got.stderr)
        if refused and not got.stdout:
            return "skipped", refused[1]
        if (
            got.returncode != 0
            and want.stdout.startswith(got.stdout)
            and (known := NOT_YET.search(got.stderr))
        ):
            return "skipped", known[0]
        if got.stdout != want.stdout:
            pairs = zip(want.stdout.splitlines(), got.stdout.splitlines(), strict=False)
            first = next(
                (f"want {a}\n  got  {b}" for a, b in pairs if a != b), got.stderr[-600:]
            )
            return "FAIL", f"{" ".join(command[:2]) if command[1] == "--native" else "run"}: {first}"
    return "same", ""


def main(program: Program, doc: str | None) -> int:
    parser = argparse.ArgumentParser(
        description=doc, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--seeds", default="0:40")
    parser.add_argument("--cpp", action="store_true")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    first, last = (int(x) for x in args.seeds.split(":"))
    counts = {"same": 0, "skipped": 0, "FAIL": 0}
    with tempfile.TemporaryDirectory() as tmp:
        where = args.keep or Path(tmp)
        where.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            for seed, (result, why) in zip(
                range(first, last),
                pool.map(lambda s: check(s, where, args.cpp, program), range(first, last)),
                strict=True,
            ):
                counts[result] += 1
                if result != "same":
                    print(f"{result} seed {seed}: {why}")
    print(", ".join(f"{n} {what}" for what, n in counts.items()))
    return 1 if counts["FAIL"] or not counts["same"] else 0


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
