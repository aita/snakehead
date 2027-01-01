# SPDX-License-Identifier: MIT
"""Takes out the parameters of blocks that are always the same value. Requires nothing, keeps every property.
It puts the blocks in reverse postorder.

A front end may give a block a parameter for each variable and leave it to this pass to find out
which of them differ between the ways in."""

from __future__ import annotations

from snkbe.cfg import Cfg
from snkbe.ir import Copier, Function, Module, Operand, Value
from snkbe.passes import Pass
from snkbe.table import Table


def settled(c: Copier, o: Operand) -> Operand:
    while isinstance(o, Value) and o.name in c.values:
        o = c.values[o.name]
    return o


def reduce_params(fn: Function) -> None:
    ways: dict[str, list[list[Operand]]] = {}
    for b in fn.blocks:
        ways[b.name] = []
    for b in fn.blocks:
        for t in b.insts[-1].targets:
            ways[t.block].append(t.args)
    c = Copier()
    changed = True
    while changed:
        changed = False
        for b in fn.blocks[1:]:
            for k in range(len(b.params)):
                p = b.params[k]
                if p.name in c.values:
                    continue
                one: Operand | None = None
                same = True
                for args in ways[b.name]:
                    o = settled(c, args[k])
                    if isinstance(o, Value) and o.name == p.name:
                        continue
                    if one is None:
                        one = o
                    elif one != o:
                        same = False
                if same and one is not None:
                    c.values[p.name] = one
                    changed = True
    if not c.values:
        return
    for name in c.values:
        c.values[name] = settled(c, c.values[name])
    keep: dict[str, list[bool]] = {}
    for b in fn.blocks:
        keep[b.name] = [p.name not in c.values for p in b.params]
        b.params = [p for p in b.params if p.name not in c.values]
    for b in fn.blocks:
        for t in b.insts[-1].targets:
            kept = keep[t.block]
            t.args = [t.args[i] for i in range(len(kept)) if kept[i]]
        b.insts = [c.inst(i) for i in b.insts]
    # a value may now be used in a block that stood above its own
    fn.blocks = [fn.blocks[i] for i in Cfg(fn).order]


def run(module: Module, table: Table) -> None:
    for fn in module.functions:
        if fn.blocks:
            reduce_params(fn)


PARAMS = Pass("params", run, [], [])
