# SPDX-License-Identifier: MIT
"""Everything a user needs, built at once: the compiler, the C++ of the standard library that development builds share, and the register VM
that `snakehead repl` runs.

    python tools/build.py

Both are built when they are first needed: that first command is silent for as long as the build takes. This script
builds the compiler with dune (not its tests), then runs its `snakehead prebuild`, which makes them where the next
commands find them.
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"


def step(text: str) -> None:
    """Says what is about to run, before it runs (flushed: the build is never silent)."""
    print(f"build.py: {text}", flush=True)


def run(what: str, argv: list[str], env: dict[str, str] | None = None) -> None:
    """Runs a step; if it fails, exits with its status."""
    step(what)
    try:
        status = subprocess.run(argv, cwd=ROOT, env=env).returncode
    except OSError as e:
        sys.exit(f"build.py: {what}: {e}")
    if status != 0:
        print(f"build.py: {what}: stopped with status {status}", file=sys.stderr, flush=True)
        sys.exit(status if status > 0 else 1)


def main() -> None:
    run("dune build (the compiler)", ["dune", "build", "compiler/ocaml/src/cli/main.exe"])
    if not SNAKEHEAD.exists():
        sys.exit(f"build.py: dune build made no {SNAKEHEAD}")
    env = dict(os.environ)
    env.setdefault("PYTHON", sys.executable)  # the compiler builds shvm with PYTHON
    run("snakehead prebuild (the register VM, and the standard library's C++ for development builds, if they are not made)", [str(SNAKEHEAD), "prebuild"], env=env)


if __name__ == "__main__":
    main()
