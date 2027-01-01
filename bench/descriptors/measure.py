# SPDX-License-Identifier: MIT
"""Descriptors against CPython and PyPy: the ns of one turn of each loop of ops.py, the best of several runs in turns.

    python bench/descriptors/measure.py [--runs 5] [--tree DIR] [--json FILE]

PyPy is PYPY or pypy3 on PATH. --tree measures another checkout, its compiler built.
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
SRC = HERE / "ops.py"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--tree", type=Path, default=ROOT)
    ap.add_argument("--json", type=Path)
    a = ap.parse_args()
    originals.check("bench/descriptors/")
    tree = a.tree.resolve()
    snakehead = str(tree / "_build/default/compiler/ocaml/src/cli/main.exe")
    out = tree / "build/descriptors"
    out.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor() as pool:
        list(pool.map(lambda c: subprocess.run(c, check=True, cwd=tree, stdout=subprocess.DEVNULL), [
            [sys.executable, str(tree / "runtime/vm/build.py"), "-o", str(out / "vm")],
            [snakehead, "build", "--vm", str(SRC), "-o", str(out / "ops.shbc")],
            [snakehead, "build", str(SRC), "--cc", "clang", "--release", "--no-debug", "--build-dir", str(out)]]))
    engines = {"CPython": ([sys.executable, str(SRC)], "200000"),
               "VM": ([str(out / "vm/shvm"), str(out / "ops.shbc")], "200000"),
               "C++": ([str(next(out.glob("*-release/ops.exe")))], "1000000")}
    pypy = os.environ.get("PYPY") or shutil.which("pypy3")
    if pypy:
        engines["PyPy"] = ([pypy, str(SRC)], "3000000")
    best: dict[str, dict[str, float]] = {}
    for _ in range(a.runs):
        for e, (cmd, n) in engines.items():
            for line in subprocess.run([*cmd, n], check=True, capture_output=True, text=True).stdout.splitlines():
                name, t = line.split("\t")
                row = best.setdefault(name, {})
                row[e] = min(float(t), row.get(e, 1e9))
    print("| ns a turn | " + " | ".join(engines) + " |\n|---" + "|---:" * len(engines) + "|")
    for name, row in best.items():
        print(f"| {name} | " + " | ".join(f"{row[e]:.1f}" for e in engines) + " |")
    if a.json:
        a.json.write_text(json.dumps(best, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
