#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""A module whose C++ is long is written as several sources, and the unions of many classes have names in it
(compiler/ocaml/src/cpp/split.ml, spelling.ml). The programs here are small: the length is lowered for them
(SNAKEHEAD_PART_SIZE), and each must print what CPython prints.

The headers of a large program's modules are precompiled together (Build.program_pch), here too by a lowered limit
(SNAKEHEAD_PROGRAM_PCH_FROM): the unions' program is built so, edited so that a header is another, and built again,
and so after the runtime is another.

    python tests/parts_test.py [--snakehead PATH]"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLASSES = [f"C{i}" for i in range(1, 11)]
UNION = " | ".join(CLASSES)
SHAPES = "from dataclasses import dataclass\n" + "".join(f"\n\n@dataclass(frozen=True)\nclass {c}:\n    n: int\n" for c in CLASSES)
MAIN = f"""from shapes import {", ".join(CLASSES)}


def make(i: int) -> {UNION}:
    return C1(i) if i % 2 == 0 else C10(i)


def text(x: {UNION}) -> str:
    match x:
        case C1(n):
            return f"one {{n}}"
        case C10(n):
            return f"ten {{n}}"
        case _:
            return "?"


def main() -> None:
    xs = [make(i) for i in range(4)]
    seen: dict[{UNION}, int] = {{}}
    for x in xs + [make(1)]:
        seen[x] = seen.get(x, 0) + 1
    print([text(x) for x in xs], list(seen.values()), xs[0] == make(0), xs[0] == xs[1])


main()
"""
# (io calls C functions, which each part declares)
CASES = ["generic_recursion", "std_json_files", "closure_cells"]


def precompiled(snakehead: Path, d: Path, env: dict[str, str]) -> bool:
    """Builds in one directory: with the program's headers precompiled, again unchanged, after an edit of a class, and after one of
    the runtime, whose own precompiled header the program's goes on from (a new version of Snakehead)"""
    env = {**env, "SNAKEHEAD_PROGRAM_PCH_FROM": "1"}
    out, runtime = d / "build" / "precompiled", d / "runtime"
    shutil.copytree(ROOT / "runtime", runtime)
    build = [str(snakehead), "build", "-v", '--config=lints.cpython-may-diff="off"', "-X", f"runtime={runtime}", "--build-dir", str(out), str(d / "unions.py")]
    for step, made in ("first", True), ("unchanged", False), ("edited", True), ("the runtime edited", True):
        if step == "edited":
            (d / "shapes.py").write_text(SHAPES + "\n    def twice(self) -> int:\n        return self.n * 2\n")
        if step == "the runtime edited":
            source = runtime / "src" / "array.cpp"   # (no header: the base is made again, and nothing that the program's reads is another)
            source.write_text(source.read_text(encoding="utf-8") + "\n// another version\n", encoding="utf-8")
        r = subprocess.run(build, capture_output=True, text=True, env=env, cwd=d)
        if r.returncode != 0:
            print(f"FAIL precompiled {step}: build: {r.stderr[-1500:]}")
            return False
        want = subprocess.run([sys.executable, str(d / "unions.py")], capture_output=True, env=env, cwd=d)
        got = subprocess.run([r.stdout.splitlines()[-1]], capture_output=True, cwd=d)
        said = "compile unions-pch.hpp" in r.stdout
        if got.stdout != want.stdout or said != made or not list(out.rglob("unions-pch.pch")):
            print(f"FAIL precompiled {step}: {got.stdout!r} for {want.stdout!r}, the headers {'' if said else 'not '}precompiled")
            return False
    print("ok precompiled headers of the program")
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    env = {**os.environ, "SNAKEHEAD_PART_SIZE": "600", "PYTHONPATH": str(ROOT / "cpython-compat")}
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        (d / "shapes.py").write_text(SHAPES)
        (d / "unions.py").write_text(MAIN)
        for f in [d / "unions.py", *(ROOT / "tests" / "cases" / f"{c}.py" for c in CASES)]:
            out = d / "build" / f.stem
            want = subprocess.run([sys.executable, str(f)], capture_output=True, env=env, cwd=d)
            r = subprocess.run([str(args.snakehead), "build", '--config=lints.cpython-may-diff="off"', "-X", f"runtime={str(ROOT / "runtime")}", "--build-dir", str(out), str(f)],
                               capture_output=True, text=True, env=env, cwd=d)  # fmt: skip
            if r.returncode != 0:
                print(f"FAIL {f.stem}: build: {r.stderr[-1500:]}")
                failed += 1
                continue
            got = subprocess.run([r.stdout.splitlines()[-1]], capture_output=True, cwd=d)
            parts = sorted(p.name for p in out.rglob(f"{f.stem}.*.cpp"))
            named = f.stem != "unions" or any("snk_union_1" in p.read_text() for p in out.rglob("unions*.cpp"))
            ok = got.stdout == want.stdout and got.returncode == want.returncode and parts != [] and named
            print(f"{'ok' if ok else 'FAIL'} {f.stem}: {len(parts) + 1} sources")
            if not ok:
                print(f"  expected {want.stdout!r}\n  got      {got.stdout!r} {got.stderr[-500:]!r}")
                failed += 1
        # (clang's alone)
        failed += not precompiled(args.snakehead, d, env)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
