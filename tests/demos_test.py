# SPDX-License-Identifier: MIT
"""The programs of demos/ still check, with the compiler and with mypy --strict, and those of
demos/bindings print what they print under CPython.

    python tests/demos_test.py [--snakehead PATH]

demos/deferred needs SDL and a GPU to run; checking needs neither, as the compiler reads the C
declarations from the demo's build file. mypy sees the module cffi generates as untyped.

demos/bindings (zlib and SQLite) is built with clang and run, on Linux, where each library and its
header are installed, and compared with CPython and the real cffi where that is installed, else with
the output kept here (OUTPUT).
"""

from __future__ import annotations

import argparse
import ctypes.util
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEMO = ROOT / "demos" / "deferred"
BINDINGS = ROOT / "demos" / "bindings"
# each program of demos/bindings: its build file, the module that makes, the library and its header
PROGRAMS = {"squeeze": ("zlib_build", "_zlib", "z", "zlib.h"), "database": ("sqlite_build", "_sqlite", "sqlite3", "sqlite3.h")}
OUTPUT = {
    "squeeze": """\
8800 bytes, crc 0xf57b75de
smaller: True the same back: True
in 8800 out 91
pieces: 9 the same back: True
zlib error -5
""",
    "database": """\
[1, 'ann', 1.5, b'\\x00\\x01']
[2, 'bob', None, None]
[3, 'rené', 2.25, b'raw']
[['ann', '1.5'], ['bob', 'NULL'], ['rené', '2.25'], ['3']]
[[3], [6], [9]]
error: no such column: age
error: near "selec": syntax error
""",
}


def bindings(snakehead: str) -> bool:
    """The programs of demos/bindings, built and run."""
    good = True
    clang = shutil.which("clang++") or shutil.which("clang++-18")
    for name, (build_file, _, library, header) in PROGRAMS.items():
        good &= run(f"demos/bindings/{name}.py, snakehead check", [snakehead, "check", f"{name}.py"], cwd=BINDINGS)
        have = subprocess.run([clang, "-x", "c", "-E", "-o", os.devnull, "-"], input=f"#include <{header}>\n", text=True, capture_output=True) if clang else None
        if not sys.platform.startswith("linux") or have is None or have.returncode != 0 or ctypes.util.find_library(library) is None:
            print(f"skipped: demos/bindings/{name}.py run: Linux, clang++, {header} and lib{library} are needed")
            continue
        with tempfile.TemporaryDirectory() as tmp:
            want = OUTPUT[name]
            if importlib.util.find_spec("cffi") is not None and importlib.util.find_spec("setuptools") is not None and shutil.which("cc"):
                for f in (f"{build_file}.py", f"{name}.py"):
                    shutil.copy(BINDINGS / f, tmp)
                made = subprocess.run([sys.executable, f"{build_file}.py"], cwd=tmp, capture_output=True, text=True)
                ran = subprocess.run([sys.executable, f"{name}.py"], cwd=tmp, capture_output=True, text=True, encoding="utf-8", env={**os.environ, "PYTHONUTF8": "1"})
                if made.returncode != 0 or (ran.returncode, ran.stdout, ran.stderr) != (0, want, ""):
                    print(f"FAIL: demos/bindings/{name}.py under CPython: exit {ran.returncode}\n{made.stderr if made.returncode else ''}{ran.stdout}{ran.stderr}")
                    good = False
            done = subprocess.run([snakehead, "run", "--native", f"{name}.py", "--cc", f"clang={clang}", "--build-dir", tmp], cwd=BINDINGS, capture_output=True, text=True, encoding="utf-8")
            if done.returncode != 0 or done.stdout != want:
                print(f"FAIL: demos/bindings/{name}.py: exit {done.returncode}\n{done.stdout}{done.stderr}")
                good = False
            else:
                print(f"ok: demos/bindings/{name}.py prints what it does under CPython")
    return good


def run(name: str, command: list[str], env: dict[str, str] | None = None, cwd: Path = DEMO) -> bool:
    done = subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True, encoding="utf-8")
    print(f"{'ok' if done.returncode == 0 else 'FAIL'}: {name}")
    if done.returncode != 0:
        print(done.stdout + done.stderr)
    return done.returncode == 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    suffix = "_build/default/compiler/ocaml/src/cli/main.exe"
    parser.add_argument("--snakehead", default=str(ROOT / suffix))
    options = parser.parse_args()
    good = run("demos/deferred, snakehead check", [options.snakehead, "check", "main.py"])
    good &= bindings(options.snakehead)
    if importlib.util.find_spec("mypy") is None:
        print("skipped: mypy is not installed")
        return 0 if good else 1
    with tempfile.TemporaryDirectory() as stubs:
        for module in ("_sdl", *(names[1] for names in PROGRAMS.values())):
            (Path(stubs) / f"{module}.pyi").write_text(
                "from typing import Any\nfrom _ffi_types import FFI\nffi = FFI\nlib: Any\n", encoding="utf-8"
            )
        paths = os.pathsep.join([stubs, str(ROOT / "tests" / "ffi" / "stubs")])
        good &= run(
            "demos/deferred, mypy --strict",
            [sys.executable, "-m", "mypy", "--strict", "--cache-dir", str(Path(stubs) / "cache"), "main.py"],
            {**os.environ, "MYPYPATH": paths},
        )
        good &= run(
            "demos/bindings, mypy --strict",
            [sys.executable, "-m", "mypy", "--strict", "--cache-dir", str(Path(stubs) / "cache"), *(f"{p}.py" for p in PROGRAMS)],
            {**os.environ, "MYPYPATH": paths},
            BINDINGS,
        )
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
