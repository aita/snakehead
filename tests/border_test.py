# SPDX-License-Identifier: MIT
"""A program compiled to C++ that holds the VM (docs/design/vm-in-programs.md, 3): tests/border/app.py, built
with the mini collector, calls the functions of plugins/plugin.py, an image that its VM runs, and the other way
round; what it prints is CPython's.

    python tests/border_test.py [--snakehead EXE] [--release]
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "tests" / "border"

ap = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
ap.add_argument("--release", action="store_true", help="the program in the release profile")


def run(cmd: list[str], **env: str) -> str:
    r = subprocess.run(cmd, cwd=HERE, env={**os.environ, **env}, capture_output=True, text=True, encoding="utf-8", timeout=600)
    if r.returncode != 0:
        sys.exit(f"FAIL {' '.join(cmd)}: exit status {r.returncode}\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    return r.stdout


def main() -> int:
    args = ap.parse_args()
    snakehead = str(args.snakehead.resolve())
    with tempfile.TemporaryDirectory() as tmp:
        image = str(Path(tmp) / "plugin.img")
        # (from a directory of its own: the program's snakehead.build is not the plugin's)
        run([snakehead, "vm", "--no-cpython-may-diff-warnings", "plugins/plugin.py", "-o", image])
        built = run([snakehead, "build", "--gc", "mini", *(["--release"] if args.release else []), "app.py", "-o", str(Path(tmp) / "build")])
        got = run([built.splitlines()[-1], image]).splitlines()
    want = run([sys.executable, "run.py"], PYTHONPATH=str(HERE / "plugins"), PYTHONHASHSEED="0", PYTHONDONTWRITEBYTECODE="1").splitlines()
    for i in range(max(len(want), len(got))):
        w, g = want[i] if i < len(want) else "(no line)", got[i] if i < len(got) else "(no line)"
        if w != g:
            print(f"FAIL line {i + 1}\n  CPython: {w}\n  here:    {g}")
            return 1
    print(f"border: {len(want)} lines, as CPython's")
    return 0


if __name__ == "__main__":
    sys.exit(main())
