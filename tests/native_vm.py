# SPDX-License-Identifier: MIT
"""shvm built with a standard module over a C library, for the tests that run images on it."""
from __future__ import annotations

import functools
import subprocess
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# the modules whose library has another name (compiler/ocaml/src/driver/native.ml)
MODULES = {"zstd": "compression.zstd"}
# the order of that table, in which the driver names the directory of a shvm with several
ORDER = ["zlib", "sqlite3", "bz2", "lzma", "zstd", "hashlib", "socket", "ssl"]


ONE_AT_ONCE = threading.Lock()   # (functools.cache does not hold a second thread back)


@functools.cache
def shvm_with(snakehead: Path, *libraries: str) -> Path:
    """The shvm that `snakehead vm --run` builds for a program that needs the libraries: the system's, or its sources."""
    libraries = tuple(sorted(libraries, key=ORDER.index))
    out = ROOT / "build" / f"vm-native-{'-'.join(libraries)}"
    out.mkdir(parents=True, exist_ok=True)
    program = out / "imports.py"
    with ONE_AT_ONCE:
        program.write_text("".join(f"import {MODULES.get(name, name)}\n" for name in libraries) + "\nprint(__name__)\n")
        r = subprocess.run([str(snakehead), "vm", str(program), "--run", "-o", str(out / "imports.shbc")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            raise SystemExit(f"shvm with {', '.join(libraries)} was not built:\n{r.stdout}{r.stderr}")
    return out / "shvm"
