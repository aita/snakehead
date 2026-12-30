# SPDX-License-Identifier: MIT
"""From bytecode to machine code in one program of Snakehead's subset, timed: with `snkbe/`, `snkpy/` and `snkx64/` beside it,
`snakehead run --release tests/subset_x64.py -- IMAGE SEEN N FUNCTION...`.
SEEN: a file of lines of a function, an instruction and types, with tabs between, what an `Any` was at each instruction. Each step's
time, the median of N rounds, in microseconds; and a sum over the code, to compare with CPython's."""

from __future__ import annotations

import gc
import sys
import time

from snkbe.flat import Flat
from snkbe.ranges import find_ranges
from snkbe.table import core_table
from snkbe.tidy import tidy
from snkpy.front import begin
from snkpy.image import read_image
from snkpy.kinds import Kinds
from snkpy.ops import extend
from snkx64.alloc import Allocation
from snkx64.emit import compile_flat

NAMES = ["translate", "ranges", "exits and tidy", "registers", "registers and code"]


def once(kinds: Kinds, name: str, seen: dict[str, dict[int, list[str]]], times: list[list[float]]) -> tuple[bytes, Flat]:
    t0 = time.perf_counter()
    front = begin(kinds, name, True, seen)
    f = front.translate()
    t1 = time.perf_counter()
    r = find_ranges(f)
    t2 = time.perf_counter()
    front.write_exits(r)
    tidy(f)
    t3 = time.perf_counter()
    a = Allocation(f)
    t4 = time.perf_counter()
    code, _, _ = compile_flat([f])
    t5 = time.perf_counter()
    assert a.slots >= 0
    at = [t0, t1, t2, t3, t4, t5]
    for i in range(5):
        times[i].append((at[i + 1] - at[i]) * 1e6)
    return code, f


def main() -> None:
    table = core_table()
    extend(table)
    with open(sys.argv[1], "rb") as f:
        kinds = Kinds(read_image(f.read()), table)
    seen: dict[str, dict[int, list[str]]] = {}
    with open(sys.argv[2]) as g:
        for line in g.read().splitlines():
            words = line.split("\t")
            seen.setdefault(words[0], {})[int(words[1])] = words[2:]
    rounds = int(sys.argv[3])
    gc.freeze()  # (what is there now stays)
    print("function, instructions, bytes: " + ", ".join(NAMES) + "; all; the first round", file=sys.stderr)
    for name in sys.argv[4:]:
        times: list[list[float]] = [[] for _ in NAMES]
        code = b""
        insts = 0
        for _ in range(rounds):
            code, flat = once(kinds, name, seen, times)
            insts = sum([len(flat.insts[b]) for b in flat.order])
        medians = [sorted(t)[len(t) // 2] for t in times]
        print(name, len(code), sum([code[i] * (i % 251 + 1) for i in range(len(code))]))
        shown = ", ".join([f"{m:.0f}" for m in medians])
        # (the registers are found twice: once to time them)
        print(f"{name}, {insts}, {len(code)}: {shown}; {sum(medians, 0.0) - medians[3]:.0f}; {sum([t[0] for t in times], 0.0) - times[3][0]:.0f}", file=sys.stderr)


main()
