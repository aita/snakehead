# SPDX-License-Identifier: MIT
"""`and`, `or` and `not` of truth values that come from memory, done on the words as they were read.

A load that says `of: bool` gives the word 2 or 0. To make a byte of it takes a test and two instructions more, and `x.a or (not x.b and x.c)` has
three such. The word itself is as good: `not` is `xor 2`, and who asks compares with 0, or stores the word again.

Only where all that a question is made of are such words, and nobody else reads the steps between."""

from __future__ import annotations

from snkbe.flat import INT, MADE, Flat
from snkbe.shape import AND, EQ, ICMP, LOAD, NE, OR, SELECT, T_I8, T_I64, XOR
from snkbe.ty import I64

MOST = 24  # steps of one question


class Truths:
    def __init__(self, f: Flat) -> None:
        self.f = f
        kit = f.shapes
        self.ops = {AND: kit.simple("and", I64, [T_I64, T_I64], [T_I64]), OR: kit.simple("or", I64, [T_I64, T_I64], [T_I64]), XOR: kit.simple("xor", I64, [T_I64, T_I64], [T_I64])}
        self.set = kit.simple("icmp", I64, [T_I64, T_I64], [T_I8], "ne")
        self.uses = [0] * len(f.type)
        for b in f.order:
            for n in f.insts[b]:
                for v in f.args[n]:
                    self.uses[f.find(v)] += 1
            for e in f.out(b):
                for v in f.given[e]:
                    self.uses[f.find(v)] += 1
        self.steps = 0

    def made(self, v: int) -> int:
        """The instruction that gives a value; -1: none."""
        return self.f.num[v] if self.f.what[v] == MADE else -1

    def is_word(self, v: int) -> bool:
        """Whether it is 2 or 0: of a load that says so, or chosen of these."""
        f = self.f
        n = self.made(v)
        if n < 0:
            return f.what[v] == INT and f.num[v] in [0, 2]
        sh = f.shapes.all[f.shape[n]]
        if sh.kind == SELECT:
            return all([f.is_int(x, 0) or f.is_int(x, 2) for x in f.args[n][1:]])
        return sh.kind == LOAD and sh.truth

    def good(self, v: int, top: bool) -> bool:
        """Whether a byte can be had as a word. Counts the steps."""
        f = self.f
        v = f.find(v)
        self.steps += 1
        if self.steps > MOST:
            return False
        if f.what[v] == INT:
            return f.num[v] in [0, 1]
        n = self.made(v)
        if n < 0 or not top and self.uses[v] > 1:
            return False
        sh = f.shapes.all[f.shape[n]]
        a = f.args[n]
        if sh.kind in [AND, OR, XOR]:
            return self.good(a[0], False) and self.good(a[1], False)
        if sh.kind != ICMP or sh.pred not in [EQ, NE] or not f.is_int(a[1], 0):
            return False
        return self.good(a[0], False) if f.type[a[0]] == T_I8 else self.is_word(f.find(a[0]))

    def word(self, v: int) -> int:
        """It as a word, 2 or 0, made here."""
        f = self.f
        v = f.find(v)
        if f.what[v] == INT:
            return f.number(T_I64, 2 * f.num[v])
        n = self.made(v)
        sh = f.shapes.all[f.shape[n]]
        a = f.args[n]
        if sh.kind in [AND, OR, XOR]:
            x = self.word(a[0])
            return f.add(self.ops[sh.kind], [x, self.word(a[1])])
        x = self.word(a[0]) if f.type[a[0]] == T_I8 else f.find(a[0])
        return f.add(self.ops[XOR], [x, f.number(T_I64, 2)]) if sh.pred == EQ else x

    def gains(self, v: int) -> bool:
        """Whether it is made of more than one word, or is a word as it is."""
        self.steps = 0
        return self.good(v, True) and self.steps > 2

    def run(self) -> int:
        f = self.f
        brif = f.shapes.brif
        n_done = 0
        for b in f.order:
            insts = f.insts[b]
            if not any([f.shape[n] == brif or f.shapes.all[f.shape[n]].kind == SELECT for n in insts]):
                continue
            f.insts[b] = []
            f.here = b
            for n in insts:
                a = f.args[n]
                if f.shape[n] == brif:
                    if self.gains(a[0]):
                        f.args[n] = [f.add(self.set, [self.word(a[0]), f.number(T_I64, 0)])]
                        n_done += 1
                elif f.shapes.all[f.shape[n]].kind == SELECT and f.type[a[1]] == T_I64 and f.is_int(a[1], 2) and f.is_int(a[2], 0):
                    self.steps = 0
                    if self.good(a[0], True):
                        f.same[f.first[n]] = self.word(a[0])
                        n_done += 1
                        continue
                f.insts[b].append(n)
        f.here = -1
        return n_done


def words_for_truths(f: Flat) -> int:
    """How many questions and stored answers it changed. What is not wanted any more stays, for `drop_unused`."""
    return Truths(f).run()
