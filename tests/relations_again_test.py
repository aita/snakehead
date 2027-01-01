#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""What is proven of a function is the same whether it is asked again after the rewrites or not (Relations.walked).

    python tests/relations_again_test.py [--shard K/N] [-j N] [NAME ...]

The analyses run again where a rewrite of the checked program (docs/design/hir-opt.md) changed something, and a function that is as it was keeps
its proofs. For each program of the tests, as it is and as dynamic code, the generated C++, whose tests of an index are left out by these proofs, is the
same with SNAKEHEAD_RELATIONS_AGAIN=1, where every function is walked again; =verify compares the answers themselves.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
DIRS = ["cases", "vm/cases", "corpus", "infer", "flow", "tested"]
TIMEOUT = 300


def generated(snakehead: Path, file: Path, options: list[str], mode: str) -> tuple[dict[str, str], str]:
    """The files that `snakehead emit cpp` writes, by digest, and what it says."""
    with tempfile.TemporaryDirectory() as out:
        env = {**os.environ, "SNAKEHEAD_RELATIONS_AGAIN": mode}
        try:
            r = subprocess.run([str(snakehead), "emit", "cpp", str(file), "-o", out, *options], capture_output=True, text=True, cwd=ROOT, env=env, timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            return {}, f"more than {TIMEOUT} s"
        files = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in Path(out).iterdir()}
        return files, f"exit {r.returncode}\n{r.stderr}"


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("names", nargs="*", metavar="NAME", help="programs whose path under tests/ has one of these in it (default: all)")
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    args = ap.parse_args()
    snakehead = args.snakehead.resolve()
    programs = [p for d in DIRS for p in sorted((ROOT / "tests" / d).glob("*.py"))]
    if args.names:
        programs = [p for p in programs if any(n in p.relative_to(ROOT / "tests").as_posix() for n in args.names)]

    def one(item: tuple[Path, str]) -> str:
        p, option = item
        options = [option] if option else []
        now, again, verified = (generated(snakehead, p, options, mode) for mode in ("", "1", "verify"))
        name = f"{p.relative_to(ROOT)} {option}"
        if now[1] != again[1]:
            return f"{name}: what is said differs\n--- kept\n{now[1][-800:]}\n--- walked again\n{again[1][-800:]}"
        if now[0] != again[0]:
            return f"{name}: the C++ differs: {', '.join(sorted(n for n in now[0].keys() | again[0].keys() if now[0].get(n) != again[0].get(n)))}"
        return f"{name}: {verified[1][-800:]}" if verified[1] != again[1] else ""

    work = args.shard.of([(p, option) for p in programs for option in ("", "--mode=python")])
    with ThreadPoolExecutor(args.j) as pool:
        failed = [w for w in pool.map(one, work) if w]
    for w in failed:
        print("FAIL", w)
    print(f"{len(work)} programs, {len(failed)} differ")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
