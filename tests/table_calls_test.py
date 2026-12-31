# SPDX-License-Identifier: MIT
"""The loops of functions that a program calls by their names, or out of a table in each of its forms, have their quick copies.

    python tests/table_calls_test.py [--snakehead PATH]

The classes and functions are those of tests/cases/dynamic_idle_methods.py, after pyperformance's scimark (sor and lu). Whichever way the
program calls them, the solver has to know the types of what they are given (docs/design/flow-types.md, 12), or the loops over the
arrays are those of dynamic code, 15 to 50 times as slow, with the same output: so the C++ is looked at.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASE = ROOT / "tests" / "cases" / "dynamic_idle_methods.py"
ENDS = {
    "by name": "print(grid(2, 9, 3, Flat), rows(2, 8))\n",
    "with one tuple": "def timed(name, func, *args):\n    print(name, func(2, *args))\n\n\nfor key in TABLE:\n    args = TABLE[key]\n    timed(key, *args)\n",
    "with a starred target": "def timed(name):\n    func, *args = TABLE[name]\n    print(name, func(2, *args))\n\n\nfor key in TABLE:\n    timed(key)\n",
    "with a starred target at the top": "def other(args):\n    return args\n\n\nfor key in TABLE:\n    func, *args = TABLE[key]\n    print(key, func(2, *args))\n",
}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    a = ap.parse_args()
    top = CASE.read_text(encoding="utf-8").partition("\ndef once(")[0]
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        for i, (form, end) in enumerate(ENDS.items()):
            path = Path(tmp) / f"calls{i}.py"
            path.write_text(top + end, encoding="utf-8")
            subprocess.run([sys.executable, "-B", str(path)], check=True, capture_output=True, timeout=60)
            out = subprocess.run([a.snakehead, "emit", "cpp", str(path)], capture_output=True, text=True, timeout=120, cwd=tmp)
            # (relax's inner loop, and factor's)
            copies = len(re.findall(r"_quick_\d+ = 0;", path.with_suffix(".cpp").read_text(encoding="utf-8"))) if out.returncode == 0 else 0
            if out.returncode != 0 or copies < 2:
                bad += 1
                print(f"called {form}: {copies} loops have a quick copy, not 2: {out.stderr[-300:]}")
    print(f"{len(ENDS) - bad} of {len(ENDS)} ways to call have the quick copies")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
