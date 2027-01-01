# SPDX-License-Identifier: MIT
"""Functions of core MIR, held in numbers (`flat.py`), to x86-64's machine code: which rules (`snkgen/select.py`, `rules.py`), which registers (`snkgen/alloc.py`),
the instructions as rows (`snkgen/write.py`, `write.py`), their bytes (`encode.py`). An instruction that has no rule is refused (`Refused`), before anything is written.

Requires `core-types`.
"""

from __future__ import annotations

from snkbe.flat import Flat, Kit, flatten
from snkbe.ir import Module
from snkbe.table import core_table
from snkgen.alloc import Allocation
from snkgen.select import Selection
from snkx64.asm import INT3, Asm
from snkx64.encode import Encoder
from snkx64.rules import TARGET, WRITES
from snkx64.write import X64Writer

ROWS = Asm()


def allocate(f: Flat, registers: int = 99, near: list[str] | None = None) -> Allocation:
    s = Selection(f, TARGET, near)
    TARGET.fuse(s)
    return Allocation(s, registers)


def write_rows(functions: list[Flat], registers: int = 99, near: list[str] | None = None, telling: bool = False) -> tuple[Asm, dict[str, int]]:
    """The functions one after another; and the label of each. `telling`: with the instructions that the rows are of. (The next call writes over them.)"""
    asm = ROWS
    asm.begin()
    asm.telling = telling
    known = {f.name: asm.label() for f in functions}
    for f in functions:
        asm.align(INT3)
        asm.here(known[f.name])
        X64Writer(asm, allocate(f, registers, near), known, WRITES).run()
    return asm, known


def compile_flat(functions: list[Flat], registers: int = 99, near: list[str] | None = None) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
    """The code of the functions, one after another; where each begins; and where the address of a function outside is to be written. A symbol of
    `near` is reached from the code: where one is to be written, NEAR is added, for four bytes, which are how far it is from their own
    place, and hold what is to be added to that."""
    rows, known = write_rows(functions, registers, near)
    e = Encoder(rows)
    code = e.run()
    return code, {name: e.labels[known[name]] for name in known}, e.symbols


def compile_module(module: Module, registers: int = 99) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
    kit = Kit(core_table())
    return compile_flat([flatten(kit, f, module) for f in module.functions if f.blocks], registers)
