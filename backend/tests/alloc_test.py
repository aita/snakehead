# SPDX-License-Identifier: MIT
"""The allocation of registers, checked by `snkgen/check.py`: every value is where it is looked for; and the rows of machine code, by `snkx64/check.py`: each
instruction reads and writes the registers that its rule says.

- random functions of `x64_test.py`, with all registers and with few;
- with images of the VM, every function in them as a unit of the JIT: these have calls, memory, exits and generators, which the random ones do not;
- the check itself: allocations are broken, a value given another place or a call told to save less, and it has to notice. Where it does not,
  the code must still give the interpreter's results: some places are free, and some calls' values are not read again.

    python tests/alloc_test.py [--seeds 0:150] [--show SEED] [IMAGE...]
"""

from __future__ import annotations

import argparse
import copy
import os
import random
import signal
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import harness  # noqa: F401  (which puts the package on the path)
from machine_code import Code
from x64_test import EDGES, REGISTERS, Gen, shown

import snkpy.unit
import snkx64.emit
from snkbe.flat import Flat, Kit, flatten
from snkbe.interp import Interpreter
from snkbe.ir import Module
from snkbe.machine import Scalar
from snkbe.table import core_table
from snkbe.ty import F64
from snkpy.unit import Session
from snkgen.alloc import Allocation
from snkgen.check import check_allocation, show_allocation
from snkx64.asm import Asm
from snkx64.check import RowCheck
from snkx64.emit import allocate, compile_flat
from snkx64.rules import TARGET, WRITES
from snkx64.write import X64Writer

SHARES = 4


def broken(a: Allocation, rng: random.Random) -> str:
    """One thing about it is made another; what."""
    f = a.f
    calls = [i for i in a.across if a.across[i]]
    if calls and rng.random() < 0.3:
        i = rng.choice(calls)
        v = a.across[i].pop(rng.randrange(len(a.across[i])))
        return f"v{v} is not saved at {i}"
    v = rng.choice(a.values)
    floats = f.shapes.floats[f.type[v]]
    others = [p for p in (TARGET.floats if floats else [*TARGET.changed, *TARGET.saved, 0, 2]) + [-2 - k for k in range(a.slots)] if p != a.place[v]]
    # (one that others are in as well: a free one is as good)
    used = [p for p in others if any(a.place[w] == p for w in a.values)] or others
    a.place[v] = rng.choice(used if rng.random() < 0.8 else others)
    return f"v{v} is in {a.place[v]}"


def right(made: Module, seed: int, breaks: random.Random) -> bool:
    """Whether the code of an allocation that is so broken gives the interpreter's results."""
    f = made.functions[0]
    kit = Kit(core_table())
    kept = snkx64.emit.allocate

    def other(f: Flat, registers: int = 99, near: list[str] | None = None) -> Allocation:
        a = kept(f, registers, near)
        broken(a, breaks)
        return a

    snkx64.emit.allocate = other  # type: ignore[assignment]
    try:
        code, starts, _ = compile_flat([flatten(kit, f, made)], 5)
    finally:
        snkx64.emit.allocate = kept
    rng = random.Random(seed)
    call = Code(code, starts).function(f)
    for _ in range(12):
        args: list[Scalar] = [rng.uniform(-9, 9) if p.type == F64 else rng.choice([*EDGES, rng.randint(-99, 99)]) for p in f.params]
        r = call(*args)
        if shown([r.a, r.b], f.results) != shown(Interpreter(made, core_table(), {}).run("f", args), f.results):
            return False
    return True


def ends_right(made: Module, seed: int, breaks: random.Random) -> bool:
    """The same in a process of its own: what is broken may crash, or not end."""
    pid = os.fork()
    if pid == 0:
        signal.signal(signal.SIGALRM, signal.SIG_DFL)
        signal.alarm(3)
        os._exit(0 if right(made, seed, breaks) else 1)
    return os.waitpid(pid, 0)[1] == 0


def examined(f: Flat, registers: int, near: list[str] | None = None) -> list[str]:
    """What is wrong with its allocation, or with its rows."""
    a = allocate(f, registers, near)
    out = check_allocation(a)
    rows = Asm()
    rows.telling = True
    X64Writer(rows, a, {}, WRITES).run()
    return out + RowCheck(rows, a).run()


def random_ones(seeds: list[int]) -> tuple[int, int, int, list[str]]:
    """Allocations, those broken, those of them that were seen, faults."""
    kit = Kit(core_table())
    done = broke = seen = 0
    faults: list[str] = []
    for seed in seeds:
        made = Gen(seed).make()
        for registers in REGISTERS:
            some = examined(flatten(kit, made.functions[0], made), registers)
            done += 1
            faults += [f"seed {seed}, {registers} registers: {x}" for x in some[:1]]
        for k in range(6):
            a = allocate(flatten(kit, made.functions[0], made), 5)
            what = broken(a, random.Random(f"{seed} {k}"))
            broke += 1
            if check_allocation(a):
                seen += 1
            elif not ends_right(copy.deepcopy(made), seed, random.Random(f"{seed} {k}")):
                faults.append(f"seed {seed}: it does not notice that {what}, and the code is wrong")
    return done, broke, seen, faults


def units(path: str) -> tuple[int, list[str]]:
    """Each function of an image as the JIT's units: how many functions of MIR, and faults."""
    session = Session()
    number = session.open(Path(path).read_bytes(), (harness.HERE.parent / "snkpy" / "natives.sig").read_text())
    faults: list[str] = []
    done = 0

    def checked(functions: list[Flat], registers: int = 99, near: list[str] | None = None) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
        nonlocal done
        for f in functions:
            faults.extend(examined(f, registers, near)[:1])
            done += 1
        return b"?", {f.name: 0 for f in functions}, []  # (nothing runs it)

    kept = snkpy.unit.compile_flat
    snkpy.unit.compile_flat = checked  # type: ignore[attr-defined]
    try:
        functions = session.images[number].image.functions
        for name in functions:
            for registers in REGISTERS:
                session.compile(number, name, -1, [0] * functions[name].nregs, -1, 1, registers, False, 0, [])
    finally:
        snkpy.unit.compile_flat = kept  # type: ignore[attr-defined]
    return done, [f"{path}: {x}" for x in faults]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:150")
    ap.add_argument("--show", type=int)
    ap.add_argument("images", nargs="*")
    opts = ap.parse_args()
    if opts.show is not None:
        made = Gen(opts.show).make()
        print(show_allocation(allocate(flatten(Kit(core_table()), made.functions[0], made))), end="")
        return
    first, last = [int(x) for x in opts.seeds.split(":")]
    with ProcessPoolExecutor(min(SHARES, os.cpu_count() or 1)) as pool:
        some = list(pool.map(random_ones, [list(range(first + k, last, SHARES * 2)) for k in range(SHARES * 2)]))
        made_units = list(pool.map(units, opts.images))
    faults = [x for r in some for x in r[3]] + [x for u in made_units for x in u[1]]
    for x in faults[:15]:
        print(x)
    print(f"alloc: {sum(r[0] for r in some)} allocations; {sum(r[1] for r in some)} broken, of which {sum(r[2] for r in some)} are seen, the others do no harm")
    if opts.images:
        print(f"alloc: {sum(u[0] for u in made_units)} functions of the JIT's units, of {len(opts.images)} images")
    print(f"alloc: {len(faults)} faults")
    if faults:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
