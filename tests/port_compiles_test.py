# SPDX-License-Identifier: MIT
"""The parts of the compiler written in Python (compiler/python) are programs that Snakehead compiles: the C++ of each program
there is written, which no C++ compiler reads here.

    python tests/port_compiles_test.py [--snakehead PATH]

What they print is compared with the OCaml parts by the tests of the CI's job `selfhost`, which run them compiled too, but only at night.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PORT = ROOT / "compiler" / "python"


def refused(snakehead: Path, program: Path) -> str:
    """What the compiler says of a program it does not compile; empty: it does."""
    with tempfile.TemporaryDirectory() as out:
        r = subprocess.run([str(snakehead), "emit", "cpp", '--config=lints.cpython-may-diff="off"', str(program), "-o", out], cwd=ROOT, capture_output=True, text=True, encoding="utf-8")
    return "" if r.returncode == 0 else (r.stderr or r.stdout).strip() or f"exit {r.returncode}"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    programs = sorted(p for p in PORT.glob("*.py") if '__name__ == "__main__"' in p.read_text(encoding="utf-8"))
    failed = 0
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for program, error in zip(programs, pool.map(lambda p: refused(args.snakehead.resolve(), p), programs)):
            if error:
                failed += 1
                print(f"FAIL {program.relative_to(ROOT).as_posix()}: {error}")
    print(f"the compiler's port: {len(programs) - failed} of {len(programs)} programs compile")
    return 1 if failed or not programs else 0


if __name__ == "__main__":
    sys.exit(main())
