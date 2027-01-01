# SPDX-License-Identifier: MIT
"""Makes a failing program small, keeping it a program the compiler accepts and gets wrong alike.

    python tests/fuzz/reduce.py FILE.py --target vm|dev|release [--unit N] [--shvm EXE] [--jobs 4]

Statements are left out, compound statements replaced by their bodies, expressions by a part of
themselves or by a small constant, as long as CPython runs the result, the compiler takes it and
the difference is of the same kind (the same normalised error where one side has an error).
For invalid C++ and an internal error the first error's text is the kind.
"""
from __future__ import annotations

import argparse
import ast
import copy
import re
import subprocess
import sys
import tempfile
import time
import warnings
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from harness import FLAGS, OUTPUT, ROOT, SNAKEHEAD, UNFAIR, Fault, Ran, Result, compare, run, runner

NEW_ERRORS = re.compile(r"NameError|UnboundLocalError|SyntaxError|AttributeError|IndentationError|TypeError|StopIteration")


def normal(text: str) -> str:
    text = re.sub(r"0x[0-9a-f]+|\d+", "N", text)
    return re.sub(r"'[^']*'|\"[^\"]*\"", "S", text)


def kind_of(f: Fault) -> str:
    if f.kind != "diff":
        return f.signature()
    errors = []
    for line in f.text.splitlines()[-2:]:
        m = re.search(r"\b([A-Z]\w*(?:Error|Exception|Oops|StopIteration))\b[: ]*(.*)", line)
        errors.append(normal(m[1] + " " + re.sub(r" at \S+:\d+.*$", "", m[2])) if m else "-")
    return "diff " + " / ".join(errors)


class Reducer:
    def __init__(self, target: str, shvm: str, folder: Path, jobs: int) -> None:
        self.target, self.shvm, self.folder, self.jobs = target, shvm, folder, jobs
        self.want = ""
        self.allowed: set[str] = set()
        self.tries = 0
        self.until = 0.0

    def kinds(self, source: str, folder: Path) -> list[str]:
        """The kinds of fault the program shows, or none if it is no longer a fair one."""
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "p.py").write_text(source)
        # (the compiler first: it is the quickest, and refuses most candidates)
        c = run([str(SNAKEHEAD), *(["build", "--vm", "p.py", "-o", "p.shbc"] if self.target == "vm" else ["emit", "cpp", "p.py", "-o", "cpp"]), *FLAGS],
                folder, 20, limited=False)
        if c.code != 0:
            if "internal error" in c.err or "Fatal error" in c.err or c.code == "timeout":
                return [Fault(self.target, "internal", next((x for x in c.err.splitlines() if "error" in x), "timeout")).signature()]
            return []
        py = run([sys.executable, "p.py"], folder, 5)
        text = py.out + py.err
        if py.code not in (0, 1) or UNFAIR.search(text) or len(py.out) > OUTPUT // 8 or set(NEW_ERRORS.findall(text)) - self.allowed:
            return []
        result = Result()
        got: Ran | None = run([self.shvm, "p.shbc"], folder, 10) if self.target == "vm" else runner(self.target, folder, result, self.shvm)(source)
        faults = result.faults if got is None else compare(py, got, self.target)
        return [kind_of(f) for f in faults]

    def fails(self, source: str, folder: Path) -> bool:
        self.tries += 1
        try:
            return self.want in self.kinds(source, folder)
        except (OSError, UnicodeError, StopIteration):
            return False

    def first(self, candidates: Iterator[str]) -> str | None:
        """The first candidate, about, that still fails."""
        with ThreadPoolExecutor(self.jobs) as pool:
            while True:
                if time.time() > self.until:
                    return None
                batch = [c for _, c in zip(range(self.jobs), candidates)]
                if not batch:
                    return None
                for c, bad in zip(batch, list(pool.map(self.fails, batch, [self.folder / f"r{i}" for i in range(len(batch))]))):
                    if bad:
                        return c

    def reduce(self, source: str) -> str:
        source = ast.unparse(ast.parse(source)) + "\n"
        progress = True
        while progress and time.time() < self.until:
            progress = False
            for step in (drop_parts, drop_statements, unwrap, simplify):
                seen: set[str] = set()
                start = 0
                while time.time() < self.until:
                    texts: list[tuple[int, str]] = []

                    def fresh(source: str = source, start: int = start) -> Iterator[str]:
                        # (from where the last one worked, then around)
                        whole = list(step(ast.parse(source)))
                        for i in list(range(start, len(whole))) + list(range(min(start, len(whole)))):
                            c = whole[i]()
                            if c is not None and c != source and c not in seen:
                                seen.add(c)
                                texts.append((i, c))
                                yield c

                    better = self.first(fresh())
                    if better is None:
                        break
                    start = next(i for i, c in texts if c == better)
                    source, progress = better, True
        return source


def text_of(tree: ast.Module) -> str | None:
    try:
        text = ast.unparse(tree) + "\n"
        with warnings.catch_warnings():
            warnings.simplefilter("error")      # (Snakehead refuses what CPython warns of)
            compile(text, "p.py", "exec")
        return text
    except (SyntaxWarning, SyntaxError, ValueError, TypeError, AttributeError, KeyError, RecursionError):
        return None


def bodies(tree: ast.AST) -> Iterator[tuple[ast.AST, str]]:
    for n in ast.walk(tree):
        for name in ("body", "orelse", "finalbody", "handlers", "cases"):
            if isinstance(getattr(n, name, None), list):
                yield n, name


def drop_parts(tree: ast.Module) -> Iterator:
    """The module without a run of its definitions."""
    size = len(tree.body) // 2
    while size > 0:
        for i in range(0, len(tree.body), size):
            def make(i: int = i, size: int = size) -> str | None:
                return text_of(ast.Module(tree.body[:i] + tree.body[i + size:], []))
            yield make
        size //= 2


def drop_statements(tree: ast.Module) -> Iterator:
    for n, name in bodies(tree):
        for size in (4, 1):
            for i in range(len(getattr(n, name)) - 1, -1, -1):
                def make(n: ast.AST = n, name: str = name, i: int = i, size: int = size) -> str | None:
                    old = getattr(n, name)
                    if size > 1 and i + size > len(old):
                        return None
                    new = old[:i] + old[i + size:]
                    setattr(n, name, new or ([ast.Pass()] if name == "body" and not isinstance(old[0], ast.Pass) else []))
                    text = text_of(tree)
                    setattr(n, name, old)
                    return text
                yield make


def unwrap(tree: ast.Module) -> Iterator:
    """A compound statement replaced by one of its bodies; a class without its bases; a parameter less."""
    for n, name in bodies(tree):
        for i, s in enumerate(getattr(n, name)):
            inner = [b for b in ("body", "orelse", "finalbody") if getattr(s, b, None)]
            parts = [getattr(s, b) for b in inner] if not isinstance(s, ast.FunctionDef | ast.ClassDef) else []
            if isinstance(s, ast.Match):
                parts = [c.body for c in s.cases]
            for part in parts:
                def make(n: ast.AST = n, name: str = name, i: int = i, part: list = part) -> str | None:
                    old = getattr(n, name)
                    setattr(n, name, old[:i] + part + old[i + 1:])
                    text = text_of(tree)
                    setattr(n, name, old)
                    return text
                yield make
    for n in ast.walk(tree):
        if isinstance(n, ast.ClassDef) and n.bases:
            def bare(n: ast.ClassDef = n) -> str | None:
                old, n.bases = n.bases, []
                text = text_of(tree)
                n.bases = old
                return text
            yield bare
        if isinstance(n, ast.FunctionDef):
            for k in range(len(n.args.args)):
                def fewer(n: ast.FunctionDef = n, k: int = k) -> str | None:
                    c = copy.deepcopy(tree)
                    f = next(m for m in ast.walk(c) if isinstance(m, ast.FunctionDef) and m.lineno == n.lineno)
                    at = k - (1 if f.args.args[0].arg == "self" else 0)
                    del f.args.args[k]
                    if len(f.args.defaults) > len(f.args.args):
                        return None
                    for call in ast.walk(c):
                        if isinstance(call, ast.Call) and 0 <= at < len(call.args) and (
                                getattr(call.func, "id", "") == n.name or getattr(call.func, "attr", "") == n.name):
                            del call.args[at]
                    return text_of(c)
                yield fewer


SMALL = ["0", "1", "''", "'a'", "True", "[1]", "None", "0.5"]


def simplify(tree: ast.Module) -> Iterator:
    """An expression replaced by a part of itself or by a small constant; an operand left out."""
    for n in ast.walk(tree):
        for name, value in ast.iter_fields(n):
            if name in ("annotation", "returns", "bases", "decorator_list", "target", "targets", "type", "func", "type_params", "names"):
                if name == "func" and isinstance(value, ast.Attribute) and isinstance(n, ast.Call):
                    pass
                elif not (name == "targets" and isinstance(n, ast.Assign)):
                    continue
            slots = [(value, None)] if isinstance(value, ast.expr) else [(v, i) for i, v in enumerate(value)] if isinstance(value, list) else []
            for v, i in slots:
                if not isinstance(v, ast.expr):
                    continue
                if i is not None and len(value) > 1 and name in ("elts", "values", "args", "ifs"):
                    def fewer(n: ast.AST = n, name: str = name, i: int = i) -> str | None:
                        old = getattr(n, name)
                        keys = getattr(n, "keys", None)
                        setattr(n, name, old[:i] + old[i + 1:])
                        if keys is not None:
                            n.keys = keys[:i] + keys[i + 1:]         # type: ignore[attr-defined]
                        text = text_of(tree)
                        setattr(n, name, old)
                        if keys is not None:
                            n.keys = keys                            # type: ignore[attr-defined]
                        return text
                    yield fewer
                parts: list[ast.expr] = [m for m in ast.walk(v) if isinstance(m, ast.expr) and m is not v][:12]
                if not isinstance(v, ast.Constant) and not isinstance(getattr(v, "ctx", None), ast.Store):
                    parts += [ast.parse(x, mode="eval").body for x in SMALL]
                elif isinstance(v, ast.Constant) and v.value not in (0, 1, "", "a", None):
                    parts += [ast.parse(x, mode="eval").body for x in SMALL[:4]]
                for part in parts:
                    def make(n: ast.AST = n, name: str = name, i: int | None = i, part: ast.expr = part) -> str | None:
                        old = getattr(n, name)
                        setattr(n, name, part if i is None else old[:i] + [part] + old[i + 1:])
                        text = text_of(tree)
                        setattr(n, name, old)
                        return text
                    yield make


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("file", type=Path)
    ap.add_argument("--target", default="vm")
    ap.add_argument("--unit")
    ap.add_argument("--kind", help="reduce for this kind, when the program shows several")
    ap.add_argument("--shvm")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--seconds", type=float, default=300, help="print what is reached by then")
    ap.add_argument("--all", action="store_true", help="once for each kind of fault the program shows")
    opts = ap.parse_args()
    shvm = opts.shvm or subprocess.run([sys.executable, str(ROOT / "runtime/vm/build.py")], capture_output=True, text=True,
                                       check=True).stdout.split()[-1]
    source = opts.file.read_text()
    if opts.unit:
        source = "\n".join(x for x in source.splitlines() if not re.match(r"run\(\d+, u\d+\)$|u\d+\(\)$", x) or x == f"run({opts.unit}, u{opts.unit})") + "\n"
    with tempfile.TemporaryDirectory() as tmp:
        r = Reducer(opts.target, str(Path(shvm).resolve()), Path(tmp), opts.jobs)
        folder = Path(tmp) / "r0"
        folder.mkdir()
        (folder / "p.py").write_text(source)
        first = run([sys.executable, "p.py"], folder, 5)
        r.allowed = set(NEW_ERRORS.findall(first.out + first.err))
        kinds = [opts.kind] if opts.kind else list(dict.fromkeys(r.kinds(source, folder)))
        if not kinds:
            print("the program shows no fault")
            return 2
        for kind in kinds if opts.all else kinds[:1]:
            r.want = kind
            r.until = time.time() + opts.seconds
            small = r.reduce(source)
            print(f"# {opts.file.name} {opts.target}: {kind} ({r.tries} tries)")
            print(small, flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
