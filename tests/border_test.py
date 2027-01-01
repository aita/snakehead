# SPDX-License-Identifier: MIT
"""A program compiled to C++ that holds the VM (docs/design/vm-in-programs.md, 3): tests/border/app.py calls the
functions of plugins/plugin.py, an image that its VM runs, and the other way round; what it prints is CPython's.

    python tests/border_test.py [--snakehead EXE] [--release] [--stress]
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
ap.add_argument("--stress", action="store_true", help="a whole collection at every safe point, and freed cells poisoned (a minute)")


# (the VM's and the runtime's sides of the border: runtime/vm/border.inc, border_runtime.inc)
FLAGS = "-DSNAKEHEAD_VM_BORDER=1 -DSNAKEHEAD_GC_CONSERVATIVE=1 " + os.environ.get("SNAKEHEAD_CLANG_FLAGS", "")

# the one line that is not CPython's
WALKED = ("walked False False", "walked a list cannot go from a loaded module to the program while a list, a dict or a set of the module's is compared, printed or searched")


def run(cmd: list[str], **env: str) -> str:
    r = subprocess.run(cmd, cwd=HERE, env={**os.environ, "SNAKEHEAD_HASH_SEED": "0", **env}, capture_output=True, text=True, encoding="utf-8", timeout=600)
    if r.returncode != 0:
        sys.exit(f"FAIL {' '.join(cmd)}: exit status {r.returncode}\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    return r.stdout


def main() -> int:
    args = ap.parse_args()
    snakehead = str(args.snakehead.resolve())
    with tempfile.TemporaryDirectory() as tmp:
        image = str(Path(tmp) / "plugin.img")
        # (from a directory of its own: the program's snakehead.toml is not the plugin's)
        run([snakehead, "build", "--vm", '--config=lints.cpython-may-diff="off"', "plugins/plugin.py", "-o", image])
        built = run([snakehead, "build", *(["--release"] if args.release else []), "app.py", "--build-dir", str(Path(tmp) / "build")],
                    SNAKEHEAD_CLANG_FLAGS=FLAGS + (" -DSNAKEHEAD_GC_STRESS=1 -DSNAKEHEAD_GC_POISON=1" if args.stress else ""))
        got = run([built.splitlines()[-1], image]).splitlines()
    want = run([sys.executable, "run.py"], PYTHONPATH=str(HERE / "plugins"), PYTHONHASHSEED="0", PYTHONDONTWRITEBYTECODE="1").splitlines()
    for i in range(max(len(want), len(got))):
        w, g = want[i] if i < len(want) else "(no line)", got[i] if i < len(got) else "(no line)"
        if w != g and (w, g) != WALKED:
            print(f"FAIL line {i + 1}\n  CPython: {w}\n  here:    {g}")
            return 1
    print(f"border: {len(want)} lines, as CPython's")
    return 0


if __name__ == "__main__":
    sys.exit(main())
