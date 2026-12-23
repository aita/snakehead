# SPDX-License-Identifier: MIT
"""Makes every loop have one entry.

Provides `reducible`: each backward edge goes to a block that dominates its source, which
structured control flow (WebAssembly, SPIR-V) needs. A loop entered at several blocks gets one
more block in front, the dispatcher: every edge to one of the entries goes to it instead, with the
entry's number and arguments, and its `switch` goes on to the entry.

Values stay defined on every path to their uses: an entry of a loop is dominated by no block of
the loop, so no use in it, or below it, relied on the edges that are gone.
"""

from __future__ import annotations

from snkbe.cfg import Cfg, components
from snkbe.ir import Block, FloatConst, Function, Inst, IntConst, Module, Operand, Target, Value
from snkbe.passes import Pass
from snkbe.table import Table
from snkbe.ty import I32, Kind, Type


def zero(t: Type) -> Operand:
    return FloatConst(t, 0.0) if t.kind == Kind.FLOAT else IntConst(t, 0)


def entries(cfg: Cfg) -> list[int]:
    """The entries of an outermost loop that has several; none: the graph is reducible."""
    work: list[list[int]] = [cfg.order]
    while work:
        inside = work.pop()
        for part in components(cfg.succs, inside):
            if len(part) == 1:
                continue
            member = set(part)
            found = [b for b in part if any(p not in member for p in cfg.preds[b])]
            if len(found) > 1:
                return found
            work.append([b for b in part if b not in found])
    return []


def dispatch(fn: Function, found: list[int], count: int) -> None:
    """Puts a dispatcher in front of the blocks `found`."""
    names = [b.name for b in fn.blocks]
    values: dict[str, bool] = {}
    for b in fn.blocks:
        for v in b.params:
            values[v.name] = True
        for inst in b.insts:
            for v in inst.results:
                values[v.name] = True
    for p in fn.params:
        values[p.name] = True
    while f"dispatch{count}" in names or f"to{count}" in values:
        count += 1
    name = f"dispatch{count}"
    which = Value(f"to{count}", I32)
    params: list[Value] = [which]
    first: dict[str, int] = {}  # an entry's name: where its parameters start
    number: dict[str, int] = {}
    targets: list[Target] = []
    k = 0
    for e in found:
        b = fn.blocks[e]
        number[b.name] = len(first)
        first[b.name] = len(params)
        own: list[Operand] = []
        for v in b.params:
            while f"via{count}_{k}" in values:
                k += 1
            copy = Value(f"via{count}_{k}", v.type)
            k += 1
            params.append(copy)
            own.append(copy)
        targets.append(Target(b.name, own))
    for b in fn.blocks:
        last = b.insts[-1]
        for i in range(len(last.targets)):
            t = last.targets[i]
            if t.block not in number:
                continue
            args: list[Operand] = [IntConst(I32, number[t.block])]
            args.extend([zero(p.type) for p in params[1:]])
            for j in range(len(t.args)):
                args[first[t.block] + j] = t.args[j]
            last.targets[i] = Target(name, args)
    cases = [i for i in range(len(found) - 1)]
    jump = Inst("switch", I32, [which], targets=targets, cases=cases)
    fn.blocks.insert(min(found), Block(name, params, [jump]))


def run(module: Module, table: Table) -> None:
    for fn in module.functions:
        count = 0
        while fn.blocks:
            cfg = Cfg(fn)
            found = entries(cfg) if cfg.irreducible_edge() else []
            if not found:
                break
            dispatch(fn, found, count)
            count += 1


REDUCIBLE = Pass("reducible", run, [], ["reducible"], ["plain-switch"])
