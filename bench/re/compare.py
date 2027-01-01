# SPDX-License-Identifier: MIT
"""bench_re.py under CPython (its re is C) and compiled by Snakehead, side by side.

    python bench/re/compare.py [--snakehead EXE] [--size N] [--dev | --vm]
"""
from __future__ import annotations

import argparse
import math
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
PROGRAM = Path(__file__).with_name("bench_re.py")


def rows(command: list[str]) -> dict[str, tuple[str, float]]:
    out = subprocess.run(command, check=True, capture_output=True, text=True, encoding="utf-8", env={**os.environ, "PYTHONUTF8": "1"}).stdout
    return {name: (n, float(ms)) for name, n, ms in (line.split("\t") for line in out.splitlines())}


def compiled(a: argparse.Namespace) -> str:
    """The program's executable, built."""
    out = subprocess.run([a.snakehead, "build", PROGRAM, "--build-dir", ROOT / "build" / "bench_re", "--profile=dev" if a.dev else "--release"],
                         check=True, capture_output=True, text=True).stdout
    return out.splitlines()[-1]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    ap.add_argument("--size", type=int, default=2000)
    ap.add_argument("--dev", action="store_true", help="the dev profile, not --release")
    ap.add_argument("--vm", action="store_true", help="on the register VM, not compiled")
    a = ap.parse_args()
    originals.check("bench/re/")
    size = str(a.size)
    if a.vm:
        image = ROOT / "build" / "bench_re" / "bench_re.shbc"
        image.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run([a.snakehead, "build", "--vm", PROGRAM, "-o", image], check=True, capture_output=True)
        subprocess.run([sys.executable, ROOT / "runtime" / "vm" / "build.py", "-o", ROOT / "build" / "vm"], check=True, capture_output=True)
        command = [str(ROOT / "build" / "vm" / "shvm"), str(image), size]
    else:
        command = [compiled(a), size]
    cpython = rows([sys.executable, str(PROGRAM), size])
    ours = rows(command)
    logs = []
    print(f"{'':36} {'CPython ms':>11} {'Snakehead ms':>13} {'ratio':>6}")
    for name, (n, ms) in cpython.items():
        m, mine = ours[name]
        if m != n:
            print(f"{name}: {m} where CPython found {n}")
            return 1
        logs.append(math.log(mine / ms))
        print(f"{name:36} {ms:11.3f} {mine:13.3f} {mine / ms:6.2f}")
    print(f"{'geometric mean':36} {'':11} {'':13} {math.exp(sum(logs) / len(logs)):6.2f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
