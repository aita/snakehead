# SPDX-License-Identifier: MIT
"""The compiler by itself, on the units of a file that shvm wrote (,dump): what it makes, and how
long it takes. Under CPython, or compiled by Snakehead: snakehead build backend/mir0_main.py"""

from __future__ import annotations

import sys
import time

from step0.unit import ANY, compile_unit, explain


def numbers(line: str) -> list[int]:
    return [int(x) for x in line.split()]


def main() -> None:
    with open(sys.argv[1]) as f:
        lines = f.read().split("\n")
    rounds = int(sys.argv[2])
    flags = int(sys.argv[3]) if len(sys.argv) > 3 else 0
    for k in range(0, len(lines) - 2, 3):
        head = numbers(lines[k])
        code = numbers(lines[k + 1])
        consts = numbers(lines[k + 2])
        if rounds == 0:
            print(explain(code, consts, head[0], head[1], True), end="")
            continue
        times: list[float] = []
        size = 0
        for _ in range(rounds):
            t = time.perf_counter()
            size = len(compile_unit(code, consts, head[0], head[1], True, ANY, -1, 1, flags))
            times.append((time.perf_counter() - t) * 1e6)
        first = times[0]
        times.sort()
        print(f"pc {head[1]} of {len(code)} words: {size} numbers, first {first:.1f} us, median {times[rounds // 2]:.1f}, fastest {times[0]:.1f}")


if __name__ == "__main__":
    main()
