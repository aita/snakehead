# SPDX-License-Identifier: MIT
"""Makes a random program that a backend gets wrong smaller, keeping it wrong and defined.

    python tests/reduce.py SEED [--backend wasm|c]
"""

from __future__ import annotations

import argparse
import copy
import tempfile
from collections.abc import Iterator
from pathlib import Path

import harness
from fuzz import CALLS
from gen import random_module
from harness import Program, interpret
from snkbe.ext import full_table
from snkbe.ir import FloatConst, Inst, IntConst, Module, Operand, Value
from snkbe.layout import MirError
from snkbe.machine import OutOfFuel, Undefined
from snkbe.printer import show_module
from snkbe.table import Table
from snkbe.ty import is_float, is_int
from snkbe.verify import verify


def wrong(m: Module, table: Table, backend: str, folder: Path) -> str:
    """How the backend differs, or nothing."""
    try:
        verify(m, table)
        want = interpret(m, table, CALLS, 300_000)
        found = harness.compare(backend, [Program("r", show_module(m, table), CALLS, want)], table, folder)
    except (MirError, Undefined, OutOfFuel, AssertionError, KeyError, IndexError):
        return ""
    return found[0] if found else ""


def zero_of(o: Operand) -> Operand | None:
    if is_int(o.type):
        return IntConst(o.type, 0)
    return FloatConst(o.type, 0.0) if is_float(o.type) else None


def smaller(m: Module) -> Iterator[Module]:
    """The module with one thing less, for each thing."""
    for f in range(len(m.functions)):
        c = copy.deepcopy(m)
        del c.functions[f]
        yield c
        for b in range(len(m.functions[f].blocks) - 1, 0, -1):
            c = copy.deepcopy(m)
            del c.functions[f].blocks[b]
            yield c
    for f in range(len(m.functions)):
        for b in range(len(m.functions[f].blocks) - 1, -1, -1):
            insts = m.functions[f].blocks[b].insts
            for i in range(len(insts) - 1, -1, -1):
                if i < len(insts) - 1:
                    c = copy.deepcopy(m)
                    del c.functions[f].blocks[b].insts[i]
                    yield c
                    if insts[i].results:
                        yield without(m, f, b, i)
                elif len(insts[i].targets) > 1:
                    for t in insts[i].targets:
                        c = copy.deepcopy(m)
                        c.functions[f].blocks[b].insts[i] = Inst("br", targets=[copy.deepcopy(t)])
                        yield c


def without(m: Module, f: int, b: int, i: int) -> Module:
    """An instruction left out, its results read as zeros."""
    c = copy.deepcopy(m)
    names = [r.name for r in c.functions[f].blocks[b].insts[i].results]
    del c.functions[f].blocks[b].insts[i]
    for block in c.functions[f].blocks:
        for inst in block.insts:
            for args in [inst.args] + [t.args for t in inst.targets]:
                for k in range(len(args)):
                    a = args[k]
                    zero = zero_of(a)
                    if isinstance(a, Value) and a.name in names and zero is not None:
                        args[k] = zero
    return c


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("seed", type=int)
    ap.add_argument("--backend", default="wasm")
    opts = ap.parse_args()
    table = full_table()
    m = random_module(opts.seed, 32 if opts.backend == "wasm" else 64)
    with tempfile.TemporaryDirectory() as tmp:
        said = wrong(m, table, opts.backend, Path(tmp))
        if not said:
            raise SystemExit("the backend agrees with the interpreter")
        again = True
        while again:
            again = False
            for c in smaller(m):
                now = wrong(c, table, opts.backend, Path(tmp))
                if now:
                    m, said, again = c, now, True
                    break
    print(show_module(m, table), end="")
    print("; " + said)


if __name__ == "__main__":
    main()
