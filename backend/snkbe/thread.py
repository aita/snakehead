# SPDX-License-Identifier: MIT
"""Sends each way into a test straight to where the test would lead it, if that is known there.

An op that has two exits, `return r, 0` and `return a, 1`, is followed by a block that asks for the second:

    'after(r, failed) { if failed { .. } .. }

Every way into it says which it is, so the block goes, and each of its two targets has the ways
that lead there. Requires nothing, keeps every property.
"""

from __future__ import annotations

from snkbe.cfg import Cfg, drop_unreached
from snkbe.ir import Block, Copier, Function, Inst, IntConst, Module, Operand, Target, Value
from snkbe.passes import Pass
from snkbe.table import Table


def mentions(b: Block, names: dict[str, bool]) -> bool:
    for inst in b.insts:
        for a in inst.args:
            if isinstance(a, Value) and a.name in names:
                return True
        for t in inst.targets:
            for a in t.args:
                if isinstance(a, Value) and a.name in names:
                    return True
    return False


class Threader:
    def __init__(self, fn: Function) -> None:
        self.fn = fn
        self.taken: dict[str, bool] = {}
        for p in fn.params:
            self.taken[p.name] = True
        for b in fn.blocks:
            for p in b.params:
                self.taken[p.name] = True
            for inst in b.insts:
                for r in inst.results:
                    self.taken[r.name] = True

    def fresh(self, word: str) -> str:
        k = 1
        while f"{word}_{k}" in self.taken:
            k += 1
        self.taken[f"{word}_{k}"] = True
        return f"{word}_{k}"

    def run(self) -> None:
        cfg = Cfg(self.fn)
        changed = True
        while changed:
            changed = False
            k = 1
            while k < len(self.fn.blocks):
                if self.one(cfg, k):
                    cfg = Cfg(self.fn)
                    changed = True
                else:
                    k += 1
        drop_unreached(self.fn)

    def one(self, cfg: Cfg, k: int) -> bool:
        blocks = self.fn.blocks
        b = blocks[k]
        test = b.insts[0]
        on = test.args[0] if test.args else None
        names = [p.name for p in b.params]
        if test.op != "brif" or not isinstance(on, Value) or on.name not in names or k in cfg.preds[k]:
            return False
        if test.targets[0].block == test.targets[1].block or not cfg.preds[k]:
            return False
        which = names.index(on.name)
        into: list[Target] = []
        for i in cfg.preds[k]:
            for t in blocks[i].insts[-1].targets:
                if t.block == b.name:
                    if not isinstance(t.args[which], IntConst):
                        return False
                    into.append(t)
        # the block's parameters are read in what one of its targets leads, or not at all
        sides = [cfg.index[t.block] for t in test.targets]
        own = [cfg.preds[s] == [k] for s in sides]
        mine: dict[str, bool] = {}
        for n in names:
            mine[n] = True
        for i in cfg.order:
            if i != k and mentions(blocks[i], mine) and not any(own[s] and cfg.dominates(sides[s], i) for s in [0, 1]):
                return False
        after = test.targets
        for s in [0, 1]:
            if not own[s]:
                continue
            c = Copier()
            params = [Value(self.fresh(p.name), p.type) for p in b.params]
            for i in range(len(names)):
                c.values[names[i]] = params[i]
            for i in cfg.order:
                if cfg.dominates(sides[s], i) and mentions(blocks[i], mine):
                    blocks[i].insts = [c.inst(x) for x in blocks[i].insts]
            blocks[sides[s]].params = params + blocks[sides[s]].params
        for t in into:
            value = t.args[which]
            assert isinstance(value, IntConst)
            s = 0 if value.value else 1
            c = Copier()
            for i in range(len(names)):
                c.values[names[i]] = t.args[i]
            rest: list[Operand] = c.operands(after[s].args)
            t.args = t.args + rest if own[s] else rest
            t.block = after[s].block
        b.params = []
        b.insts = [Inst("unreachable")]
        drop_unreached(self.fn)
        return True


def run(module: Module, table: Table) -> None:
    for fn in module.functions:
        if fn.blocks:
            Threader(fn).run()


THREAD = Pass("thread", run, [], [])
