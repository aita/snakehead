# SPDX-License-Identifier: MIT
"""Import cycles (PR 4a, 4b, 4c): the programs of tests/cycles, each a directory whose modules
import each other, at their tops, inside a function, in a package (among its modules, or with its
__init__.py), through a re-export, three in one cycle, a module importing itself, and inference
across a cycle.

For each program P (tests/cycles/D/D.py, or the package tests/cycles/D/D run as `python -m D`):

- `snakehead check P` accepts it (with `--report=types`, compared with D/inferred.txt when
  there is one);
- `snakehead emit cpp P` writes its C++ (one unit per cycle, PR 4b; a read of a module still
  initialising checked where it runs, PR 4c), or, when D/rejected.txt is there, rejects it with
  that text: what stays a compile-time rejection (a star import of a
  module still initialising);
- CPython prints D/expected.txt (CPython's order of initialisation, which corpus_test compares
  the compiled program with), when this Python is 3.14 or later, the program is not rejected
  and has one (the programs that raise have none: corpus_test compares where they raise).

    python tests/cycles_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CYCLES = ROOT / "tests" / "cycles"


def program(d: Path) -> tuple[Path, list[str], Path]:
    """The program's path for snakehead, CPython's command line and its directory."""
    if (d / d.name).is_dir():
        return d / d.name, ["-m", d.name], d
    return d / f"{d.name}.py", [f"{d.name}.py"], d


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    failed = 0
    dirs = sorted(d for d in CYCLES.iterdir() if d.is_dir())
    cpython = sys.version_info >= (3, 14)
    with tempfile.TemporaryDirectory() as tmp:
        for d in dirs:
            path, argv, cwd = program(d)
            rel = path.relative_to(ROOT).as_posix()
            r = subprocess.run([str(args.snakehead.resolve()), "check", "-X", "no-ast-compare", "--report=types", rel],
                               capture_output=True, text=True, cwd=ROOT)
            inferred = d / "inferred.txt"
            got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
            if r.returncode != 0:
                print(f"FAIL {d.name} (snakehead check): {r.stderr.strip()}")
                failed += 1
                continue
            if inferred.exists() and got != inferred.read_text(encoding="utf-8"):
                print(f"FAIL {d.name} (--report=types): expected\n{inferred.read_text(encoding='utf-8')}got\n{got}")
                failed += 1
                continue
            out = Path(tmp) / d.name
            r = subprocess.run([str(args.snakehead.resolve()), "emit", "cpp", rel, "-o", str(out)], capture_output=True, text=True, cwd=ROOT)
            rejected = d / "rejected.txt"
            if rejected.exists():
                want = rejected.read_text(encoding="utf-8").strip()
                if r.returncode == 0 or want not in r.stderr:
                    print(f"FAIL {d.name} (snakehead emit cpp): expected the rejection\n  {want}\n  got: {r.stderr.strip()}")
                    failed += 1
                continue
            if r.returncode != 0:
                print(f"FAIL {d.name} (snakehead emit cpp): {r.stderr.strip()}")
                failed += 1
                continue
            if cpython and (d / "expected.txt").exists():
                r = subprocess.run([sys.executable, *argv], capture_output=True, text=True, cwd=cwd)
                expected = (d / "expected.txt").read_text(encoding="utf-8")
                if r.returncode != 0 or r.stdout.replace("\r\n", "\n") != expected:
                    print(f"FAIL {d.name} (CPython): expected\n{expected}got\n{r.stdout}{r.stderr}")
                    failed += 1
                    continue
    print(f"{len(dirs) - failed} of {len(dirs)} import cycles checked and written as C++ (or rejected as expected)"
          + (", and run by CPython as expected" if cpython else " (CPython older than 3.14: not run)"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
