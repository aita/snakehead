# SPDX-License-Identifier: MIT
"""Splits the edges of a `switch` that carry arguments.

Provides `plain-switch`: no target of a `switch` has arguments. A jump table can only jump; what
a block's parameters get is written in a block of the edge's own.
"""

from __future__ import annotations

from snkbe.ir import Block, Inst, Module, Target
from snkbe.passes import Pass
from snkbe.table import Table


def run(module: Module, table: Table) -> None:
    for fn in module.functions:
        out: list[Block] = []
        k = 0
        taken: dict[str, bool] = {}
        for b in fn.blocks:
            taken[b.name] = True
        for b in fn.blocks:
            out.append(b)
            last = b.insts[-1]
            if last.op != "switch":
                continue
            for i in range(len(last.targets)):
                if last.targets[i].args:
                    while f"edge{k}" in taken:
                        k += 1
                    name = f"edge{k}"
                    taken[name] = True
                    out.append(Block(name, [], [Inst("br", targets=[last.targets[i]])]))
                    last.targets[i] = Target(name, [])
        fn.blocks = out


SPLIT_SWITCH = Pass("split-switch", run, [], ["plain-switch"])
