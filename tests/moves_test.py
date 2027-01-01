# SPDX-License-Identifier: MIT
"""gc = "generational": no function of the tests' programs, nor of the standard library they use, reads a reference after a collection may have
run that held it in no slot (compiler/ocaml/src/lower/shadow.ml, Moves). The check goes over the C++ that each program is lowered to;
nothing is compiled. What it finds the compiler makes safe by running no collection in that function, so a finding
is no wrong program, but one that may hold more memory than it should.

    python tests/moves_test.py [PROGRAM ...]      # four minutes on four processors for all of tests/cases
    python tests/moves_test.py --every 12         # one in so many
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
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("programs", nargs="*", type=Path)
    ap.add_argument("--every", type=int, default=1, metavar="N")
    args = ap.parse_args()
    programs = args.programs or sorted((ROOT / "tests" / "cases").glob("*.py"))[:: args.every]
    with tempfile.TemporaryDirectory() as tmp:
        # (a cache of its own: what the library was lowered to before would say nothing)
        env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": "-DSNAKEHEAD_GC_GENERATIONAL", "SNAKEHEAD_MOVE_AUDIT": "1", "XDG_CACHE_HOME": tmp}

        def lowered(number: int, program: Path) -> tuple[Path, int, str]:
            out = Path(tmp) / "out" / str(number)
            out.mkdir(parents=True)
            r = subprocess.run([str(SNAKEHEAD), "emit", "cpp", str(program), "-o", f"{out}{os.sep}"], env=env, capture_output=True, text=True, cwd=ROOT)
            return program, r.returncode, r.stderr

        with ThreadPoolExecutor(os.cpu_count()) as pool:
            done = list(pool.map(lowered, range(len(programs)), programs))
    found = {line: program for program, _, said in done for line in said.splitlines() if line.startswith("MOVES ")}
    failed = [(program, said) for program, status, said in done if status != 0]
    for line, program in found.items():
        print(f"{line.removeprefix('MOVES ')} ({program.name})")
    for program, said in failed:
        print(f"{program.name}: not lowered: {said.strip().splitlines()[-1] if said.strip() else ''}")
    print(f"{len(programs)} programs, {len(found)} references read where they may have moved, {len(failed)} not lowered")
    return 1 if found or failed else 0


if __name__ == "__main__":
    sys.exit(main())
