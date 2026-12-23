# SPDX-License-Identifier: MIT
"""Random MIR on the interpreter and on the backends, which have to agree.

Each program of `gen.py` is verified, printed, read back and printed again, run on the
interpreter, and compiled and run by each backend; the outcomes are compared line by line.

    python tests/fuzz.py [--seeds 0:400] [--backend wasm|c] [--show SEED]
"""

from __future__ import annotations

import argparse
import tempfile
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import harness
from gen import random_module
from harness import Call, Program, interpret
from snkbe.ext import full_table
from snkbe.machine import OutOfFuel, Undefined
from snkbe.parser import parse
from snkbe.printer import show_module
from snkbe.verify import verify

CALLS = [Call("main", [3, 1.5]), Call("main", [-(1 << 63), -0.0]), Call("main", [1 << 33, 1e18])]


def one_batch(job: tuple[int, int, list[str]]) -> tuple[list[str], int, int]:
    """The faults of the seeds of a range; how many ran, and the lines compared."""
    start, end, backends = job
    table = full_table()
    faults: list[str] = []
    compared = 0
    ran = 0
    for backend in backends:
        ready: list[Program] = []
        for seed in range(start, end):
            made = random_module(seed, 32 if backend == "wasm" else 64)
            text = show_module(made, table)
            try:
                verify(made, table)
                module = parse(text, table)
                verify(module, table)
                if show_module(module, table) != text:
                    raise AssertionError("the text form reads back as another module")
                want = interpret(module, table, CALLS)
            except (Undefined, OutOfFuel, AssertionError) as e:
                faults.append(f"seed {seed}: {type(e).__name__}: {e}")
                continue
            compared += len(want)
            ready.append(Program(f"s{seed}", text, CALLS, want))
        with tempfile.TemporaryDirectory() as tmp:
            faults.extend(harness.compare(backend, ready, table, Path(tmp)))
        ran += len(ready)
    return faults, ran, compared


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:400")
    ap.add_argument("--backend", choices=["wasm", "c"], action="append")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--show", type=int)
    opts = ap.parse_args()
    if opts.show is not None:
        print(show_module(random_module(opts.show), full_table()), end="")
        return
    first, last = [int(x) for x in opts.seeds.split(":")]
    began = time.time()
    step = 25
    work = [(s, min(s + step, last), opts.backend or ["wasm", "c"]) for s in range(first, last, step)]
    faults: list[str] = []
    ran = compared = 0
    with ProcessPoolExecutor(opts.jobs) as pool:
        for found, n, lines in pool.map(one_batch, work):
            faults.extend(found)
            ran += n
            compared += lines
    for f in faults[:20]:
        print(f)
    print(f"{ran} programs, {compared} lines compared, {len(faults)} faults, {time.time() - began:.0f} s")
    if faults:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
