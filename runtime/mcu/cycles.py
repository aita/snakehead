# SPDX-License-Identifier: MIT
"""The cycles a program took, by function, from an emulator's profile.

    python runtime/mcu/cycles.py PROGRAM.elf PROFILE [--nm NM] [-n ROWS] [--lines FUNCTION]

PROFILE has "ADDRESS CYCLES" a line (gba_run --profile). --lines shows one function's addresses.
"""
from __future__ import annotations

import argparse
import bisect
import subprocess


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("elf")
    ap.add_argument("profile")
    ap.add_argument("--nm", default="arm-none-eabi-nm")
    ap.add_argument("-n", type=int, default=25)
    ap.add_argument("--lines", default=None)
    a = ap.parse_args()
    out = subprocess.run([a.nm, "-nC", "--defined-only", a.elf], capture_output=True, text=True, check=True).stdout
    symbols: list[tuple[int, str]] = []
    for line in out.splitlines():
        address, kind, name = line.split(" ", 2)
        if kind in "tTwW" and not name.startswith("$"):
            symbols.append((int(address, 16) & ~1, name))
    starts = [s[0] for s in symbols]
    cycles: dict[str, int] = {}
    total = 0
    for line in open(a.profile):
        at, n = int(line.split()[0], 16), int(line.split()[1])
        i = bisect.bisect_right(starts, at) - 1
        name = symbols[i][1] if at and i >= 0 else "(elsewhere)"
        cycles[name] = cycles.get(name, 0) + n
        total += n
        if a.lines is not None and a.lines in name:
            print(f"{at:x} {n}")
    for name, n in sorted(cycles.items(), key=lambda c: -c[1])[:a.n]:
        print(f"{100 * n / total:5.1f}% {n:>12} {name[:150]}")


if __name__ == "__main__":
    main()
