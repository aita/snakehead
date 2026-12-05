"""Import cycles (PR 4a): the programs of tests/cycles, each a directory whose modules
import each other, at their tops, inside a function, in a package, through a re-export, a
module importing itself, and inference across a cycle.

For each program P (tests/cycles/D/D.py, or the package tests/cycles/D/D run as `python -m D`):

- `snakehead check P` accepts it (with `--show-inferred`, compared with D/inferred.txt when
  there is one);
- `snakehead cpp P` rejects it, with the import cycle named: the C++ of a cycle comes with
  4b;
- CPython prints D/expected.txt (CPython's order of initialisation: what a compiled program
  will print once 4b builds it), when this Python is 3.14 or later.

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
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    args = ap.parse_args()
    failed = 0
    dirs = sorted(d for d in CYCLES.iterdir() if d.is_dir())
    cpython = sys.version_info >= (3, 14)
    with tempfile.TemporaryDirectory() as tmp:
        for d in dirs:
            path, argv, cwd = program(d)
            rel = path.relative_to(ROOT).as_posix()
            r = subprocess.run([str(args.snakehead.resolve()), "check", "--no-ast-compare", "--show-inferred", rel],
                               capture_output=True, text=True, cwd=ROOT)
            inferred = d / "inferred.txt"
            got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
            if r.returncode != 0:
                print(f"FAIL {d.name} (snakehead check): {r.stderr.strip()}")
                failed += 1
                continue
            if inferred.exists() and got != inferred.read_text(encoding="utf-8"):
                print(f"FAIL {d.name} (--show-inferred): expected\n{inferred.read_text(encoding='utf-8')}got\n{got}")
                failed += 1
                continue
            r = subprocess.run([str(args.snakehead.resolve()), "cpp", rel, "-o", tmp], capture_output=True, text=True, cwd=ROOT)
            if r.returncode == 0 or "error: an import cycle (" not in r.stderr or "4b" not in r.stderr:
                print(f"FAIL {d.name} (snakehead cpp): expected the import cycle rejected\n  got: {r.stderr.strip()}")
                failed += 1
                continue
            if cpython:
                r = subprocess.run([sys.executable, *argv], capture_output=True, text=True, cwd=cwd)
                expected = (d / "expected.txt").read_text(encoding="utf-8")
                if r.returncode != 0 or r.stdout.replace("\r\n", "\n") != expected:
                    print(f"FAIL {d.name} (CPython): expected\n{expected}got\n{r.stdout}{r.stderr}")
                    failed += 1
                    continue
    print(f"{len(dirs) - failed} of {len(dirs)} import cycles checked, rejected by cpp"
          + (", and run by CPython as expected" if cpython else " (CPython older than 3.14: not run)"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
