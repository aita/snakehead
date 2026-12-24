# SPDX-License-Identifier: MIT
"""The programs of demos/ still check, with the compiler and with mypy --strict.

    python tests/demos_test.py [--snakehead PATH]

demos/deferred needs SDL and a GPU to run; checking needs neither, as the compiler reads the C
declarations from the demo's build file. mypy sees the module cffi generates as untyped.
"""

from __future__ import annotations

import argparse
import importlib.util
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEMO = ROOT / "demos" / "deferred"


def run(name: str, command: list[str], env: dict[str, str] | None = None) -> bool:
    done = subprocess.run(command, cwd=DEMO, env=env, capture_output=True, text=True, encoding="utf-8")
    print(f"{'ok' if done.returncode == 0 else 'FAIL'}: {name}")
    if done.returncode != 0:
        print(done.stdout + done.stderr)
    return done.returncode == 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    suffix = "_build/default/compiler/bin/main.exe"
    parser.add_argument("--snakehead", default=str(ROOT / suffix))
    options = parser.parse_args()
    good = run("demos/deferred, snakehead check", [options.snakehead, "check", "main.py"])
    if importlib.util.find_spec("mypy") is None:
        print("skipped: mypy is not installed")
        return 0 if good else 1
    with tempfile.TemporaryDirectory() as stubs:
        (Path(stubs) / "_sdl.pyi").write_text(
            "from typing import Any\nfrom _ffi_types import FFI\nffi = FFI\nlib: Any\n", encoding="utf-8"
        )
        paths = os.pathsep.join([stubs, str(ROOT / "tests" / "ffi" / "stubs")])
        good &= run(
            "demos/deferred, mypy --strict",
            [sys.executable, "-m", "mypy", "--strict", "--cache-dir", str(Path(stubs) / "cache"), "main.py"],
            {**os.environ, "MYPYPATH": paths},
        )
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
