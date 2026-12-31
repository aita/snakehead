# SPDX-License-Identifier: MIT
"""Everything a user needs, built at once: the compiler, the C++ of the standard library that development builds share, and the register VM
that `snakehead repl` runs.

    python tools/build.py

`snakehead repl` and `snakehead vm FILE --run` run shvm, which runtime/vm/build.py builds in
build/vm the first time one of them needs it: that first command is silent for as long as the
build takes. This script builds the compiler with dune (not its tests), then runs the compiler's own
`snakehead repl` with no input, which builds shvm if it is not built yet and exits at once.
The compiler builds it so that the next `snakehead repl` finds it as it would have made it. So with the library's
C++, which the first development build would wait for (`snakehead prebuild`, about a minute).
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


def run(what: str, argv: list[str], env: dict[str, str] | None = None, given: bytes | None = None) -> None:
    """Runs a step; if it fails, exits with its status."""
    step(what)
    try:
        status = subprocess.run(argv, cwd=ROOT, env=env, input=given).returncode
    except OSError as e:
        sys.exit(f"build.py: {what}: {e}")
    if status != 0:
        print(f"build.py: {what}: stopped with status {status}", file=sys.stderr, flush=True)
        sys.exit(status if status > 0 else 1)


def main() -> None:
    run("dune build (the compiler)", ["dune", "build", "compiler/ocaml/src/cli/main.exe"])
    if not SNAKEHEAD.exists():
        sys.exit(f"build.py: dune build made no {SNAKEHEAD}")
    run("snakehead prebuild (the standard library's C++ for development builds, if it is not made)", [str(SNAKEHEAD), "prebuild"])
    if os.environ.get("SNAKEHEAD_SHVM"):
        step(f"snakehead repl uses the VM SNAKEHEAD_SHVM names ({os.environ['SNAKEHEAD_SHVM']}): nothing to build")
        return
    env = dict(os.environ)
    env.setdefault("PYTHON", sys.executable)  # the compiler builds shvm with PYTHON
    run("snakehead repl (builds the register VM in build/vm if it is not built)",
        [str(SNAKEHEAD), "repl"], env=env, given=b"")  # (a pipe: Windows calls NUL a terminal)


if __name__ == "__main__":
    main()
