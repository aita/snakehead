# SPDX-License-Identifier: MIT
"""Random programs that stop before each of their outputs do what they do without stops:
on the interpreter, as WebAssembly and as C (clang; gcc with its sanitizers).

    python3.14 fuzz.py 0:100
"""

import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parents[2] / "backend"), str(HERE.parents[2] / "backend" / "tests")]

import harness

from gen import random_module
from harness import Call, Program, interpret
from snkbe.ext import full_table
from snkbe.ir import Inst, IntConst, Module, Value
from snkbe.machine import OutOfFuel, Undefined
from snkbe.parser import parse
from snkbe.printer import show_module
from snkbe.ty import I64
from snkbe.verify import verify
from stops import add_stops, driven

CALLS = [Call("main", [3, 1.5]), Call("main", [-(1 << 63), -0.0]), Call("main", [1 << 33, 1e18])]


def stop_everywhere(module: Module) -> int:
    n = 0
    for f in module.functions:
        for b in f.blocks:
            out: list[Inst] = []
            for i in b.insts:
                if i.op == "call" and i.callee in ("out_i64", "out_f64"):
                    # x = suspend(n); what is written out is as before only if x is n
                    x, d = Value(f"x{n}", I64), Value(f"d{n}", I64)
                    out.append(Inst("call", None, [IntConst(I64, n)], [x], callee="co_suspend"))
                    if i.callee == "out_i64":
                        out.append(Inst("sub", I64, [x, IntConst(I64, n)], [d]))
                        y = Value(f"y{n}", I64)
                        out.append(Inst("add", I64, [i.args[0], d], [y]))
                        i = Inst("call", None, [y], [], callee="out_i64")
                    n += 1
                out.append(i)
            b.insts = out
    return n


def batch(job: tuple[int, int]) -> tuple[list[str], int, int]:
    table = full_table()
    faults, ran, stops = [], 0, 0
    for backend, pointer in (("wasm", 32), ("c", 64)):
        ready = []
        for seed in range(*job):
            try:
                want = interpret(random_module(seed, pointer), table, CALLS)
            except (Undefined, OutOfFuel):
                continue
            made = random_module(seed, pointer)
            stop_everywhere(made)
            made = add_stops(made, table)
            driven(made, table, "main")
            try:
                verify(made, table)
                text = show_module(made, table)
                got = interpret(parse(text, table), table, CALLS, 60_000_000)
            except Exception as e:
                faults.append(f"seed {seed}: {type(e).__name__}: {e}")
                continue
            if got != want:
                faults.append(f"seed {seed}: the interpreter differs")
                continue
            stops += sum(1 for x in want if x.startswith("out"))
            ready.append(Program(f"s{seed}", text, CALLS, want))
        with tempfile.TemporaryDirectory() as tmp:
            faults.extend(harness.compare(backend, ready, table, Path(tmp)))
        ran += len(ready)
    return faults, ran, stops


if __name__ == "__main__":
    lo, hi = map(int, sys.argv[1].split(":"))
    step = max(1, (hi - lo) // 16)
    with ProcessPoolExecutor(4) as pool:
        got = list(pool.map(batch, [(a, min(a + step, hi)) for a in range(lo, hi, step)]))
    faults = [f for g in got for f in g[0]]
    print("\n".join(faults[:12]))
    print(f"{sum(g[1] for g in got)} programs, {sum(g[2] for g in got)} stops, {len(faults)} faults")
