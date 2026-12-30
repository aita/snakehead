# SPDX-License-Identifier: MIT
"""Registers as Go's compiler gives them (cmd/compile/internal/ssa/regalloc.go), in short: one walk
forward over SSA, block by block. A value that is read is brought into a register; where none is
free, the value whose next use is farthest leaves its own. It is stored at most once, at a place
that dominates every reload; a constant is made again instead. A block begins with the registers
of one predecessor, and the other edges into it get the moves that make theirs the same.

Not as in Go: a value is in one register at a time, no register is kept free for a later wish, and
each stored value has a place on the stack to itself. Of our own: what the unit found in a VM
register is reloaded from there, and an exit's state reads a value wherever it is."""

from __future__ import annotations

from step0.code import (
    ADDI, ADDO, ENTRY, F, FADD, ICMP, KF, KI, LEAVE, MOVI, MOVSDK, NONE, PARAM, SMALL, SUBI, SUBO, TESTI, Unit,
)  # fmt: skip
from step0.x86 import HOME, POOL, SLOT, X86, XPOOL

FAR = 100  # how much farther a use is that is on an unlikely way: a loop's end, an exit


class GoX86(X86):
    def __init__(self, u: Unit, regs: int, fail: int, every: int, lose: bool, home: bool) -> None:
        super().__init__(u, max(regs, 3), fail, every, lose)
        n = len(u.vals)
        self.home = home
        self.where = [-1] * n  # its register now, 16 and up the xmms
        self.slot = [-1] * n
        self.on_stack = [False] * n  # a parameter that its edges store
        self.def_block = [0] * n
        self.stored = [-1] * n  # the block that dominates all reloads so far; -1: none
        # by instruction: its places, its state's, and what is brought into registers before it
        self.la = [-1] * n
        self.lb = [-1] * n
        self.ld = [-1] * n
        self.at_state: list[list[int]] = [[] for _ in range(n)]
        self.pre: list[list[int]] = [[] for _ in range(n)]  # (to, from, value)...
        self.store_after = [False] * n
        # by block
        m = len(u.blocks)
        self.end_pre: list[list[int]] = [[] for _ in range(m)]
        self.end_a = [-1] * m
        self.end_b = [-1] * m
        self.end_state: list[list[int]] = [[] for _ in range(m)]
        self.start_regs: list[list[int]] = [[] for _ in range(m)]
        self.end_regs: list[list[int]] = [[] for _ in range(m)]
        self.store_first: list[list[int]] = [[] for _ in range(m)]
        self.preds: list[list[int]] = [[] for _ in range(m)]
        self.idom = [0] * m
        self.depth = [0] * m
        self.level = [0] * m  # in the dominator tree
        self.is_head = [False] * m
        self.live_v: list[list[int]] = [[] for _ in range(m)]  # what is live at a block's start, its parameters too
        self.live_d: list[list[int]] = [[] for _ in range(m)]  # ... and how far its next use is
        self.dist = [-1] * n
        self.seen: list[int] = []
        # the uses of the block at hand, a list for each value
        self.first = [-1] * n
        self.use_at: list[int] = []
        self.use_far: list[int] = []
        self.use_next: list[int] = []
        self.n = 0
        self.used = [False] * 32
        self.want = [-1] * n  # the register a value had best be in at the block's end
        self.kept_for = [-1] * 32  # ... and by register, how many such values are still to come
        self.stores = 0  # figures: stores, reloads, moves at edges, each times 8 for every loop it is in
        self.reloads = 0
        self.shuffles = 0

    # -- the shape of the unit

    def shape(self) -> None:
        u = self.u
        for n, b in enumerate(u.blocks):
            if b.to0 > 0:
                self.preds[b.to0].append(n)
            if b.to1 > 0:
                self.preds[b.to1].append(n)
        changed = True
        while changed:
            changed = False
            for n in range(1, len(u.blocks)):
                d = -1
                for p in self.preds[n]:
                    if p < n or self.level[p] > 0:
                        d = p if d < 0 else self.common(d, p)
                if self.idom[n] != d or self.level[n] != self.level[d] + 1:
                    self.idom[n] = d
                    self.level[n] = self.level[d] + 1
                    changed = True
        for h in range(1, len(u.blocks)):
            body = [False] * len(u.blocks)
            work: list[int] = []
            for p in self.preds[h]:
                if p >= h:
                    self.is_head[h] = True
                    work.append(p)
            if not self.is_head[h]:
                continue
            body[h] = True
            while len(work) > 0:
                p = work.pop()
                if not body[p]:
                    body[p] = True
                    work += self.preds[p]
            for n in range(len(body)):
                if body[n]:
                    self.depth[n] += 1

    def common(self, a: int, b: int) -> int:
        while a != b:
            if self.level[a] >= self.level[b] and a != 0:
                a = self.idom[a]
            else:
                b = self.idom[b]
        return a

    def far(self, n: int, to: int) -> int:
        """How long the way from block n to its successor is."""
        if self.u.blocks[to].end == LEAVE or self.depth[to] < self.depth[n]:
            return FAR
        return 1 if self.u.blocks[n].end < ICMP else 10

    # -- what is live, and how far its next use is

    def constant_only(self, v: int) -> bool:
        op = self.u.vals[v].op
        return op == KI or op == KF

    def nearer(self, v: int, d: int) -> None:
        if self.constant_only(v):
            return
        if self.dist[v] < 0:
            self.seen.append(v)
            self.dist[v] = d
        elif d < self.dist[v]:
            self.dist[v] = d

    def out_of(self, n: int, size: int) -> None:
        """The uses behind block n, from its successors' starts, into `dist`."""
        b = self.u.blocks[n]
        for second in (False, True):
            to = b.to1 if second else b.to0
            if to <= 0:
                continue
            args = b.args1 if second else b.args0
            params = len(self.u.blocks[to].params)
            w = size + self.far(n, to)
            vs = self.live_v[to]
            ds = self.live_d[to]
            for k in range(len(vs)):
                if k < params:
                    self.nearer(args[k], w + ds[k])
                else:
                    self.nearer(vs[k], w + ds[k])
            for k in range(len(vs), params):  # (a head not seen yet)
                self.nearer(args[k], w)

    def live(self) -> None:
        u = self.u
        changed = True
        while changed:
            changed = False
            for n in range(len(u.blocks) - 1, -1, -1):
                b = u.blocks[n]
                size = len(b.insts)
                self.out_of(n, size)
                if b.a >= 0:
                    self.dist_at(b.a, size)
                if b.b >= 0:
                    self.dist_at(b.b, size)
                if b.end == LEAVE:
                    for v in u.states[b.state].vals:
                        self.nearer(v, size + FAR)
                for k in range(size - 1, -1, -1):
                    v = b.insts[k]
                    i = u.vals[v]
                    self.dist[v] = -2 if self.dist[v] >= 0 else -1  # (seen already, and not live above)
                    if i.state >= 0:
                        for w in u.states[i.state].vals:
                            self.dist_at_most(w, k + FAR)
                    if i.a >= 0:
                        self.dist_at(i.a, k)
                    if i.b >= 0:
                        self.dist_at(i.b, k)
                vs: list[int] = []
                ds: list[int] = []
                for p in b.params:
                    vs.append(p)
                    ds.append(self.dist[p] if self.dist[p] >= 0 else size + FAR)
                    if self.dist[p] >= 0:
                        self.dist[p] = -2
                for v in self.seen:
                    if self.dist[v] >= 0:
                        vs.append(v)
                        ds.append(self.dist[v])
                    self.dist[v] = -1
                self.seen.clear()
                old = self.live_d[n]
                if len(old) != len(ds) or self.total(old) != self.total(ds):
                    changed = True
                    self.live_v[n] = vs
                    self.live_d[n] = ds

    def total(self, ds: list[int]) -> int:
        t = 0
        for d in ds:
            t += d
        return t

    def dist_at(self, v: int, k: int) -> None:
        if self.constant_only(v):
            return
        if self.dist[v] == -1:
            self.seen.append(v)
        self.dist[v] = k

    def dist_at_most(self, v: int, k: int) -> None:
        if self.dist[v] < 0 or k < self.dist[v]:
            self.dist_at(v, k)

    # -- the uses within a block

    def push_use(self, v: int, at: int, far: int) -> None:
        if self.constant_only(v):
            return
        h = self.first[v]
        if h >= 0 and self.use_far[h] < far:
            far = self.use_far[h]
        self.use_at.append(at)
        self.use_far.append(far)
        self.use_next.append(h)
        self.first[v] = len(self.use_at) - 1

    def pop(self, v: int) -> None:
        """One use less; a value without another gives its register back."""
        if self.constant_only(v):
            return
        self.first[v] = self.use_next[self.first[v]]
        if self.first[v] < 0:
            self.let_go(v)

    def uses_of(self, n: int) -> None:
        u = self.u
        b = u.blocks[n]
        size = len(b.insts)
        self.use_at.clear()
        self.use_far.clear()
        self.use_next.clear()
        self.out_of(n, size)
        for v in self.seen:
            self.push_use(v, size + 1, self.dist[v])
            self.dist[v] = -1
        self.seen.clear()
        if b.end == LEAVE:
            for v in u.states[b.state].vals:
                self.push_use(v, size, size + FAR)
        if b.b >= 0:
            self.push_use(b.b, size, size)
        if b.a >= 0:
            self.push_use(b.a, size, size)
        for k in range(size - 1, -1, -1):
            i = u.vals[b.insts[k]]
            if i.state >= 0:
                for w in u.states[i.state].vals:
                    self.push_use(w, k, k + FAR)
            if i.b >= 0:
                self.push_use(i.b, k, k)
            if i.a >= 0:
                self.push_use(i.a, k, k)

    # -- registers

    def let_go(self, v: int) -> None:
        r = self.where[v]
        if r >= 0:
            self.holds[r] = -1
            self.where[v] = -1

    def take(self, v: int, r: int) -> None:
        self.holds[r] = v
        self.where[v] = r
        self.used[r] = True

    def free_one(self, xmm: bool, wish: int) -> int:
        if wish >= 0 and self.holds[wish] < 0:
            return wish
        pool = XPOOL if xmm else POOL
        base = 16 if xmm else 0
        other = -1
        for k in range(min(len(pool), self.regs)):
            r = base + pool[k]
            if self.holds[r] < 0:
                if self.kept_for[r] <= 0:
                    return r
                if other < 0:
                    other = r
        return other

    def farthest(self, xmm: bool, keep1: int, keep2: int) -> int:
        """The register whose value is read last; -1: there is none but the two."""
        pool = XPOOL if xmm else POOL
        base = 16 if xmm else 0
        best = -1
        far = -1
        for k in range(min(len(pool), self.regs)):
            r = base + pool[k]
            w = self.holds[r]
            if w == keep1 or w == keep2:
                continue
            d = self.use_far[self.first[w]]
            if d > far:
                far = d
                best = r
        return best

    def wish(self, v: int) -> int:
        """Where v is best: in the register of the parameter it goes to, or that it came from."""
        if self.want[v] >= 0:
            return self.want[v]
        h = self.hint[v]
        if h < 0:
            return -1
        r = self.where[h]
        if r < 0 and self.u.vals[h].op == PARAM and len(self.start_regs[self.def_block[h]]) > 0:
            regs = self.start_regs[self.def_block[h]]
            for x in range(32):
                if regs[x] == h:
                    return x
        return r

    def register(self, v: int, keep1: int, keep2: int) -> int:
        xmm = self.u.vals[v].ty == F
        r = self.free_one(xmm, self.wish(v))
        if r < 0:
            r = self.farthest(xmm, keep1, keep2)
            self.let_go(self.holds[r])
        self.take(v, r)
        return r

    def memory(self, v: int) -> int:
        """Where v is when it is in no register: -1 a constant."""
        i = self.u.vals[v]
        if i.op == MOVI or i.op == MOVSDK or i.op == KI or i.op == KF:
            return -1
        if self.home:
            if i.op == ENTRY:
                return HOME + i.imm
            if i.op == SMALL and self.u.vals[i.a].op == ENTRY:
                return HOME + self.u.vals[i.a].imm
        if self.slot[v] < 0:
            self.slot[v] = SLOT + self.slots
            self.slots += 1
        return self.slot[v]

    def from_memory(self, v: int, n: int) -> int:
        """The same, read in block n: v has to have been stored."""
        at = self.memory(v)
        if SLOT <= at < HOME and not self.on_stack[v]:
            self.stored[v] = n if self.stored[v] < 0 else self.common(self.stored[v], n)
        return at

    def now(self, v: int, n: int) -> int:
        r = self.where[v]
        return r & 15 if r >= 0 else self.from_memory(v, n)

    def bring(self, v: int, other: int, pre: list[int]) -> int:
        if self.where[v] >= 0:
            return self.where[v] & 15
        at = self.from_memory(v, self.n)
        r = self.register(v, v, other) & 15
        pre.append(r)
        pre.append(at)
        pre.append(v)
        self.reloads += 1 << 3 * self.depth[self.n]
        return r

    # -- a block

    def begin_with(self, n: int) -> None:
        """The registers at its start: those of a predecessor, but for what this block does not want."""
        u = self.u
        b = u.blocks[n]
        for r in range(32):
            w = self.holds[r]
            if w >= 0:
                self.where[w] = -1
                self.holds[r] = -1
        p = -1
        for q in self.preds[n]:
            if q < n:
                p = q
        args: list[int] = []
        if p >= 0:
            args = u.blocks[p].args0 if u.blocks[p].to0 == n else u.blocks[p].args1
            for r in range(32):
                w = self.end_regs[p][r]
                if w < 0 or self.first[w] < 0:
                    continue
                # (what a loop does not read had to be loaded again at each way round)
                if self.is_head[n] and self.use_far[self.first[w]] >= FAR:
                    continue
                self.take(w, r)
            was = [-1] * len(args)
            for r in range(32):
                for k in range(len(args)):
                    if self.end_regs[p][r] == args[k]:
                        was[k] = r
            left: list[int] = []
            for k, x in enumerate(b.params):
                self.def_block[x] = n
                if self.first[x] < 0:
                    self.push_use(x, 0, FAR)  # (nothing reads it: it is let go of at once)
                    self.on_stack[x] = True
                    self.memory(x)
                    self.first[x] = -1
                elif was[k] >= 0 and self.holds[was[k]] < 0 and (was[k] >= 16) == (u.vals[x].ty == F):
                    self.take(x, was[k])
                else:
                    left.append(x)
            for x in left:
                xmm = u.vals[x].ty == F
                r = self.free_one(xmm, -1)
                if r < 0:
                    r = self.farthest(xmm, -1, -1)
                    if self.use_far[self.first[self.holds[r]]] <= self.use_far[self.first[x]]:
                        self.on_stack[x] = True
                        self.memory(x)
                        continue
                    w = self.holds[r]
                    self.let_go(w)
                    if u.vals[w].op == PARAM and self.def_block[w] == n:
                        self.on_stack[w] = True
                        self.memory(w)
                self.take(x, r)
            if self.is_head[n]:  # what the loop reads comes into what is left, once, before it
                for k in range(len(b.params), len(self.live_v[n])):
                    w = self.live_v[n][k]
                    if self.where[w] < 0 and self.live_d[n][k] < FAR:
                        r = self.free_one(u.vals[w].ty == F, -1)
                        if r >= 0:
                            self.take(w, r)
        self.start_regs[n] = self.holds.copy()
        self.desired(n)

    def desired(self, n: int) -> None:
        """What goes to a block whose registers are settled had best be made in them; and so what it is made of,
        where the machine writes over an operand."""
        u = self.u
        b = u.blocks[n]
        for r in range(32):
            self.kept_for[r] = 0
        for second in (False, True):
            to = b.to1 if second else b.to0
            if to <= 0 or len(self.start_regs[to]) == 0:
                continue
            args = b.args1 if second else b.args0
            params = u.blocks[to].params
            for r in range(32):
                w = self.start_regs[to][r]
                if w < 0:
                    continue
                for k in range(len(params)):
                    if params[k] == w and self.want[args[k]] < 0:
                        self.want[args[k]] = r
        for k in range(len(b.insts) - 1, -1, -1):
            v = b.insts[k]
            r = self.want[v]
            if r >= 0:
                self.kept_for[r] += 1
                a = u.vals[v].a
                if a >= 0 and self.want[a] < 0 and (u.vals[a].ty == F) == (r >= 16):
                    self.want[a] = r

    def block(self, n: int) -> None:
        u = self.u
        b = u.blocks[n]
        self.n = n
        self.uses_of(n)
        self.begin_with(n)
        for k, v in enumerate(b.insts):
            i = u.vals[v]
            self.def_block[v] = n
            if i.a >= 0:
                self.la[v] = self.bring(i.a, i.b, self.pre[v])
            if i.b >= 0:
                self.lb[v] = self.bring(i.b, i.a, self.pre[v])
            ra = self.where[i.a] if i.a >= 0 else -1
            rb = self.where[i.b] if i.b >= 0 else -1
            if i.b >= 0:
                self.first[i.b] = self.use_next[self.first[i.b]]
            if i.a >= 0:
                self.first[i.a] = self.use_next[self.first[i.a]]
            if i.ty != NONE and i.op != TESTI:
                self.result(v, k, ra, rb)
            else:
                self.end_use(i.a)
                self.end_use(i.b)
            if i.state >= 0:
                vals = u.states[i.state].vals
                undone = i.a if i.a >= 0 and self.ld[v] >= 0 and self.where[i.a] < 0 and self.undoable(i.op) and self.ld[v] == self.la[v] else -1
                locs = self.at_state[v]
                for w in vals:
                    locs.append(self.ld[v] if w == undone and self.only_here(w, k) else self.now(w, n))
                for w in vals:
                    self.pop(w)
            if i.ty != NONE and i.op != TESTI and self.first[v] < 0:
                self.let_go(v)
        size = len(b.insts)
        if b.a >= 0:
            self.end_a[n] = self.bring(b.a, b.b, self.end_pre[n])
        if b.b >= 0:
            self.end_b[n] = self.bring(b.b, b.a, self.end_pre[n])
        if b.a >= 0:
            self.pop(b.a)
        if b.b >= 0:
            self.pop(b.b)
        if b.end == LEAVE:
            for w in u.states[b.state].vals:
                self.end_state[n].append(self.now(w, n))
            for w in u.states[b.state].vals:
                self.pop(w)
        self.end_regs[n] = self.holds.copy()
        for v in self.live_v[n]:
            self.first[v] = -1
        for v in b.insts:
            self.first[v] = -1

    def end_use(self, v: int) -> None:
        if v >= 0 and self.first[v] < 0:
            self.let_go(v)

    def undoable(self, op: int) -> bool:
        return op == ADDO or op == SUBO or op == ADDI or op == SUBI

    def only_here(self, v: int, k: int) -> bool:
        """Nothing reads v but the state of the instruction at hand."""
        h = self.first[v]
        while h >= 0 and self.use_at[h] == k:
            h = self.use_next[h]
        return h < 0

    def result(self, v: int, k: int, ra: int, rb: int) -> None:
        """v's register: its first operand's where that is read no more, for the machine writes there."""
        i = self.u.vals[v]
        a = i.a
        xmm = i.ty == F
        r = -1
        w = self.want[v]
        if w >= 0:
            self.kept_for[w] -= 1
        if a >= 0 and (ra >= 16) == xmm:
            if self.first[a] < 0 or (self.undoable(i.op) and a != i.b and self.only_here(a, k)):
                r = ra
                gone = self.first[a] < 0  # (else its exit takes it back out of v's register)
                self.let_go(a)
                if gone and w >= 0 and self.holds[w] < 0:
                    r = w  # (a move now, in place of one at the edge)
        if r < 0 and i.b >= 0 and self.first[i.b] < 0 and (rb >= 16) == xmm and i.op != SUBO and i.op != FADD + 1:
            r = rb
            self.let_go(i.b)
        if r >= 0:
            self.take(v, r)
        else:
            r = self.register(v, a, i.b)
        self.ld[v] = r & 15
        self.end_use(a)
        self.end_use(i.b)

    # -- the stores

    def place_stores(self) -> None:
        """Each stored value once: as late as all reloads allow, but in no deeper loop than where it is made."""
        for v in range(len(self.stored)):
            at = self.stored[v]
            if at < 0:
                continue
            d = self.def_block[v]
            best = -1
            while at != d:
                if v in self.start_regs[at] and (best < 0 or self.depth[at] < self.depth[best]):
                    best = at
                at = self.idom[at]
            if best >= 0 and self.depth[best] <= self.depth[d]:
                self.store_first[best].append(v)
                self.stores += 1 << 3 * self.depth[best]
            else:
                if self.u.vals[v].op == PARAM:
                    self.store_first[d].append(v)
                else:
                    self.store_after[v] = True
                self.stores += 1 << 3 * self.depth[d]

    # -- the edges

    def at_end(self, v: int, n: int) -> int:
        regs = self.end_regs[n]
        for r in range(32):
            if regs[r] == v:
                return r & 15
        return self.from_memory(v, n)

    def add_move(self, to: int, at: int, v: int) -> None:
        if to != at:
            self.source.append(at)
            self.target.append(to)
            self.moved.append(v)

    def edge(self, n: int, second: bool) -> None:
        b = self.u.blocks[n]
        to = b.to1 if second else b.to0
        args = b.args1 if second else b.args0
        params = self.u.blocks[to].params
        self.source.clear()
        self.target.clear()
        self.moved.clear()
        regs = self.start_regs[to]
        for r in range(32):
            w = regs[r]
            if w < 0:
                continue
            v = w
            for k in range(len(params)):
                if params[k] == w:
                    v = args[k]
            if self.end_regs[n][r] != v:
                self.add_move(r & 15, self.at_end(v, n), v)
        for k in range(len(params)):
            if self.on_stack[params[k]]:
                self.add_move(self.slot[params[k]], self.at_end(args[k], n), args[k])

    # -- all of it

    def intervals(self) -> None:
        self.shape()
        self.live()
        for b in self.u.blocks:
            for k, p in enumerate(self.u.blocks[b.to0].params if b.to0 > 0 else []):
                self.near(p, b.args0[k])
            for k, p in enumerate(self.u.blocks[b.to1].params if b.to1 > 0 else []):
                self.near(p, b.args1[k])

    def allocate(self) -> None:
        blocks = self.u.blocks
        for n in range(len(blocks)):
            self.block(n)
        for n, b in enumerate(blocks):  # (what the edges reload has to be known before the stores are placed)
            if b.to0 > 0:
                self.edge(n, False)
                self.shuffles += len(self.source) << 3 * min(self.depth[n], self.depth[b.to0])
            if b.to1 > 0:
                self.edge(n, True)
                self.shuffles += len(self.source) << 3 * min(self.depth[n], self.depth[b.to1])
        self.place_stores()

    def callee_saved(self) -> list[bool]:
        return self.used[:16]

    def bring_in(self, pre: list[int]) -> None:
        for k in range(0, len(pre), 3):
            v = pre[k + 2]
            if pre[k + 1] < 0:
                self.load(pre[k], v)
            else:
                self.move(pre[k], pre[k + 1], self.u.vals[v].ty == F)

    def begin(self, n: int) -> None:
        for v in self.store_first[n]:
            for r in range(32):
                if self.start_regs[n][r] == v:
                    self.move(self.slot[v], r & 15, r >= 16)

    def place(self, v: int) -> None:
        self.bring_in(self.pre[v])
        self.locate(v)

    def locate(self, v: int) -> None:
        i = self.u.vals[v]
        if i.a >= 0:
            self.loc[i.a] = self.la[v]
        if i.b >= 0:
            self.loc[i.b] = self.lb[v]
        self.loc[v] = self.ld[v]
        self.snap = self.at_state[v]

    def made(self, v: int) -> None:
        if self.store_after[v]:
            self.move(self.slot[v], self.ld[v], self.u.vals[v].ty == F)

    def finish(self, n: int) -> None:
        b = self.u.blocks[n]
        self.bring_in(self.end_pre[n])
        if b.a >= 0:
            self.loc[b.a] = self.end_a[n]
        if b.b >= 0:
            self.loc[b.b] = self.end_b[n]
        self.snap = self.end_state[n]
