# SPDX-License-Identifier: MIT
"""From bytecode to machine code in one program of Snakehead's subset, timed: with `snkbe/`, `snkpy/` and `snkx64/` beside it,
`snakehead run --release tests/subset_x64.py -- IMAGE SEEN N FUNCTION...`.
SEEN: a file of lines of a function, an instruction and types, with tabs between, what an `Any` was at each instruction. Each step's time, the median of N rounds, in microseconds;
and a sum over the code, to compare with CPython's."""

from __future__ import annotations

import sys
import time

from snkbe.expand import ERASE, EXPAND
from snkbe.ir import Module
from snkbe.params import PARAMS
from snkbe.passes import Pass
from snkbe.ranges import RANGES
from snkbe.simplify import SIMPLIFY
from snkbe.table import Table, core_table
from snkbe.thread import THREAD
from snkpy.front import translate
from snkpy.image import Image, read_image
from snkpy.ops import extend
from snkx64.emit import compile_module

STEPS: list[Pass] = [EXPAND, ERASE, THREAD, PARAMS, SIMPLIFY, RANGES, SIMPLIFY]


def once(
    image: Image,
    table: Table,
    name: str,
    seen: dict[str, dict[int, list[str]]],
    times: list[list[float]],
) -> tuple[bytes, Module]:
    at = time.perf_counter()
    module = translate(image, table, [name], True, ("", -1), True, seen)
    k = 0
    for i in range(len(STEPS) + 1):
        now = time.perf_counter()
        times[k].append((now - at) * 1e6)
        at = now
        k += 1
        if i < len(STEPS):
            step = STEPS[i].run
            step(module, table)
    code, _, _ = compile_module(module)
    times[k].append((time.perf_counter() - at) * 1e6)
    return code, module


def main() -> None:
    table = core_table()
    extend(table)
    with open(sys.argv[1], "rb") as f:
        image = read_image(f.read())
    seen: dict[str, dict[int, list[str]]] = {}
    with open(sys.argv[2]) as g:
        for line in g.read().splitlines():
            words = line.split("\t")
            seen.setdefault(words[0], {})[int(words[1])] = words[2:]
    rounds = int(sys.argv[3])
    names = ["translate"] + [p.name for p in STEPS] + ["emit"]
    print(
        "function, instructions, bytes: " + ", ".join(names) + "; all; the first round",
        file=sys.stderr,
    )
    for name in sys.argv[4:]:
        times: list[list[float]] = [[] for _ in names]
        code = b""
        insts = 0
        for _ in range(rounds):
            code, module = once(image, table, name, seen, times)
            insts = 0
            for fn in module.functions:
                for b in fn.blocks:
                    insts += len(b.insts)
        medians = [sorted(t)[len(t) // 2] for t in times]
        first = 0.0
        for t in times:
            first += t[0]
        print(name, len(code), sum([code[i] * (i % 251 + 1) for i in range(len(code))]))
        shown = ", ".join([f"{m:.0f}" for m in medians])
        print(
            f"{name}, {insts}, {len(code)}: {shown}; {sum(medians, 0.0):.0f}; {first:.0f}",
            file=sys.stderr,
        )


main()
