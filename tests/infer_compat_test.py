# SPDX-License-Identifier: MIT
"""Programs without hints, or with few, whose result type inference makes another than CPython's.

    python tests/infer_compat_test.py [--cpp] [NAME...]

Each program of tests/infer_compat says in its first line in which modes it differs now ("# differs: typed dynamic"; typed:
as it is, dynamic: with --mode=python), and in the second how. Each is run by CPython 3.14 (`python3.14`, or this Python if it
is one) and by the register VM, or with --cpp compiled. The test fails where one differs that is not said to, and where
one that is said to agrees: the line is then to be changed, the program to go to tests/cases when none is left.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from shutil import which

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"


def differs(case: Path, mode: str, cpp: bool) -> bool:
    python = sys.executable if sys.version_info[:2] == (3, 14) else which("python3.14")
    if python is None:
        raise SystemExit("no CPython 3.14")
    with tempfile.TemporaryDirectory() as d:
        program = Path(d) / "p.py"
        program.write_text(case.read_text(encoding="utf-8"), encoding="utf-8")
        env = {**os.environ, "PYTHONHASHSEED": "0", "SNAKEHEAD_HASH_SEED": "0"}
        argv = [str(SNAKEHEAD), *(["run", "--native", "p.py"] if cpp else ["run", "p.py"]), *(["--mode=python"] if mode == "dynamic" else [])]
        ours = subprocess.run(argv, cwd=d, capture_output=True, text=True, env=env, stdin=subprocess.DEVNULL, check=False)
        cpython = subprocess.run([python, "p.py"], cwd=d, capture_output=True, text=True, env=env, stdin=subprocess.DEVNULL, check=False)
    return (ours.stdout, ours.returncode != 0) != (cpython.stdout, cpython.returncode != 0)


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--cpp", action="store_true")
    ap.add_argument("names", nargs="*")
    args = ap.parse_args()
    cases = [c for c in sorted((ROOT / "tests" / "infer_compat").glob("*.py")) if not args.names or c.stem in args.names]
    jobs = [(c, m) for c in cases for m in ("typed", "dynamic")]
    failed = 0
    with ThreadPoolExecutor(2) as pool:
        for (case, mode), other in zip(jobs, pool.map(lambda j: differs(*j, args.cpp), jobs)):
            first = case.read_text(encoding="utf-8").split("\n")[0]
            said = mode in first.removeprefix("# differs:").split()
            if other != said:
                failed += 1
                print(f"{case.stem} ({mode}): {'differs from CPython' if other else 'agrees with CPython now'}, and its first line says otherwise")
    print(f"{len(jobs) - failed} of {len(jobs)} as their first lines say")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
