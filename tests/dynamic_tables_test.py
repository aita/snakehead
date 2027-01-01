# SPDX-License-Identifier: MIT
"""Typed classes in a program that imports dynamic code: the C++ of their tables compiles.

    python tests/dynamic_tables_test.py [--snakehead PATH] [-j N] [--shard K/N] [FILE ...]

A program with a dynamic module (json, copy) has a table of each of its plain classes, typed ones
too (compiler/ocaml/src/lower/dyn_tables.ml): their fields, methods and constructors, whatever their
types. So each program of tests/cases and tests/corpus that has a class is compiled to C++ with an
import of a dynamic module added, and each generated source is checked by clang (-fsyntax-only).
A program of 300 classes is built and run as well.
"""
from __future__ import annotations

import argparse
import ast
import os
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
INCLUDE = ROOT / "runtime" / "include"
FLAGS = ["-std=c++20", "-DSNAKEHEAD_NO_MODULES", "-fbracket-depth=4096", "-Wno-everything", f"-I{INCLUDE}"]
THREADS = ["-DSNAKEHEAD_THREADS"]   # a program that imports threading (Toolchain)
PROBE = "dynamic_probe"   # the module added
# programs a dynamic module in them changes for a reason of its own: file -> why
NOT_RUN: dict[str, str] = {
    "match_object_sequences.py": "a sequence pattern on an object is refused beside a dynamic module of the program's own",
}


def programs() -> list[Path]:
    files = sorted((ROOT / "tests" / "cases").glob("*.py")) + sorted((ROOT / "tests" / "corpus").glob("*.py"))
    return [f for f in files if any(isinstance(n, ast.ClassDef) for n in ast.walk(ast.parse(f.read_text(encoding="utf-8"))))]


def with_import(source: str) -> str:
    """The program with the import after its docstring and its imports from __future__."""
    line = 0
    for n in ast.parse(source).body:
        if (isinstance(n, ast.Expr) and isinstance(n.value, ast.Constant)) or (isinstance(n, ast.ImportFrom) and n.module == "__future__"):
            line = n.end_lineno or n.lineno
        else:
            break
    lines = source.split("\n")
    # comments there may be options that the compiler reads before the first statement (# env: ..., # snakehead: dynamic)
    after = line
    while after < len(lines) and (not lines[after].strip() or lines[after].startswith("#")):
        after += 1
        if lines[after - 1].startswith("#"):
            line = after
    return "\n".join([*lines[:line], f"import {PROBE}", *lines[line:]])


def uses_threads(file: Path) -> bool:
    return any((isinstance(n, ast.ImportFrom) and (n.module == "threading" or any(a.name == "ThreadPoolExecutor" for a in n.names)))
               or (isinstance(n, ast.Import) and any(a.name == "threading" for a in n.names))
               for n in ast.walk(ast.parse(file.read_text(encoding="utf-8"))))


def check(snakehead: Path, clang: str, pchs: dict[bool, Path], work: Path, file: Path) -> str:
    """What is wrong with the program's C++, or ""."""
    d = work / file.parent.name / file.stem
    threads = uses_threads(file)
    d.mkdir(parents=True)
    (d / file.name).write_text(with_import(file.read_text(encoding="utf-8")), encoding="utf-8")
    (d / f"{PROBE}.py").write_text("# snakehead: dynamic\nx = 1\n", encoding="utf-8")
    env = dict(os.environ, SNAKEHEADPATH=str(file.parent))
    r = subprocess.run([str(snakehead), "emit", "cpp", str(d / file.name), "--config=build.cxx-modules=false", "-X", "no-ast-compare", "-o", str(d / "cpp")],
                       capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL, env=env)
    if r.returncode != 0:
        return f"snakehead emit cpp: {(r.stdout + r.stderr)[-1500:]}"
    for cpp in sorted((d / "cpp").glob("*.cpp")):
        r = subprocess.run([clang, *FLAGS, *(THREADS if threads else []), "-fsyntax-only", "-include-pch", str(pchs[threads]), f"-I{d / 'cpp'}", str(cpp)],
                           capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            return f"{cpp.name}: {r.stderr[:1500]}"
    shutil.rmtree(d)
    return ""


def many_classes(snakehead: Path, work: Path) -> str:
    """What is wrong with a program of more classes than a small table of them holds, built and run, or ""."""
    n = 300
    classes = [f"class C{i}:\n    def __init__(self, v: int) -> None:\n        self.v = v\n" for i in range(n)]
    d = work / "many"
    d.mkdir()
    (d / f"{PROBE}.py").write_text("# snakehead: dynamic\ndef total(xs):\n    print(sum([x.v for x in xs]))\n", encoding="utf-8")
    (d / "many.py").write_text(f"from {PROBE} import total\n\n\n" + "\n\n".join(classes) + "\n\ntotal(["
                               + ", ".join(f"C{i}({i})" for i in range(n)) + "])\n", encoding="utf-8")
    r = subprocess.run([str(snakehead), "run", "--native", str(d / "many.py"), "--build-dir", str(d / "build")],
                       capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL)
    return "" if (r.returncode, r.stdout) == (0, f"{sum(range(n))}\n") else f"exit {r.returncode}: {(r.stdout + r.stderr)[-1500:]}"


def main() -> int:
    ap = argparse.ArgumentParser(description="typed classes beside dynamic code: their tables' C++ compiles")
    ap.add_argument("files", nargs="*", type=Path)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    args = ap.parse_args()
    clang = shutil.which("clang++")
    if clang is None:
        print("skip: no clang++ on PATH")
        return 0
    files = [f.resolve() for f in args.files] or [f for f in args.shard.of(programs()) if f.name not in NOT_RUN]
    failed = 0
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(args.j) as pool:
        work = Path(tmp)
        pchs = {threads: work / f"snakehead{int(threads)}.pch" for threads in (False, True)}
        for threads, pch in pchs.items():
            subprocess.run([clang, *FLAGS, *(THREADS if threads else []), "-x", "c++-header", str(INCLUDE / "snakehead" / "snakehead.hpp"), "-o", str(pch)], check=True)
        for f, problem in zip(files, pool.map(lambda f: check(args.snakehead.resolve(), clang, pchs, work, f), files)):
            if problem:
                failed += 1
                print(f"FAIL {f.relative_to(ROOT) if f.is_relative_to(ROOT) else f}: {problem}")
        if not args.files and args.shard.k == 1 and (problem := many_classes(args.snakehead.resolve(), work)):
            failed += 1
            print(f"FAIL 300 classes: {problem}")
    print(f"{failed} failures" if failed else f"ALL OK: {len(files)} programs with classes compile beside dynamic code")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
