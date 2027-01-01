# SPDX-License-Identifier: MIT
"""Fewer branches on a function held in numbers (`flat.py`): what a branch says is a number behind it, and `a or b`, `a and b` of what is
cheap to know are one question.

A branch that is hard to foresee costs as much as some twenty instructions, and `x.a or (not x.b and x.c)` has three. Where a way goes past
another by a few instructions that do nothing but work out, and both only bring a truth value to a block that asks for it, the few are done
in any case, and `and` or `or` puts the two together.

**A load is done in any case only from an object that was read already**: in the regions `apart` a base is where an object starts."""

from __future__ import annotations

from snkbe.flat import INT, MADE, Flat
from snkbe.shape import ADD, ADDR, AND, FCMP, ICMP, LOAD, LSHR, NOT, OR, PREDS, PTRADD, SELECT, T_I8, XOR
from snkbe.tidy import join_blocks
from snkbe.ty import I8

MOST = 8  # instructions that are done in any case
MOST_LOADS = 3


def is_truth(f: Flat, v: int) -> bool:
    """Whether it is 0 or 1 (a byte from memory may be more)."""
    todo = [v]
    left = 16
    while todo:
        v = f.find(todo.pop())
        left -= 1
        if left < 0:
            return False
        if f.what[v] == INT:
            if f.num[v] not in [0, 1]:
                return False
            continue
        if f.what[v] != MADE or f.num[v] < 0:
            return False
        kind = f.shapes.all[f.shape[f.num[v]]].kind
        if kind in [AND, OR, XOR]:
            todo += f.args[f.num[v]]
        elif kind not in [ICMP, FCMP]:
            return False
    return True


def told(f: Flat) -> None:
    """Behind a branch what it asked for is a number, for the blocks that it leads to and those that they alone lead to."""
    ways = [0] * len(f.insts)
    for b in f.order:
        for e in f.out(b):
            ways[f.to[e]] += 1
    nothing: dict[int, int] = {}
    facts = {b: nothing for b in f.order}
    brif = f.shapes.brif
    for b in f.order:
        have = facts[b]
        last = f.insts[b][-1]
        asked = f.find(f.args[last][0]) if f.shape[last] == brif else -1
        for e in f.out(b):
            here = have
            if asked >= 0 and f.what[asked] == MADE:
                true = e == f.edges[last]
                if not true or is_truth(f, asked):
                    here = dict(have)
                    here[asked] = 1 if true else 0
            given = f.given[e]
            for k in range(len(given)):
                if here and f.type[given[k]] == T_I8:
                    c, turned = f.asked(given[k])
                    if c in here and (c == f.find(given[k]) or here[c] in [0, 1]):
                        given[k] = f.number(T_I8, here[c] ^ (1 if turned else 0))
            if ways[f.to[e]] == 1:
                facts[f.to[e]] = here


class Either:
    def __init__(self, f: Flat, apart: list[str]) -> None:
        self.f = f
        self.apart = apart
        self.both = f.shapes.simple("and", I8, [T_I8, T_I8], [T_I8])
        self.one = f.shapes.simple("or", I8, [T_I8, T_I8], [T_I8])
        self.none = f.shapes.simple("icmp", I8, [T_I8, T_I8], [T_I8], "eq")

    def turned(self, c: int) -> int:
        """`not c`"""
        f = self.f
        if f.what[c] == MADE and f.num[c] >= 0:
            i = f.num[c]
            sh = f.shapes.all[f.shape[i]]
            if sh.kind == ICMP:
                return f.add(f.shapes.simple("icmp", sh.inst.type, sh.args, sh.results, PREDS[NOT[sh.pred]]), list(f.args[i]))
        return f.add(self.none, [c, f.number(T_I8, 0)])

    def base(self, v: int) -> int:
        """Where the object starts that an address is in."""
        f = self.f
        v = f.find(v)
        while f.what[v] == MADE and f.num[v] >= 0:
            i = f.num[v]
            sh = f.shapes.all[f.shape[i]]
            if sh.kind == PTRADD and f.what[f.find(f.args[i][1])] == INT or sh.kind == ADDR and len(sh.plan) == 1:
                v = f.find(f.args[i][0])
            else:
                break
        return v

    def bases(self, b: int) -> dict[int, bool]:
        """The objects that a block reads."""
        f = self.f
        out: dict[int, bool] = {}
        for i in f.insts[b]:
            sh = f.shapes.all[f.shape[i]]
            if sh.kind == LOAD and sh.reads and sh.reads[0] in self.apart:
                out[self.base(f.args[i][0])] = True
        return out

    def quiet(self, b: int, known: dict[int, bool]) -> bool:
        """Whether all but the block's end may be done where it is not wanted."""
        f = self.f
        some = f.insts[b][:-1]
        loads = 0
        if len(some) > 2 * MOST:
            return False
        n = 0
        for i in some:
            sh = f.shapes.all[f.shape[i]]
            if sh.kind == LOAD:
                loads += 1
                if not sh.reads or sh.reads[0] not in self.apart or self.base(f.args[i][0]) not in known:
                    return False
            elif not (ADD <= sh.kind <= LSHR or sh.kind in [ICMP, PTRADD, ADDR, SELECT]):
                return False
            if sh.kind not in [PTRADD, ADDR]:  # (part of the load, mostly)
                n += 1
        return n <= MOST and loads <= MOST_LOADS

    def asks(self, b: int) -> int:
        """Which of its parameters a block asks for, if it does nothing else; -1: none."""
        f = self.f
        last = f.insts[b][-1]
        if len(f.insts[b]) != 1 or f.shape[last] != f.shapes.brif:
            return -1
        c = f.find(f.args[last][0])
        return f.takes[b].index(c) if c in f.takes[b] else -1

    def join(self, b: int, ways: list[int]) -> bool:
        """b: brif c, x(), y(..), and x goes on to y: done in b, which then goes to y alone."""
        f = self.f
        last = f.insts[b][-1]
        if f.shape[last] != f.shapes.brif:
            return False
        c = f.find(f.args[last][0])
        first = f.edges[last]
        for side in range(2):
            x, to = f.to[first + side], f.to[first + 1 - side]
            if ways[x] != 1 or f.takes[x] or x == b or to == b or x == to or f.shape[f.insts[x][-1]] != f.shapes.br:
                continue
            on = f.edges[f.insts[x][-1]]
            k = self.asks(to)
            if f.to[on] != to or k < 0:
                continue
            some, others = f.given[on], f.given[first + 1 - side]
            if any([f.find(some[i]) != f.find(others[i]) for i in range(len(some)) if i != k]):
                continue
            # (c: `inner`, else `other`; or the other way round)
            inner, other = f.find(some[k]), f.find(others[k])
            if f.what[other] != INT or f.num[other] not in [0, 1] or not is_truth(f, c) or not is_truth(f, inner):
                continue
            if not self.quiet(x, self.bases(b)):
                continue
            f.insts[b].pop()
            f.insts[b] += f.insts[x][:-1]
            f.here = b
            if f.num[other] == 0:
                v = f.add(self.both, [c if side == 0 else self.turned(c), inner])
            else:
                v = f.add(self.one, [self.turned(c) if side == 0 else c, inner])
            f.go(to, [v if i == k else others[i] for i in range(len(others))])
            ways[x] = 0
            ways[to] -= 1
            return True
        return False


def fewer_branches(f: Flat, apart: list[str]) -> int:
    """How many it took out."""
    f.drop_unreached()
    join_blocks(f, False)
    told(f)
    x = Either(f, apart)
    ways = [0] * len(f.insts)
    for b in f.order:
        for e in f.out(b):
            ways[f.to[e]] += 1
    n = 0
    for b in reversed(f.order):  # (the innermost first)
        while x.join(b, ways):
            n += 1
    if n:
        f.drop_unreached()
    return n
