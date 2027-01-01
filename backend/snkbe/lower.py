# SPDX-License-Identifier: MIT
"""Lowering: an instruction the target does not know becomes a call of its library function.

Requires a verified module. Provides `legal`: every instruction left is one that `native` says the
target compiles itself. The library functions are MIR, parsed and added to the module once each,
and lowered in their turn.
"""

from __future__ import annotations

from collections.abc import Callable

from snkbe.ir import Inst, Module
from snkbe.layout import MirError
from snkbe.parser import parse
from snkbe.passes import Pass
from snkbe.table import LibFn, Table
from snkbe.ty import show_type


def lowering(native: Callable[[Inst], bool]) -> Pass:
    def run(module: Module, table: Table) -> None:
        # functions are added behind the one at hand, and reached by the loop
        k = 0
        while k < len(module.functions):
            for b in module.functions[k].blocks:
                for i in range(len(b.insts)):
                    if not native(b.insts[i]):
                        b.insts[i] = to_call(module, table, b.insts[i])
            k += 1

    return Pass("lower", run, ["no-ops", "core-types"], ["legal"])


def to_call(module: Module, table: Table, inst: Inst) -> Inst:
    d = table.get(inst.op)
    library = d.library
    lib: LibFn | None = None
    if library is not None:
        lib = library(inst)
    if lib is None:
        t = "" if inst.type is None else " of " + show_type(inst.type)
        raise MirError(f"the target has no '{inst.op}'{t}, which has no library function")
    if module.function(lib.name) is None:
        added = parse(lib.text, table)
        # its own layout line is the default; it is written for any
        module.functions.extend(added.functions)
    return Inst("call", None, inst.args, inst.results, callee=lib.name, line=inst.line)
