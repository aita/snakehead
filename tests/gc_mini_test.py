# SPDX-License-Identifier: MIT
"""The mini collector's own tests (runtime/tests/gc_mini; docs/design/moving_gc.md).

    python tests/gc_mini_test.py [--cxx CLANG]

Each runtime/tests/gc_mini/test_*.cpp is built with runtime/src/gc/mini.cpp alone and run; it
prints its result and exits 0 when it passes. A test with a line `// gc_mini_test: also FLAGS`
is built and run a second time with those flags too. A test is built with SNAKEHEAD_GC_MINI_NO_GROW
(its arena does not grow when full: most fill it on purpose) unless it has a line
`// gc_mini_test: grows`. They are built at -O0: a test that checks a block
moved must leave no copy of its address in a register the conservative scan would take for a pin.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "runtime"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--cxx", default="clang++")
    a = ap.parse_args()
    flags = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES", "-DSNAKEHEAD_GC_MINI",
             "-DSNAKEHEAD_GC_MINI_ARENA=65536u", f"-I{RUNTIME / 'include'}", "-g", "-O0"]
    failed = 0
    tests = sorted((RUNTIME / "tests" / "gc_mini").glob("test_*.cpp"))
    runs: list[tuple[Path, list[str]]] = []
    for src in tests:
        text = src.read_text(encoding="utf-8")
        base = [] if re.search(r"^// gc_mini_test: grows$", text, re.M) else ["-DSNAKEHEAD_GC_MINI_NO_GROW"]
        runs.append((src, base))
        m = re.search(r"^// gc_mini_test: also (.+)$", text, re.M)
        if m:
            runs.append((src, base + m.group(1).split()))
    with tempfile.TemporaryDirectory() as tmp:
        for i, (src, extra) in enumerate(runs):
            shown = [f for f in extra if f != "-DSNAKEHEAD_GC_MINI_NO_GROW"]
            name = src.name + (f" ({' '.join(shown)})" if shown else "")
            exe = Path(tmp) / f"{src.stem}_{i}"
            r = subprocess.run([a.cxx, *flags, *extra, str(src), str(RUNTIME / "src" / "gc" / "mini.cpp"), "-o", str(exe),
                                "-lpthread"], capture_output=True, text=True)
            if r.returncode != 0:
                print(f"{name}: build failed\n{r.stderr}")
                failed += 1
                continue
            r = subprocess.run([str(exe)], capture_output=True, text=True)
            print(f"{name}: {'ok' if r.returncode == 0 else 'FAILED'}")
            if r.returncode != 0:
                print(r.stdout + r.stderr)
                failed += 1
    print("ALL OK" if failed == 0 else f"{failed} of {len(runs)} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
