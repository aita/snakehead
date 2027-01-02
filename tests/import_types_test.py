# SPDX-License-Identifier: MIT
"""What a program imports does not change the types of its own code: each program of a list is checked as it is and with
statements at its end that import a module of the standard library and use it, and its own names must have the same types.

    python tests/import_types_test.py [--every N] [--use NAME ...] [--only TEXT] [--jobs N] [--show]

The modules are those whose code names attributes that it computes (argparse, copy, pickle, pprint, dataclasses ...), and some that
bring much code. Three of the uses store by computed names into a class of their own: into what parse_args() fills, by an action, into the class. Of the dynamic programs of tests/cases, tests/flow, tests/corpus and tests/vm/cases a part is asked; --every 1
takes them all, and is for the work on the inference (many minutes).

What a program does must not change, whatever is found of its types: those of KNOWN, whose types an import does change (a name is an Any with
it), are always asked, and run with the import and without, on the VM and compiled to C++. Their output, exit code and exception must be the same, and so
must what the compiler says of them: whether they compile, their warnings, and what typed code that imports one is told of each of its names.
--no-run leaves that out.
"""
from __future__ import annotations

import argparse
import difflib
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
MARK = re.compile(r"^#\s*snakehead:.*\bmode=python\b", re.M)

USES = {
    "argparse": """
import argparse as _use_argparse
_use_parser = _use_argparse.ArgumentParser()
_use_parser.add_argument("--n", type=int, default=3)
print(_use_parser.parse_args([]).n)
""",
    "namespace": """
import argparse as _use_argparse
class _UseNames:
    def __init__(self):
        self.n = 1
_use_parser = _use_argparse.ArgumentParser()
_use_parser.add_argument("--n", type=int)
_use_names = _UseNames()
_use_parser.parse_args(["--n", "3"], namespace=_use_names)
print(_use_names.n)
""",
    "action": """
import argparse as _use_argparse
class _UseUpper(_use_argparse.Action):
    def __init__(self, option_strings, dest, **kwargs):
        super().__init__(option_strings, dest, **kwargs)
    def __call__(self, parser, namespace, values, option_string=None):
        setattr(namespace, self.dest, values.upper())
_use_parser = _use_argparse.ArgumentParser()
_use_parser.add_argument("--n", action=_UseUpper)
print(_use_parser.parse_args(["--n", "a"]).n)
""",
    "class attribute": """
class _UseSizes:
    size = 1
def _use_set(n, v):
    setattr(_UseSizes, n, v)
_use_set("si" + "ze", 2)
print(_UseSizes.size)
""",
    "copy": """
import copy as _use_copy
print(_use_copy.copy([1, 2]))
""",
    "pickle": """
import pickle as _use_pickle
print(_use_pickle.loads(_use_pickle.dumps([1, 2])))
""",
    "pprint": """
import pprint as _use_pprint
_use_pprint.pprint([1, 2])
""",
    "dataclasses": """
import dataclasses as _use_dataclasses
@_use_dataclasses.dataclass
class _UsePoint:
    x: int
    y: int
print(_use_dataclasses.asdict(_UsePoint(1, 2)))
""",
    "functools": """
import functools as _use_functools
print(_use_functools.reduce(lambda a, b: a + b, [1, 2]))
""",
    "json": """
import json as _use_json
print(_use_json.dumps({"a": 1}))
""",
    "random": """
import random as _use_random
print(_use_random.Random(1).random() < 1)
""",
    "tempfile": """
import tempfile as _use_tempfile
print(len(_use_tempfile.gettempdir()) > 0)
""",
    "logging": """
import logging as _use_logging
print(_use_logging.getLevelName(10))
""",
    "subprocess": """
import subprocess as _use_subprocess
print(_use_subprocess.PIPE)
""",
}

# A program whose every name has a type is no dynamic code to the compiler, and one that reads an Any is: the value of an option is one. So a
# program that differs from itself is also compared with itself and statements that read an Any: of an object that the flow of types has no set
# for, and of json's, which is typed code
PLAIN = ["""
from typing import Any
_use_any: Any = object()
print(_use_any.n)
""", """
import json as _use_base
print(_use_base.loads("3").n)
"""]

# The first two do get the classes of a program: pickle may find any by its name and call it, and @dataclass is given a class, which counts as what may lead to
# anything. So they are asked for by --use alone. So are the three that have a class of their own and a setattr() by a computed name: it reaches that class alone,
# but a program with one has no copies of its functions for constants and types (Const_params, Type_copies)
SHARE = ("pickle", "dataclasses", "namespace", "action", "class attribute")
# (the order in which names become Anys: with the import the functions that list(map(f, ...)) is given lose a hint one load later, and a class's with them)
# (shape_bound_builtin_methods: a list whose append is a value keeps its class with the import, copy alone does it, and is an Any without)
# (dynamic_enum_flow: the same with copy and with pprint, which brings it)
KNOWN = {("collected_beneath_dynamic.py", "argparse"), ("dynamic_enum_flow.py", "argparse"), ("dynamic_enum_flow.py", "copy"), ("dynamic_enum_flow.py", "pprint"),
         ("shape_bound_builtin_methods.py", "argparse")}


def types(path: Path, lines: int) -> tuple[bool, list[str]]:
    """What inference says of the first `lines` lines of a program."""
    try:
        r = subprocess.run([str(SNAKEHEAD), "check", "--report=types", "--mode=python", '--config=lints.untyped="off"', path.name], capture_output=True, text=True,
                           encoding="utf-8", errors="replace", cwd=path.parent, timeout=300)
    except subprocess.TimeoutExpired:
        return False, ["more than 300 s"]
    out = []
    for line in r.stdout.splitlines():
        # (a class of the module by the last name that the program has for it)
        line = re.sub(r"\b_use_(?=\w+\.[A-Z])", "", line)
        m = re.match(re.escape(path.name) + r":(\d+): (.*)", line)
        if m and int(m[1]) <= lines and "_use_" not in line and "computes a name" not in line:
            out.append(f"{m[1]}: {m[2]}")
    return r.returncode == 0, out if r.returncode == 0 else [x for x in (r.stdout + r.stderr).splitlines() if "error" in x][:3]


def run(path: Path, *how: str) -> tuple[int, str, list[str]]:
    """What a program does: its exit code, its output, and its error without the places, which the statements at its end do not change."""
    r = subprocess.run([str(SNAKEHEAD), "run", *how, "--mode=python", path.name], capture_output=True, text=True, encoding="utf-8", errors="replace",
                       cwd=path.parent, timeout=600)
    return r.returncode, r.stdout, [x for x in r.stderr.splitlines() if re.match(r"(  )?(File |\w*(Error|Exception)\b)", x)]


def said(path: Path, lines: int) -> list[str]:
    """What the compiler says of the first `lines` lines of a program: its errors and its warnings."""
    r = subprocess.run([str(SNAKEHEAD), "check", "--mode=python", path.name], capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=path.parent,
                       timeout=300)
    found = [(int(m[1]), m[2]) for m in re.finditer(re.escape(path.name) + r":(\d+):(.*)", r.stderr)]
    return [f"exit {r.returncode}", *(f"{line}:{what}" for line, what in found if line <= lines)]


def seen_by_typed_code(path: Path, text: str) -> list[str]:
    """What typed code is told of each function and variable of the program, a module in python mode, that the top of `text` binds: the text of the
    error where it takes one as another type."""
    if not MARK.search(text[:2000]):
        path.write_text("# snakehead: mode=python\n" + path.read_text(encoding="utf-8"), encoding="utf-8")
    out = []
    for name in sorted({m[1] for m in re.finditer(r"^(?:def )?([a-z]\w*)(?=\(.*:$| = )", text, re.M)}):
        user = path.parent / "typed_user.py"
        values = [f"{path.stem}.{name}", *(f"{path.stem}.{name}({', '.join(['1'] * n)})" for n in (0, 1, 2))]
        for v in values:
            user.write_text(f"import {path.stem}\n\nx: complex = {v}\n", encoding="utf-8")
            r = subprocess.run([str(SNAKEHEAD), "check", user.name], capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=path.parent, timeout=300)
            # (with its places, but for those of the module, where the statements are others)
            out.append(f"{v}: {r.returncode} " + " ".join(x for x in r.stderr.splitlines() if x.startswith(user.name)))
    return out


def same_runs(name: str, use: str) -> list[str]:
    """The ways in which the program does something else with the statements of `use` than without."""
    source = next(p for p in programs(1) if p.name == name)
    text = source.read_text(encoding="utf-8")
    bad = []
    with tempfile.TemporaryDirectory() as t:
        alone, beside, only = Path(t) / "alone" / name, Path(t) / "beside" / name, Path(t) / "only" / name
        for p, content in ((alone, text), (beside, text.rstrip("\n") + "\n" + USES[use]), (only, USES[use])):
            p.parent.mkdir()
            p.write_text(content, encoding="utf-8")
        for how in ((), ("--native",)):
            code, out, error = run(alone, *how)
            # (a program that ends with an error does not come to the statements)
            after = run(only, *how)[1] if code == 0 else ""
            if run(beside, *how) != (code, out + after, error):
                bad.append("native" if how else "vm")
        lines = len(text.splitlines())
        if said(alone, lines) != said(beside, lines):
            bad.append("what check says")
        if seen_by_typed_code(alone, text) != seen_by_typed_code(beside, text):
            bad.append("its names in typed code")
    return bad


def programs(step: int) -> list[Path]:
    found = []
    for d in ("tests/cases", "tests/flow", "tests/corpus", "tests/vm/cases"):
        for p in sorted((ROOT / d).glob("*.py")):
            text = p.read_text(encoding="utf-8", errors="replace")
            if not MARK.search(text[:2000]) and d != "tests/flow":
                continue
            # (what ends the program, or is not at the end of its module, leaves no place for the statements)
            if "__future__" in text or "import *" in text:
                continue
            found.append(p)
    return found[::step]


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--every", type=int, default=40, help="each so many of the programs (1: all)")
    ap.add_argument("--use", nargs="+", choices=list(USES), default=[u for u in USES if u not in SHARE])
    ap.add_argument("--only")
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--show", action="store_true", help="what differs, and not only how much")
    ap.add_argument("--no-run", action="store_true", help="the programs of KNOWN are not run")
    a = ap.parse_args()
    todo = [p for p in programs(1 if a.only else a.every) if a.only is None or a.only in p.name]
    bad = refused = 0
    with tempfile.TemporaryDirectory() as t:
        def one(p: Path) -> list[tuple[str, str, list[str]]]:
            where = Path(t) / f"{p.parent.parent.name}_{p.parent.name}_{p.stem}"
            where.mkdir()
            text = p.read_text(encoding="utf-8")
            lines = len(text.splitlines())
            plain = where / p.name
            plain.write_text(text, encoding="utf-8")
            ok, alone = types(plain, lines)
            if not ok:
                return [(p.name, "", alone)]
            with_any: list[list[str]] | None = None
            out = []
            for use in a.use:
                other = where / use
                other.mkdir()
                (other / p.name).write_text(text.rstrip("\n") + "\n" + USES[use], encoding="utf-8")
                fine, now = types(other / p.name, lines)
                if not fine or alone != now:
                    if with_any is None:
                        with_any = []
                        for i, statements in enumerate(PLAIN):
                            again = where / f"any{i}"
                            again.mkdir()
                            (again / p.name).write_text(text.rstrip("\n") + "\n" + statements, encoding="utf-8")
                            ok, found = types(again / p.name, lines)
                            with_any += [found] if ok else []
                    # (one that is refused with any Any beside it is refused here too)
                    if now in with_any or not fine and not with_any:
                        continue
                    if not fine:
                        out.append((p.name, use, ["refused: " + " ".join(now)]))
                        continue
                    was = min([alone, *with_any], key=lambda x: len(set(x) ^ set(now)))
                    out.append((p.name, use, [x for x in difflib.unified_diff(was, now, lineterm="", n=0) if not x.startswith(("---", "+++", "@@"))]))
            return out
        with ThreadPoolExecutor(a.jobs) as pool:
            for found in pool.map(one, todo):
                for name, use, diff in found:
                    if (name, use) in KNOWN:
                        continue
                    if not use:
                        refused += 1
                        print(f"{name} is not taken by itself: {' '.join(diff)[:200]}")
                        continue
                    bad += 1
                    print(f"{name} with {use}: {len(diff)} lines differ")
                    if a.show:
                        print("    " + "\n    ".join(diff[:40]))
    known = [] if a.no_run else sorted(k for k in KNOWN if (a.only is None or a.only in k[0]) and k[1] in a.use)
    with ThreadPoolExecutor(a.jobs) as pool:
        for (name, use), ways in zip(known, pool.map(lambda k: same_runs(*k), known), strict=True):
            for way in ways:
                bad += 1
                print(f"{name} with {use}: does something else ({way})")
    if known:
        print(f"{len(known)} whose types an import changes: run with it and without")
    print(f"{len(todo)} programs, {len(a.use)} uses: {bad} differ, {refused} not taken")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
