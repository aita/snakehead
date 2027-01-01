#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""The C++ of a program is the same whatever number its variables and statements begin from.

    python tests/numbers_test.py [--shard K/N] [-j N] [NAME ...]

The compiler numbers them in the order that it checks them in, so an edit of one module moves the numbers of all that come after it. C++ that is
written in the order of a table by such a number would change with it: modules that were not touched would be compiled again, and what is kept of
them from one build to the next could not be used. Each program is written as C++ from two beginnings (SNAKEHEAD_NUMBERS_FROM), and both must be the same.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
DIRS = ["cases", "vm/cases", "corpus", "infer", "modules"]
# (numbers that fall into other buckets of a table of any small size)
BEGINNINGS = ["0", "9973"]


def made(program: Path, start: str) -> tuple[int, dict[str, bytes]]:
    with tempfile.TemporaryDirectory() as out:
        env = {**os.environ, "SNAKEHEAD_NUMBERS_FROM": start, "SNAKEHEAD_STDLIB": str(ROOT / "stdlib")}
        r = subprocess.run([SNAKEHEAD, "emit", "cpp", program, "-o", out], env=env, capture_output=True, check=False, cwd=ROOT)
        return r.returncode, {str(f.relative_to(out)): f.read_bytes() for f in sorted(Path(out).rglob("*")) if f.is_file()}


def differing(program: Path) -> list[str]:
    (a, first), (b, second) = (made(program, start) for start in BEGINNINGS)
    if a != b:
        return [f"the exit code: {a} and {b}"]
    return [n for n in sorted(first.keys() | second.keys()) if first.get(n) != second.get(n)]


def main() -> int:
    p = argparse.ArgumentParser(description=(__doc__ or "").split("\n", 1)[0])
    p.add_argument("names", nargs="*", metavar="NAME", help="programs whose path under tests/ has one of these in it (default: all)")
    shard.add_option(p)
    p.add_argument("-j", type=int, default=os.cpu_count() or 1)
    o = p.parse_args()
    tests = ROOT / "tests"
    programs = o.shard.of([f for d in DIRS for f in sorted((tests / d).rglob("*.py")) if not o.names or any(n in str(f.relative_to(tests)) for n in o.names)])
    bad = 0
    with ThreadPoolExecutor(o.j) as pool:
        for program, files in zip(programs, pool.map(differing, programs)):
            if files:
                bad += 1
                print(f"FAIL {program.relative_to(ROOT)}: {', '.join(files[:4])}")
    print(f"{len(programs)} programs, {bad} whose C++ changes with the numbers")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
