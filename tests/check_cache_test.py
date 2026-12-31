#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""What `snakehead check` keeps of a program (compiler/ocaml/src/driver/check_cache.ml) changes nothing it says.

    python tests/check_cache_test.py [--shard K/N] [-j N] [NAME ...]

Each program of the tests is checked without the cache, with an empty one, and again from it: the exit code, the errors and
warnings and what is printed are the same three times, and the third is from the cache.

Then a program of several modules, after each of a row of edits: a check with the cache says what one without it does, and it takes nothing
from the cache where something changed. One edit for each kind of question that a check puts to the file system, a compiler and options
that are others, and an entry that is damaged.
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
DIRS = ["cases", "corpus", "infer", "rejects", "warnings", "modules", "cycles"]


def check(exe: Path, cache: Path | None, cwd: Path, *words: str, **more: str) -> tuple[int, bytes, bytes]:
    env = {k: v for k, v in os.environ.items() if not k.startswith("SNAKEHEAD")} | {"SNAKEHEAD_STDLIB": str(ROOT / "stdlib")} | more
    if cache is None:
        env["SNAKEHEAD_NO_CACHE"] = "1"
    else:
        env["SNAKEHEAD_CACHE_DIR"] = str(cache)
    r = subprocess.run([str(exe), "check", "-X", "no-ast-compare", *words], cwd=cwd, env=env, capture_output=True, timeout=300)
    return r.returncode, r.stdout, r.stderr


def entries(cache: Path) -> dict[str, tuple[int, int]]:
    """The entries, each with what tells that it was written anew."""
    return {str(p): (p.stat().st_ino, p.stat().st_mtime_ns) for p in cache.glob("check/*/said")}


def one(exe: Path, program: Path) -> str | None:
    with tempfile.TemporaryDirectory() as tmp:
        name = str(program.relative_to(ROOT))
        plain = check(exe, None, ROOT, name)
        first = check(exe, Path(tmp), ROOT, name)
        made = entries(Path(tmp))
        second = check(exe, Path(tmp), ROOT, name)
        if not plain == first == second:
            return f"{name}: what is said differs\n--- without\n{plain}\n--- first\n{first}\n--- again\n{second}"[:3000]
        if plain[0] in (0, 1) and not made and b"snakehead: error:" not in plain[2]:
            return f"{name}: nothing was kept"
        if entries(Path(tmp)) != made:
            return f"{name}: checked again, with nothing changed"
        return None


MAIN = '''\
import json
import pkg.shapes
from helper import area

try:
    import extra
    has = True
except ImportError:
    has = False


def unused(x):
    return x


print(area(2), json.dumps({"a": 1}), pkg.shapes.sides(4), has)
'''


def edits(exe: Path) -> list[str]:
    wrong: list[str] = []
    with tempfile.TemporaryDirectory() as tmp:
        d, cache, lib = Path(tmp) / "p", Path(tmp) / "cache", Path(tmp) / "stdlib"
        shutil.copytree(ROOT / "stdlib", lib, ignore=shutil.ignore_patterns("__pycache__"))
        (d / "pkg").mkdir(parents=True)
        (d / "main.py").write_text(MAIN)
        (d / "helper.py").write_text("def area(n: int) -> int:\n    return n * n\n")
        (d / "pkg" / "__init__.py").write_text("")
        (d / "pkg" / "shapes.py").write_text("def sides(n: int) -> int:\n    return n\n")
        words, env = ["main.py"], {"SNAKEHEAD_STDLIB": str(lib)}

        def step(what: str, *, new: bool, exe: Path = exe) -> None:
            before = entries(cache)
            with_cache, without = check(exe, cache, d, *words, **env), check(exe, None, d, *words, **env)
            if with_cache != without:
                wrong.append(f"{what}: from the cache {with_cache}, without it {without}")
            if (entries(cache) != before) != new:
                wrong.append(f"{what}: {'taken from the cache' if new else 'checked again'}")

        def write(name: str, text: str) -> None:
            (d / name).write_text(text)

        step("the first check", new=True)
        step("nothing changed", new=False)
        write("helper.py", "def area(n: int) -> str:\n    return n * n\n")
        step("an error in a module", new=True)
        step("the error again", new=False)
        write("helper.py", "def area(n: int) -> int:\n    return n * n * n\n")
        step("a body", new=True)
        write("extra.py", "X = 1\n")
        step("a module that was not there", new=True)
        (d / "extra.py").unlink()
        step("... gone again", new=True)
        write("json.py", "def dumps(x: dict[str, int]) -> int:\n    return len(x)\n")
        step("a file that shadows a standard module", new=True)
        (d / "json.py").unlink()
        (d / "helper").mkdir()
        write("helper/__init__.py", "def area(n: int) -> int:\n    return 0\n")
        step("a package that comes before a module", new=True)
        shutil.rmtree(d / "helper")
        step("the module again", new=True)
        write("snakehead.build", "build(dynamic=True)\n")
        step("a project file", new=True)
        write("snakehead.build", 'warnings(never_called="error")\n')
        step("the project file changed", new=True)
        (d / "snakehead.build").unlink()
        write("main.py", "# snakehead: dynamic\n" + MAIN)
        step("the mode of the first module", new=True)
        write("main.py", MAIN)
        step("back", new=True)
        with (lib / "json" / "__init__.py").open("a") as f:
            f.write("\n\nZ = 1\n")
        step("a standard module", new=True)
        words.append("--pedantic")
        step("an option", new=True)
        words[1] = "--report=effects"
        step("a report", new=True)
        step("the report again", new=False)
        words.pop()
        env["SNAKEHEADPATH"] = str(d / "pkg")
        step("the environment", new=True)
        del env["SNAKEHEADPATH"]
        step("the environment as before", new=False)
        other = Path(tmp) / "other.exe"
        shutil.copy(exe, other)
        other.chmod(0o755)
        with other.open("ab") as f:
            f.write(b"\0")
        step("another compiler", new=True, exe=other)
        for what, change in (("damaged", lambda b: b[:-4] + b"abcd"), ("cut", lambda b: b[: len(b) // 2]), ("empty", lambda b: b"")):
            for p in cache.glob("check/*/said"):
                p.write_bytes(change(p.read_bytes()))
            step(f"an entry that is {what}", new=True)
        for p in cache.glob("check/*/said"):
            p.unlink()
        step("no entry", new=True)
    return wrong


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("names", nargs="*", metavar="NAME", help="programs whose path under tests/ has one of these in it (default: all)")
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    args = ap.parse_args()
    exe = args.snakehead.resolve()
    programs = [p for d in DIRS for p in sorted((ROOT / "tests" / d).rglob("*.py"))]
    programs = args.shard.of([p for p in programs if not args.names or any(n in p.as_posix() for n in args.names)])
    failed = edits(exe) if args.shard.k == 1 else []
    with ThreadPoolExecutor(args.j) as pool:
        failed += [w for w in pool.map(lambda p: one(exe, p), programs) if w]
    for w in failed:
        print("FAIL", w)
    print(f"{len(programs)} programs, {len(failed)} failures")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
