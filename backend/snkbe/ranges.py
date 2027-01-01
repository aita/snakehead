# SPDX-License-Identifier: MIT
"""Finds what integers a value can be, and takes out the tests this decides.

Requires `core-types`: ops are expanded, and it knows none. Keeps every property. It takes a block to be
unreached until an edge into it is found that may be taken (Wegman and Zadeck), so a test that a loop
would need only if it had failed before is decided too. A branch tells more of what it compared, in
the blocks it alone leads to. What an instruction gives is in RULES.
"""

from __future__ import annotations

from dataclasses import dataclass

from snkbe import bits
from snkbe.flat import INT, MADE, Flat, Kit, flatten, unflatten
from snkbe.ir import Module
from snkbe.passes import Pass
from snkbe.shape import *
from snkbe.table import Table


@dataclass(frozen=True)
class Range:
    """What is known of an integer: its least and greatest value (signed), and how many low bits are 0."""

    lo: int
    hi: int
    zeros: int = 0


COUNT = 1 << 47
LEAST, MOST = bits.least(64), bits.low_mask(64)  # no number here goes beyond them, so that ints of 64 bits would do
WIDEN = 2  # a loop's parameter that grew so often grows to the next number the function speaks of
STEP = 8  # ... each time one that is so many bits further on
END = 5  # ... and so often, to its type's last one


class Ranges:
    def __init__(self, f: Flat) -> None:
        self.f = f
        self.graph = f.graph()
        shapes = f.shapes
        self.least = [bits.least(n) if n else 0 for n in shapes.bits]  # by type
        self.most = [bits.low_mask(n) if n else 0 for n in shapes.bits]
        n = len(f.type)
        self.has = [False] * n  # a value that has no range is not reached yet, or no int
        self.lo = [0] * n
        self.hi = [0] * n
        self.zeros = [0] * n
        self.grown = [0] * n
        self.is_int = [shapes.ints[t] for t in f.type]
        # what a branch says more of a value, in the blocks it alone leads to
        self.about = [-1] * n  # by value: a place in the lists below
        self.also: list[int] = []  # the value's next; -1: it has no more
        self.where: list[int] = []  # the block, or -1: it is no longer so
        self.of: list[int] = []
        self.more_lo: list[int] = []
        self.more_hi: list[int] = []
        self.more_zeros: list[int] = []
        m = len(f.insts)
        none: list[int] = []
        self.outs = [none] * m  # by block: the edges it ends with
        self.told = [none] * m  # by block: what was said on the way in
        self.taken = [False] * len(f.to)
        nothing: list[tuple[int, int, int, int]] = []
        self.said_on = [nothing] * len(f.to)  # by edge
        self.into: list[list[int]] = [[] for _ in range(m)]
        self.dirty = [False] * m
        self.now = -1  # the block that is looked at
        self.heads = False  # ... and whether parameters of a loop's head are
        self.again = 1 << 30
        self.next = 0  # in the order: nothing above it is dirty
        # by value: the blocks that read it, and those that are given it for a parameter: a place in the lists below, or -1
        self.users = [-1] * n
        self.passed = [-1] * n
        self.user: list[int] = []  # a block
        self.other: list[int] = []  # ... and the value's next
        self.marks: list[int] = []  # numbers a loop may stop at
        self.asks: list[int] = [-1] * m  # by block: the comparison its branch asks for
        self.turned = [False] * m
        # the last answer
        self.a = 0
        self.b = 0
        self.z = 0
        self.read()

    def note(self, v: int, b: int, users: list[int]) -> None:
        if self.f.what[v] == MADE:
            k = users[v]
            if k < 0 or self.user[k] != b:
                users[v] = len(self.user)
                self.user.append(b)
                self.other.append(k)
        elif self.is_int[v] and not self.has[v]:
            n = self.f.num[v]
            t = self.f.type[v]
            size = self.f.shapes.bits[t]
            n = bits.wrap(n, size)
            self.has[v] = True
            self.lo[v] = self.hi[v] = n
            self.zeros[v] = bits.ctz(n, size) if n else size

    def read(self) -> None:
        f = self.f
        all_shapes = f.shapes.all
        for b in f.order:
            for n in f.insts[b]:
                args = f.args[n]
                for k in range(len(args)):
                    v = f.find(args[k])
                    args[k] = v
                    self.note(v, b, self.users)
                    if f.what[v] == INT:
                        self.marks.append(self.lo[v])
            out = f.out(b)
            self.outs[b] = out
            for e in out:
                to = f.to[e]
                self.into[to].append(e)
                given = f.given[e]
                for k in range(len(given)):
                    v = f.find(given[k])
                    given[k] = v
                    self.note(v, to, self.passed)
            last = f.last(b)
            if all_shapes[f.shape[last]].kind == BRIF and f.to[f.edges[last]] != f.to[f.edges[last] + 1]:
                self.asked(b, f.args[last][0])

    def asked(self, b: int, c: int) -> None:
        """Finds the comparison that the branch of block b asks for, and has b looked at again when more is known of its operands."""
        f = self.f
        c, turned = f.asked(c)
        if f.what[c] != MADE or f.num[c] < 0:
            return
        n = f.num[c]
        sh = f.shapes.all[f.shape[n]]
        if sh.kind != ICMP or sh.pred > SLE or not self.is_int[f.args[n][0]]:
            return
        self.asks[b] = n
        self.turned[b] = turned
        x, y = f.args[n]
        self.note(x, b, self.users)
        self.note(y, b, self.users)
        if sh.pred <= NE:
            for v, _ in self.low_zeros(x):
                self.note(v, b, self.users)
        for v in [x, y]:
            w, _ = self.doubled(v)
            if w >= 0:
                self.note(w, b, self.users)

    def low_zeros(self, x: int) -> list[tuple[int, int]]:
        """Where x is 0: the values that end in zeros then, and in how many. If x is `and(v, 7)`, v ends in three; and so both a and b if v
        is `or(a, b)`."""
        f = self.f
        n = f.num[x] if f.what[x] == MADE else -1
        if n < 0 or f.shapes.all[f.shape[n]].kind != AND:
            return []
        mask = f.args[n][1]
        k = low_bits(f.num[mask]) if f.what[mask] == INT else 0
        if k == 0:
            return []
        out: list[tuple[int, int]] = []
        todo = [f.args[n][0]]
        while todo:
            v = todo.pop()
            if f.what[v] != MADE:
                continue
            out.append((v, k))
            i = f.num[v]
            if i >= 0 and f.shapes.all[f.shape[i]].kind == OR:
                todo += f.args[i]
        return out

    def doubled(self, x: int) -> tuple[int, int]:
        """If x is `shl(w, k)`: w and k, k being a number. Else -1."""
        f = self.f
        n = f.num[x] if f.what[x] == MADE else -1
        if n < 0 or f.shapes.all[f.shape[n]].kind != SHL or f.what[f.args[n][1]] != INT or f.what[f.args[n][0]] != MADE:
            return -1, 0
        return f.args[n][0], f.num[f.args[n][1]] & (f.shapes.bits[f.type[x]] - 1)

    # ---- facts

    def fact(self, v: int, b: int) -> None:
        """What is known of v in block b: into a, b and z."""
        if not self.has[v]:
            t = self.f.type[v]
            self.a, self.b, self.z = self.least[t], self.most[t], 0
            if not self.is_int[v]:
                self.a = self.b = 0
            return
        lo, hi, z = self.lo[v], self.hi[v], self.zeros[v]
        k = self.about[v]
        if k >= 0:
            above, below = self.graph.above, self.graph.below
            place = above[b]
            while k >= 0:
                at = self.where[k]
                if at >= 0 and above[at] <= place < below[at]:
                    lo2 = self.more_lo[k]
                    hi2 = self.more_hi[k]
                    lo2 = lo if lo > lo2 else lo2
                    hi2 = hi if hi < hi2 else hi2
                    if lo2 <= hi2:
                        lo, hi = lo2, hi2
                        z = max(z, self.more_zeros[k])
                k = self.also[k]
        self.a, self.b, self.z = lo, hi, z

    def touch(self, v: int) -> None:
        k = self.users[v]
        while k >= 0:
            b = self.user[k]
            if b != self.now:  # (it reads it below)
                self.look(b)
            k = self.other[k]
        k = self.passed[v]
        while k >= 0:
            self.look(self.user[k])
            k = self.other[k]

    def look(self, b: int) -> None:
        """Block b is to be looked at again."""
        self.dirty[b] = True
        k = self.graph.rank[b]
        if k < self.next and k < self.again:
            self.again = k

    def grow(self, v: int, lo: int, hi: int, zeros: int) -> None:
        if not self.has[v]:
            self.has[v] = True
            self.lo[v], self.hi[v], self.zeros[v] = lo, hi, zeros
            self.touch(v)
            return
        old_lo, old_hi = self.lo[v], self.hi[v]
        lo = old_lo if old_lo < lo else lo
        hi = old_hi if old_hi > hi else hi
        zeros = min(zeros, self.zeros[v])
        if lo == old_lo and hi == old_hi and zeros == self.zeros[v]:
            return
        n = 0
        if self.heads:  # (what grows round a loop grows at its head)
            self.grown[v] += 1
            n = self.grown[v]
        if n > WIDEN:
            t = self.f.type[v]
            far = STEP * (n - WIDEN - 1)
            if lo < old_lo:
                least = self.least[t]
                if n <= END:
                    to = min(lo, LEAST if lo < LEAST >> far else lo << far)
                    for m in self.marks:
                        if least < m <= to:
                            least = m
                lo = least
            if hi > old_hi:
                most = self.most[t]
                if n <= END:
                    to = max(hi, MOST if hi > MOST >> far else hi << far)
                    for m in self.marks:
                        if to <= m < most:
                            most = m
                hi = most
        self.lo[v], self.hi[v], self.zeros[v] = lo, hi, zeros
        self.touch(v)

    def run(self) -> None:
        """Looks at each block that is reached and of which something changed, the first in the order first, until there is none: so a loop is
        done with before what comes behind it. Facts only grow, and at a loop's head each a few times."""
        order = self.graph.order
        self.dirty[0] = True
        while self.next < len(order):
            b = order[self.next]
            self.next += 1
            if self.dirty[b]:
                self.dirty[b] = False
                if b == 0 or any([self.taken[e] for e in self.into[b]]):
                    self.block(b)
            if self.next == len(order) and self.again < self.next:
                self.next, self.again = self.again, len(order)

    def block(self, b: int) -> None:
        f = self.f
        self.now = b
        takes = f.takes[b]
        ways = [e for e in self.into[b] if self.taken[e]]
        self.learn(b, self.said_on[ways[0]] if len(ways) == 1 else [])
        self.heads = any([self.graph.back_edge(f.source[e], b) for e in ways]) if takes else False
        for k in range(len(takes)):
            p = takes[k]
            if self.is_int[p]:
                for e in ways:
                    v = f.given[e][k]
                    self.fact(v, f.source[e])
                    if not self.is_int[v]:  # (an address, as a word)
                        self.a, self.b, self.z = self.least[f.type[p]], self.most[f.type[p]], 0
                    for w, lo, hi, z in self.said_on[e]:
                        if w == v:
                            self.a, self.b, self.z = max(self.a, lo), min(self.b, hi), max(self.z, z)
                    self.grow(p, self.a, self.b, self.z)
        self.heads = False
        for n in f.insts[b]:
            r = f.first[n]
            if r >= 0:
                self.result(n, r, b)
        for e in self.ways(b):
            said = self.say(b, e)
            to = f.to[e]
            if not self.taken[e]:
                self.taken[e] = True
                self.look(to)
            if said != self.said_on[e]:
                self.said_on[e] = said
                self.look(to)

    def learn(self, b: int, said: list[tuple[int, int, int, int]]) -> None:
        """What holds in block b and in those it dominates is this, and nothing it was told before."""
        old = self.told[b]
        if len(old) == len(said):
            same = True
            for i in range(len(old)):
                k = old[i]
                v, lo, hi, z = said[i]
                if self.of[k] != v or self.more_lo[k] != lo or self.more_hi[k] != hi or self.more_zeros[k] != z:
                    same = False
            if same:
                return
        for k in old:
            self.where[k] = -1
            self.touch(self.of[k])
        new: list[int] = []
        for v, lo, hi, z in said:
            k = len(self.where)
            self.where.append(b)
            self.of.append(v)
            self.more_lo.append(lo)
            self.more_hi.append(hi)
            self.more_zeros.append(z)
            self.also.append(self.about[v])
            self.about[v] = k
            new.append(k)
            self.touch(v)
        self.told[b] = new

    def ways(self, b: int) -> list[int]:
        """The edges a branch may take."""
        f = self.f
        last = f.last(b)
        sh = f.shapes.all[f.shape[last]]
        out = self.outs[b]
        if sh.kind == BRIF:
            self.fact(f.args[last][0], b)
            if self.a == 0 and self.b == 0:
                return [out[1]]
            return [out[0]] if self.a > 0 or self.b < 0 else out
        if sh.kind == SWITCH:
            self.fact(f.args[last][0], b)
            cases = sh.inst.cases
            return [out[k] for k in range(len(cases)) if self.a <= cases[k] <= self.b] + [out[-1]]
        return out

    # ---- what a branch tells

    def say(self, b: int, e: int) -> list[tuple[int, int, int, int]]:
        n = self.asks[b]
        if n < 0:
            return []
        f = self.f
        pred = f.shapes.all[f.shape[n]].pred
        holds = (e == f.edges[f.last(b)]) != self.turned[b]
        if not holds:
            pred = NOT[pred]
        x, y = f.args[n]
        self.fact(x, b)
        xlo, xhi, xz = self.a, self.b, self.z
        self.fact(y, b)
        ylo, yhi, yz = self.a, self.b, self.z
        out: list[tuple[int, int, int, int]] = []
        if pred == EQ and ylo == 0 and yhi == 0:
            for v, k in self.low_zeros(x):
                self.fact(v, b)
                out.append((v, self.a, self.b, max(self.z, k)))
        if f.what[x] == MADE and self.narrow(pred, xlo, xhi, xz, ylo, yhi, yz):
            out.append((x, self.a, self.b, self.z))
        if f.what[y] == MADE and self.narrow(TURNED[pred], ylo, yhi, yz, xlo, xhi, xz):
            out.append((y, self.a, self.b, self.z))
        # (what is said of a word that is a number twice, is said of the number)
        for v, lo, hi, _ in list(out):
            w, k = self.doubled(v)
            if w >= 0:
                self.fact(w, b)
                low = (lo >> k) + (1 if lo & (1 << k) - 1 else 0)
                if self.a >= LEAST >> k and self.b <= MOST >> k and max(self.a, low) <= min(self.b, hi >> k):
                    out.append((w, max(self.a, low), min(self.b, hi >> k), self.z))
        return out

    def narrow(self, pred: int, lo: int, hi: int, z: int, lo2: int, hi2: int, z2: int) -> bool:
        """The first, where `first pred second` holds: into a, b and z. False: it cannot hold."""
        step = 1 << min(z, z2, 62)  # both are multiples of it
        if pred == SLT:
            if hi2 < LEAST + step:
                return False
            hi = min(hi, hi2 - step)
        elif pred == SLE:
            hi = min(hi, hi2)
        elif pred == SGT:
            if lo2 > MOST - step:
                return False
            lo = max(lo, lo2 + step)
        elif pred == SGE:
            lo = max(lo, lo2)
        elif pred == EQ:
            lo, hi, z = max(lo, lo2), min(hi, hi2), max(z, z2)
        elif lo2 == hi2:
            if lo == hi == lo2:
                return False
            lo += step if lo == lo2 else 0
            hi -= step if hi == lo2 else 0
        self.a, self.b, self.z = lo, hi, z
        return lo <= hi

    # ---- the instructions: operands' ranges, the result's

    def result(self, n: int, r: int, b: int) -> None:
        f = self.f
        sh = f.shapes.all[f.shape[n]]
        kind = sh.kind
        args = f.args[n]
        t = f.type[r]
        if ADD <= kind <= SDIV or ADD_OVF <= kind <= MUL_OVF:
            self.fact(args[0], b)
            lo, hi, z = self.a, self.b, self.z
            self.fact(args[1], b)
            fits = self.two(kind, lo, hi, z, self.a, self.b, self.z, t)
            self.grow(r, self.a, self.b, self.z)
            if kind >= ADD_OVF:
                self.grow(r + 1, 0, 0 if fits else 1, 8 if fits else 0)
        elif kind == ICMP and self.is_int[args[0]]:
            self.fact(args[0], b)
            lo, hi = self.a, self.b
            self.fact(args[1], b)
            got = compare(sh.pred, lo, hi, self.a, self.b)
            self.grow(r, 1 if got == 1 else 0, 0 if got == 0 else 1, 8 if got == 0 else 0)
        elif kind == ICMP or kind == FCMP:
            self.grow(r, 0, 1, 0)
        elif SEXT <= kind <= TRUNC:
            self.fact(args[0], b)
            if kind == ZEXT and self.a < 0:
                self.a, self.b, self.z = 0, bits.low_mask(sh.bits), 0
            elif kind == TRUNC and (self.a < self.least[t] or self.b > self.most[t]):
                self.a, self.b, self.z = self.least[t], self.most[t], min(self.z, sh.bits)
            self.grow(r, self.a, self.b, min(self.z, sh.bits))
        elif kind == SELECT and self.is_int[r]:
            self.fact(args[0], b)
            lo, hi = self.a, self.b
            if not (lo == 0 and hi == 0):
                self.fact(args[1], b)
                self.grow(r, self.a, self.b, self.z)
            if lo <= 0 <= hi:
                self.fact(args[2], b)
                self.grow(r, self.a, self.b, self.z)
        elif kind == LOAD and sh.count:
            self.grow(r, 0, COUNT, 0)
        elif kind == LOAD and sh.truth:
            self.grow(r, 0, 2, 1)
        else:
            for i in range(len(sh.results)):
                if self.is_int[r + i] and not self.has[r + i]:
                    t = f.type[r + i]
                    self.grow(r + i, self.least[t], self.most[t], 0)

    def two(self, kind: int, lo: int, hi: int, z: int, lo2: int, hi2: int, z2: int, t: int) -> bool:
        """An operation on two ints: its result into a, b and z; and whether it is never too large for the type."""
        least, most, size = self.least[t], self.most[t], self.f.shapes.bits[t]
        zeros = 0
        over = False  # beyond 64 bits
        if kind == ADD or kind == ADD_OVF:
            zeros = min(z, z2)
            over = lo2 < 0 and lo < LEAST - lo2 or hi2 > 0 and hi > MOST - hi2
            if not over:
                lo, hi = lo + lo2, hi + hi2
        elif kind == SUB or kind == SUB_OVF:
            zeros = min(z, z2)
            over = hi2 > 0 and lo < LEAST + hi2 or lo2 < 0 and hi > MOST + lo2
            if not over:
                lo, hi = lo - hi2, hi - lo2
        elif kind == MUL or kind == MUL_OVF:
            zeros = z + z2
            over = too_much(lo, lo2) or too_much(lo, hi2) or too_much(hi, lo2) or too_much(hi, hi2)
            if not over:
                p, q, r, s = lo * lo2, lo * hi2, hi * lo2, hi * hi2
                lo, hi = min(p, q, r, s), max(p, q, r, s)
        elif kind == AND:
            zeros = max(z, z2)
            if lo < 0 and lo2 < 0:
                lo, hi = least, most
            else:
                hi = min(hi, hi2) if lo >= 0 and lo2 >= 0 else hi if lo >= 0 else hi2
                lo = 0
                if zeros > 62 or hi < 1 << zeros:  # (a mask below the lowest bit that may be set)
                    hi, zeros = 0, size
        elif kind == OR or kind == XOR:
            zeros = min(z, z2)
            if lo < 0 or lo2 < 0:
                lo, hi = least, most
            else:
                lo, hi = 0, bits.low_mask(max(hi, hi2).bit_length() + 1)
        elif kind == SREM:
            top = MOST if lo2 == LEAST else max(abs(lo2), abs(hi2)) - 1
            if top < 0:
                lo, hi = least, most
            else:
                lo, hi, zeros = max(min(lo, 0), -top), min(max(hi, 0), top), min(z, z2)
        elif kind == SDIV:
            if lo2 == hi2 and lo2 > 0:
                # (towards 0, which // is not below it)
                lo, hi = lo // lo2 + (1 if lo < 0 and lo % lo2 != 0 else 0), hi // lo2 + (1 if hi < 0 and hi % lo2 != 0 else 0)
            else:
                lo, hi = least, most
        else:  # a shift
            n = lo2 & (size - 1) if lo2 == hi2 else -1
            if kind == SHL and n >= 0:
                zeros = z + n
                over = lo < LEAST >> n or hi > MOST >> n
                if not over:
                    lo, hi = lo << n, hi << n
            elif kind == LSHR and not (lo >= 0 and n >= 0):
                lo, hi = (0, bits.low_mask(size - n + 1)) if n > 0 else (least, most)
            elif kind == SHL:
                lo, hi = least, most
            elif n < 0:
                lo, hi = min(lo, 0), max(hi, 0)
            else:
                lo, hi, zeros = lo >> n, hi >> n, max(z - n, 0)
        self.z = min(zeros, size)
        if over or lo < least or hi > most:  # it may have wrapped
            self.a, self.b = least, most
            return False
        self.a, self.b = lo, hi
        return True

    # ---- what is made of it

    def one(self, v: int, b: int) -> int:
        """The number that v is in block b, or v."""
        f = self.f
        if f.what[v] != MADE or not self.is_int[v] or not self.has[v]:
            return v
        self.fact(v, b)
        return f.number(f.shapes.core[f.type[v]], self.a) if self.a == self.b else v

    def apply(self) -> None:
        """Puts numbers for what is one, and a cheaper instruction for a division; branches that are decided go one way."""
        f = self.f
        decided = False
        for b in f.order:
            ways = self.ways(b)
            for n in f.insts[b]:
                sh = f.shapes.all[f.shape[n]]
                args = f.args[n]
                if sh.kind == SREM or sh.kind == SDIV:
                    self.fact(args[0], b)
                    low = self.a
                    by = self.one(args[1], b)
                    m = f.num[by] if f.what[by] == INT else 0
                    if low >= 0 and m > 0 and m & (m - 1) == 0:
                        # what is not negative is divided by a power of two with a shift
                        t = f.type[by]
                        f.shape[n] = f.shapes.like(f.shape[n], "and" if sh.kind == SREM else "ashr")
                        f.args[n] = [self.one(args[0], b), f.number(t, m - 1 if sh.kind == SREM else m.bit_length() - 1)]
                        continue
                for k in range(len(args)):
                    if f.what[args[k]] == MADE:
                        args[k] = self.one(args[k], b)
                if sh.kind in [ADD, SUB, OR, XOR] and f.is_int(args[1], 0):
                    f.same[f.first[n]] = args[0]
                elif sh.kind in [ADD, OR, XOR] and f.is_int(args[0], 0):
                    f.same[f.first[n]] = args[1]
                if sh.kind == SELECT and f.what[args[0]] == INT:
                    f.same[f.first[n]] = args[1 if f.num[args[0]] else 2]
            for e in self.outs[b]:
                given = f.given[e]
                for k in range(len(given)):
                    if f.what[given[k]] == MADE:
                        given[k] = self.one(given[k], b)
            if len(ways) == 1 and len(self.outs[b]) > 1:
                last = f.last(b)
                f.shape[last] = f.shapes.br
                f.args[last] = []
                f.edges[last] = ways[0]
                decided = True
        if decided:
            f.drop_unreached()


def compare(pred: int, lo: int, hi: int, lo2: int, hi2: int) -> int:
    """What `a pred b` is: 1, 0, or 2 for either."""
    if pred >= ULT:
        if lo < 0 or lo2 < 0:
            return 2
        pred = [SLT, SGE, SGT, SLE][pred - ULT]
    if pred == SLT or pred == SGE:
        got = 1 if hi < lo2 else 0 if lo >= hi2 else 2
    elif pred == SGT or pred == SLE:
        got = 1 if lo > hi2 else 0 if hi <= lo2 else 2
    else:
        got = 1 if lo == hi == lo2 == hi2 else 0 if hi < lo2 or hi2 < lo else 2
    return 1 - got if got < 2 and pred in [SGE, SLE, NE] else got


def too_much(a: int, b: int) -> bool:
    """Whether the product has more than 64 bits."""
    if -(1 << 31) <= a <= 1 << 31 and -(1 << 31) <= b <= 1 << 31 or a == 0 or b == 0:
        return False
    if a == LEAST or b == LEAST:
        return True
    return abs(a) > MOST // abs(b)


def low_bits(n: int) -> int:
    """k, if n is k ones in the low bits; else 0."""
    return n.bit_length() if n > 0 and n & (n + 1) == 0 else 0


def find_ranges(f: Flat) -> Ranges:
    r = Ranges(f)
    for p in f.params:
        if r.is_int[p]:
            r.grow(p, r.least[f.type[p]], r.most[f.type[p]], 0)
    r.run()
    r.apply()
    return r


def ranges(module: Module, table: Table, assumed: dict[str, dict[str, Range]]) -> None:
    """`assumed`: what is known of functions' parameters, by the function and the parameter."""
    kit = Kit(table)
    for i in range(len(module.functions)):
        fn = module.functions[i]
        if fn.blocks:
            f = flatten(kit, fn, module)
            r = Ranges(f)
            some = assumed.get(fn.name, {})
            for p in f.params:
                t = f.type[p]
                known = some.get(f.names[p], Range(r.least[t], r.most[t]))
                if r.is_int[p]:
                    r.grow(p, known.lo, known.hi, known.zeros)
                    r.marks += [known.lo, known.hi]
            r.run()
            r.apply()
            new = unflatten(f)
            fn.blocks = new.blocks


RANGES = Pass("ranges", lambda module, table: ranges(module, table, {}), ["core-types"], [])
