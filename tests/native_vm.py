# SPDX-License-Identifier: MIT
"""shvm built with a standard module over a C library, for the tests that run images on it."""
from __future__ import annotations

import functools
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# the modules whose library has another name (compiler/lib/driver/native.ml)
MODULES = {"zstd": "compression.zstd"}


@functools.cache
def shvm_with(snakehead: Path, library: str) -> Path:
    """The shvm that `snakehead vm --run` builds for a program that needs the library: the system's, or its sources."""
    out = ROOT / "build" / f"vm-native-{library}"
    out.mkdir(parents=True, exist_ok=True)
    program = out / "imports.py"
    program.write_text(f"import {MODULES.get(library, library)}\n\nprint(__name__)\n")
    r = subprocess.run([str(snakehead), "vm", str(program), "--run", "-o", str(out / "imports.shbc")], capture_output=True, text=True, cwd=ROOT)
    if r.returncode != 0:
        raise SystemExit(f"shvm with {library} was not built:\n{r.stdout}{r.stderr}")
    return out / "shvm"
