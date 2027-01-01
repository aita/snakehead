# SPDX-License-Identifier: MIT
"""A function held in numbers: MIR for whoever has microseconds.

A value, a block, an edge and an instruction is a number, and what is known of it is in lists by that number; an instruction's
operands are values, constants too. What an instruction is, is its shape (`shape.py`). **It is MIR all the same**: `flatten` and
`unflatten` go from the named form (`ir.py`) and back, and the text is the named form's.

- A value that turns out to be another is not replaced where it stands: `same` says so, and whoever reads asks `find`.
- An edge's arguments are the edge's own; `ein` and the like are not kept: a pass that wants the ways in counts them.

The class also builds. What is built is worked out where its operands are constants, and an op's body is put in place at once,
from its `Template`: a branch in it that is decided is not made, nor a block with one way in, nor a parameter that is always the same.
"""

from __future__ import annotations

from snkbe.bits import bits_float, float_bits, wrap
from snkbe.cfg import Graph, reach
from snkbe.expand import ERASE, EXPAND, Linker
from snkbe.ir import Block, FloatConst, Function, Inst, IntConst, Module, Operand, Sym, Target, Value, type_of
from snkbe.layout import DataLayout, MirError, Struct
from snkbe.machine import Scalar
from snkbe.params import PARAMS
from snkbe.shape import *
from snkbe.simplify import SIMPLIFY
from snkbe.table import Table
from snkbe.thread import THREAD
from snkbe.ty import CODE, DATA

NEUTRAL = [ADD, SUB, OR, XOR, SHL, ASHR, LSHR, PTRADD]

# what a value is
MADE, INT, FLOAT, SYM = 0, 1, 2, 3


def float_word(x: float) -> int:
    """A float's bits as a signed number."""
    return wrap(float_bits(x, 64), 64)


class Kit(Shapes):
    """The shapes, and the bodies of ops made ready."""

    def __init__(self, table: Table) -> None:
        super().__init__(table)
        self.templates: dict[int, Flat] = {}
        self.structs: dict[str, Struct] = {}  # those that the bodies speak of
        self.declared: dict[int, Function] = {}  # by the shape of its call: a function that whoever builds has declared


class Flat:
    def __init__(self, shapes: Kit, name: str) -> None:
        self.shapes = shapes
        self.name = name
        self.params: list[int] = []
        self.results: list[int] = []  # types
        # values
        self.type: list[int] = []
        self.what: list[int] = []  # MADE by an instruction or a block, or a constant
        self.num: list[int] = []  # an INT's value, a FLOAT's bits, a SYM's place in `symbols`; of what is MADE: its instruction, or -1
        self.same: list[int] = []
        self.ints: dict[int, int] = {}  # a small constant, 64 times it and its type: its value
        self.symbols: list[str] = []
        # instructions
        self.shape: list[int] = []
        self.args: list[list[int]] = []
        self.first: list[int] = []  # its first result; the others are behind it
        self.edges: list[int] = []  # its first edge; the others are behind it
        self.line: list[int] = []
        # edges
        self.to: list[int] = []
        self.source: list[int] = []
        self.given: list[list[int]] = []  # a value for each of the block's parameters
        # blocks
        self.insts: list[list[int]] = []
        self.takes: list[list[int]] = []  # parameters
        self.order: list[int] = []
        self.exits: dict[int, bool] = {}  # those that whoever built it says are ways out, which are seldom taken
        self.seldom: dict[int, bool] = {}  # ... and that are seldom done and go on
        # building
        self.here = -1  # the block at hand; -1: nothing leads here, and what is built is not kept
        self.at = 0  # the line
        self.plain = False  # what is built stays as it is said: nothing is worked out, and an op is an instruction
        self.none: list[int] = []  # an empty list, which nobody changes
        self.uses: dict[str, Function] = {}  # the functions that bodies of ops call
        # names, where it was made from the named form
        self.names: dict[int, str] = {}
        self.block_names: dict[int, str] = {}

    # ---- values

    def fresh(self, t: int, inst: int = -1) -> int:
        n = len(self.type)
        self.type.append(t)
        self.what.append(MADE)
        self.num.append(inst)
        self.same.append(n)
        return n

    def constant(self, what: int, t: int, n: int) -> int:
        v = self.fresh(t, n)
        self.what[v] = what
        return v

    def number(self, t: int, n: int) -> int:
        if -(1 << 40) < n < 1 << 40:
            key = n * 64 + t
            v = self.ints.get(key, -1)
            if v < 0:
                v = self.constant(INT, t, n)
                self.ints[key] = v
            return v
        return self.constant(INT, t, n)

    def real(self, t: int, x: float) -> int:
        return self.constant(FLOAT, t, float_word(x))

    def symbol(self, t: int, name: str) -> int:
        self.symbols.append(name)
        return self.constant(SYM, t, len(self.symbols) - 1)

    def find(self, v: int) -> int:
        same = self.same
        while same[v] != v:
            v = same[v]
        return v

    def is_int(self, v: int, n: int) -> bool:
        v = self.find(v)
        return self.what[v] == INT and self.num[v] == n

    # ---- building

    def block(self, params: list[int]) -> int:
        """A new block, which is placed when it is `start`ed."""
        self.insts.append([])
        self.takes.append(params)
        return len(self.insts) - 1

    def start(self, b: int) -> None:
        self.order.append(b)
        self.here = b

    def inst(self, s: int, args: list[int]) -> int:
        """Puts it at the end of the block; its number."""
        n = len(self.shape)
        self.shape.append(s)
        self.args.append(args)
        self.first.append(-1)
        self.edges.append(-1)
        self.line.append(self.at)
        if self.here >= 0:
            self.insts[self.here].append(n)
        return n

    def add(self, s: int, args: list[int]) -> int:
        """An instruction, or what it gives if that is known: its first result, behind which are the others. -1: it has none."""
        sh = self.shapes.all[s]
        known = sh.folds and not self.plain
        same = self.same
        for i in range(len(args)):
            a = args[i]
            if same[a] != a:
                a = self.find(a)
                args[i] = a
            if known and self.what[a] != INT and self.what[a] != FLOAT:
                known = False
        if known:
            r = self.fold(sh, args)
            if r >= 0:
                return r
        if len(args) == 2 and not self.plain and sh.kind in NEUTRAL:  # x + 0, x | 0 and their like
            if self.what[args[1]] == INT and self.num[args[1]] == 0:
                return args[0]
            if sh.kind != PTRADD and sh.kind != SUB and self.what[args[0]] == INT and self.num[args[0]] == 0 and sh.kind not in [SHL, ASHR, LSHR]:
                return args[1]
        if sh.kind == AND and not self.plain and self.what[args[1]] == INT and self.what[args[0]] == MADE and self.num[args[0]] >= 0:
            i = self.num[args[0]]  # (x | 8) & 1: x & 1
            if self.shapes.all[self.shape[i]].kind == OR:
                k = self.find(self.args[i][1])
                if self.what[k] == INT and self.num[k] & self.num[args[1]] == 0:
                    args = [self.find(self.args[i][0]), args[1]]
        n = self.inst(s, args)
        out = -1
        for t in sh.results:
            r = self.fresh(t, n)
            if out < 0:
                out = r
        self.first[n] = out
        return out

    def fold(self, sh: Shape, args: list[int]) -> int:
        """Its results as constants, for operands that are ones; -1 where they are not to be had."""
        some: list[Scalar] = []
        for a in args:
            if self.what[a] == FLOAT:
                some.append(bits_float(self.num[a], 64))
            elif self.shapes.ints[self.type[a]]:
                some.append(self.num[a])
            else:
                return -1
        got = self.shapes.work_out(sh, some)
        if not got:
            return -1
        out: list[int] = []
        for i in range(len(got)):
            v = got[i]
            t = sh.results[i]
            if isinstance(v, int) and self.shapes.ints[t]:
                out.append(self.number(t, v))
            elif isinstance(v, float) and self.shapes.floats[t]:
                out.append(self.real(t, v))
            else:
                return -1
        if len(out) == 1:
            return out[0]
        r = -1
        for v in out:
            w = self.fresh(self.type[v])
            self.same[w] = v
            if r < 0:
                r = w
        return r

    def edge(self, to: int, args: list[int]) -> int:
        self.to.append(to)
        self.source.append(self.here)
        self.given.append(args)
        return len(self.to) - 1

    def go(self, to: int, args: list[int]) -> int:
        """`br`: the edge, or -1."""
        if self.here < 0:
            return -1
        n = self.inst(self.shapes.br, [])
        e = self.edge(to, args)
        self.edges[n] = e
        self.here = -1
        return e

    def asked(self, c: int) -> tuple[int, bool]:
        """What a truth value asks for, through `eq(c, 0)` and `ne(c, 0)`; and whether it is turned."""
        turned = False
        c = self.find(c)
        while self.what[c] == MADE and self.num[c] >= 0:
            i = self.num[c]
            sh = self.shapes.all[self.shape[i]]
            if sh.kind != ICMP or sh.pred > NE:
                break
            x, y = self.args[i]
            if self.type[x] != T_I8 or not self.is_int(y, 0):
                break
            turned = turned != (sh.pred == EQ)
            c = self.find(x)
        return c, turned

    def branch(self, c: int, yes: int, some: list[int], no: int, others: list[int]) -> tuple[int, int]:
        """`brif`: its edges, -1 for one that is not taken."""
        if self.here < 0:
            return -1, -1
        c, turned = (self.find(c), False) if self.plain else self.asked(c)
        if self.what[c] == INT and not self.plain:
            if (self.num[c] != 0) != turned:
                return self.go(yes, some), -1
            return -1, self.go(no, others)
        n = self.inst(self.shapes.brif, [c])
        if turned:
            f = self.edge(no, others)
            e = self.edge(yes, some)
            self.edges[n] = f
        else:
            e = self.edge(yes, some)
            f = self.edge(no, others)
            self.edges[n] = e
        self.here = -1
        return e, f

    def enter(self, edges: list[int], types: list[int], n: int) -> list[int]:
        """Goes on where these edges meet, which have no block yet: its first n parameters, as values. The block before goes on if it
        only leads here, and a parameter that is the same from everywhere is that. An edge of -1 is one that is not taken."""
        if -1 in edges:
            edges = [e for e in edges if e >= 0]
        if not edges:
            self.here = -1
            return [self.fresh(t) for t in types[:n]]
        if len(edges) == 1:
            e = edges[0]
            b = self.source[e]
            last = self.insts[b][-1]
            if self.shape[last] == self.shapes.br:
                self.insts[b].pop()
                self.here = b
                return self.given[e]
        if n == 0:
            b = self.block(self.none)
            self.start(b)
            for e in edges:
                self.to[e] = b
                self.given[e] = self.none
            return self.none
        out: list[int] = []
        kept: list[int] = []
        params: list[int] = []
        for k in range(n):
            v = self.find(self.given[edges[0]][k])
            for e in edges:
                if self.find(self.given[e][k]) != v:
                    v = -1
                    break
            if v < 0:
                v = self.fresh(types[k])
                kept.append(k)
                params.append(v)
            out.append(v)
        b = self.block(params)
        self.start(b)
        for e in edges:
            self.to[e] = b
            given = self.given[e]
            self.given[e] = [given[k] for k in kept]
        return out

    def give(self, values: list[int]) -> None:
        """`ret`"""
        if self.here >= 0:
            values = [self.find(v) for v in values]
            self.inst(self.shapes.ret([self.type[v] for v in values]), values)
            self.here = -1

    def put(self, s: int, args: list[int], fail: int = -1) -> list[int]:
        """The body of an op, or a core instruction. With `fail`: the last result says that it failed, and goes to that block; the results
        without it are given."""
        sh = self.shapes.all[s]
        if sh.op is None or self.plain:
            r = self.add(s, args)
            out = [r + i for i in range(len(sh.results))]
            if fail >= 0:
                e, f = self.branch(out.pop(), fail, [], -1, [])
                self.enter([] if f < 0 else [f], [], 0)
            return out
        t = template(self.shapes, s)
        for name in t.uses:
            self.uses[name] = t.uses[name]
        m = [-1] * len(t.type)
        for i in range(len(args)):
            m[t.params[i]] = self.find(args[i])
        if len(t.order) == 1:  # no branch in it
            b = t.order[0]
            for n in t.insts[b]:
                some = self.mapped(t, t.args[n], m)
                k = t.shape[n]
                sh = self.shapes.all[k]
                if sh.kind != RET:
                    r = self.add(k, some)
                    for i in range(len(sh.results)):
                        m[t.first[n] + i] = r + i
                    continue
                if fail >= 0:
                    _, y = self.branch(some.pop(), fail, self.none, -1, self.none)
                    self.enter([y] if y >= 0 else self.none, self.none, 0)
                return some
        ways: list[list[int]] = [[] for _ in t.insts]  # the edges to a block that is not there yet
        done: list[int] = []  # ... to what comes behind the body
        all_shapes = self.shapes.all
        for b in t.order:
            if b != t.order[0]:
                if not ways[b]:
                    continue
                takes = t.takes[b]
                got = self.enter(ways[b], [t.type[p] for p in takes], len(takes))
                for i in range(len(takes)):
                    m[takes[i]] = got[i]
            for n in t.insts[b]:
                some = self.mapped(t, t.args[n], m)
                k = t.shape[n]
                kind = all_shapes[k].kind
                if kind == BR:
                    e = t.edges[n]
                    self.wait(ways, t, e, self.go(-1, self.carried(t, e, m)))
                elif kind == BRIF:
                    e = t.edges[n]
                    x, y = self.branch(some[0], -1, self.carried(t, e, m), -1, self.carried(t, e + 1, m))
                    self.wait(ways, t, e, x)
                    self.wait(ways, t, e + 1, y)
                elif kind == RET:
                    if fail < 0:
                        done.append(self.go(-1, some))
                        continue
                    flag = some.pop()
                    _, y = self.branch(flag, fail, [], -1, some)
                    if y >= 0:
                        done.append(y)
                elif kind == SWITCH:
                    raise MirError("a `switch` in an op's body")
                else:
                    r = self.add(k, some)
                    if r >= 0:
                        first = t.first[n]
                        for i in range(len(all_shapes[k].results)):
                            m[first + i] = r + i
                    if kind in [TRAP, UNREACHABLE]:
                        self.here = -1
        return self.enter(done, t.results, len(t.results) - (0 if fail < 0 else 1))

    def wait(self, ways: list[list[int]], t: Flat, e: int, mine: int) -> None:
        if mine >= 0:
            ways[t.to[e]].append(mine)

    def carried(self, t: Flat, e: int, m: list[int]) -> list[int]:
        return self.mapped(t, t.given[e], m) if t.given[e] else self.none

    def mapped(self, t: Flat, some: list[int], m: list[int]) -> list[int]:
        """Values of a template, here."""
        out: list[int] = []
        for a in some:
            v = m[a]
            out.append(v if v >= 0 else self.taken_over(t, a, m))
        return out

    def taken_over(self, t: Flat, a: int, m: list[int]) -> int:
        """A constant of a template, here."""
        assert t.what[a] != MADE
        if t.what[a] == INT:
            v = self.number(t.type[a], t.num[a])
        elif t.what[a] == FLOAT:
            v = self.constant(FLOAT, t.type[a], t.num[a])
        else:
            v = self.symbol(t.type[a], t.symbols[t.num[a]])
        m[a] = v
        return v

    # ---- reading

    def last(self, b: int) -> int:
        return self.insts[b][-1]

    def out(self, b: int) -> list[int]:
        """The edges a block ends with."""
        n = self.insts[b][-1]
        e = self.edges[n]
        if e < 0:
            return []
        s = self.shape[n]
        if s == self.shapes.br:
            return [e]
        if s == self.shapes.brif:
            return [e, e + 1]
        return list(range(e, e + 1 + len(self.shapes.all[self.shape[n]].inst.cases)))

    def ways_out(self, b: int) -> int:
        """How many edges a block ends with; the first is the last instruction's, the others are behind it."""
        n = self.insts[b][-1]
        if self.edges[n] < 0:
            return 0
        s = self.shape[n]
        return 1 if s == self.shapes.br else 2 if s == self.shapes.brif else 1 + len(self.shapes.all[s].inst.cases)

    def targets(self) -> list[list[int]]:
        none: list[int] = []
        out = [none] * len(self.insts)
        to = self.to
        for b in self.order:
            n = self.insts[b][-1]
            e = self.edges[n]
            if e >= 0:
                s = self.shape[n]
                if s == self.shapes.br:
                    out[b] = [to[e]]
                elif s == self.shapes.brif:
                    out[b] = [to[e], to[e + 1]]
                else:
                    out[b] = [to[x] for x in self.out(b)]
        return out

    def drop_unreached(self) -> None:
        """Takes the blocks out of the order that no path leads to, and puts the others in reverse postorder."""
        self.order = reach(self.targets(), 0, [False] * len(self.insts))
        self.order.reverse()

    def graph(self) -> Graph:
        """The flow graph; the entry is block 0, and the order is set to the graph's."""
        g = Graph(self.targets())
        self.order = g.order
        return g


def template(shapes: Kit, s: int) -> Flat:
    """An op's body with nothing left to do: the ops in it expanded, the language's types gone, its own tests threaded. Made once for a
    choice of its generics."""
    if s in shapes.templates:
        return shapes.templates[s]
    sh = shapes.all[s]
    op = sh.op
    assert op is not None
    module = Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [])
    body = Linker(module, shapes.table).body(op, sh.inst)
    fn = Function("template", body.params, body.results, body.blocks)
    module.functions.append(fn)
    for made_ready in [EXPAND, ERASE, THREAD, PARAMS, SIMPLIFY]:
        run = made_ready.run
        run(module, shapes.table)
    t = flatten(shapes, fn, module)
    for f in module.functions:
        if f is not fn:
            t.uses[f.name] = f
    for st in module.structs:
        if st.name in shapes.structs and shapes.structs[st.name] != st:
            raise MirError(f"two structs '{st.name}'")
        shapes.structs[st.name] = st
    g = t.graph()
    for b in g.order:
        for to in g.targets[b]:
            if g.back_edge(b, to):
                raise MirError(f"the op {op.name} has a loop, which cannot be put in place")
    shapes.templates[s] = t
    return t


# ---- the named form


def flatten(shapes: Kit, fn: Function, module: Module) -> Flat:
    out = Flat(shapes, fn.name)
    out.results = [shapes.type(t) for t in fn.results]
    values: dict[str, int] = {}

    def made(v: Value, inst: int) -> int:
        n = out.fresh(shapes.type(v.type), inst)
        values[v.name] = n
        out.names[n] = v.name
        return n

    def read(some: list[Operand]) -> list[int]:
        got: list[int] = []
        for o in some:
            t = shapes.type(type_of(o))
            if isinstance(o, Value):
                got.append(values[o.name])
            elif isinstance(o, IntConst):
                got.append(out.number(t, o.value))
            elif isinstance(o, FloatConst):
                got.append(out.real(t, o.value))
            else:
                got.append(out.symbol(t, o.name))
        return got

    out.params = [made(p, -1) for p in fn.params]
    index: dict[str, int] = {}
    for b in fn.blocks:
        k = out.block([made(p, -1) for p in b.params])
        index[b.name] = k
        out.block_names[k] = b.name
    # (a value may be read in a block that stands above the one that makes it)
    first: list[int] = []
    for b in fn.blocks:
        for inst in b.insts:
            first.append(-1)
            for r in inst.results:
                n = made(r, -1)
                if first[-1] < 0:
                    first[-1] = n
    for b in fn.blocks:
        out.start(index[b.name])
        for inst in b.insts:
            args = read(inst.args)
            types = [out.type[a] for a in args]
            results = [shapes.type(r.type) for r in inst.results]
            out.at = inst.line
            n = out.inst(shapes.of(inst, types, results, module), args)
            out.first[n] = first[n]
            for i in range(len(results)):
                out.num[first[n] + i] = n
            for t in inst.targets:
                e = out.edge(index[t.block], read(t.args))
                if out.edges[n] < 0:
                    out.edges[n] = e
    return out


class Namer:
    """Names for what has none; those it was read with stay."""

    def __init__(self, taken: list[str]) -> None:
        self.taken = {name: True for name in taken}

    def fresh(self, word: str) -> str:
        name = word
        while name in self.taken:
            name += "_"
        self.taken[name] = True
        return name


def unflatten(f: Flat) -> Function:
    shapes = f.shapes
    names = Namer([f.names[v] for v in f.names])
    blocks = Namer([f.block_names[b] for b in f.block_names])
    called: list[str] = []
    for b in range(len(f.insts)):
        called.append(f.block_names[b] if b in f.block_names else blocks.fresh(f"b{b}"))

    def value(v: int) -> Value:
        if v not in f.names:
            f.names[v] = names.fresh(f"v{v}")
        return Value(f.names[v], shapes.types[f.type[v]])

    def operand(v: int) -> Operand:
        v = f.find(v)
        t = shapes.types[f.type[v]]
        if f.what[v] == INT:
            return IntConst(t, f.num[v])
        if f.what[v] == FLOAT:
            return FloatConst(t, bits_float(f.num[v], 64))
        if f.what[v] == SYM:
            return Sym(f.symbols[f.num[v]], t)
        return value(v)

    out: list[Block] = []
    for b in f.order:
        insts: list[Inst] = []
        for n in f.insts[b]:
            sh = shapes.all[f.shape[n]]
            like = sh.inst
            results = [value(f.first[n] + i) for i in range(len(sh.results))]
            inst = Inst(
                like.op, like.type, [operand(a) for a in f.args[n]], results, like.pred, like.align, like.callee, like.sig, like.layout,
                list(like.path), [], list(like.cases), f.line[n], list(like.generics), dict(like.settings),
            )  # fmt: skip
            insts.append(inst)
        for e in f.out(b):
            insts[-1].targets.append(Target(called[f.to[e]], [operand(a) for a in f.given[e]]))
        out.append(Block(called[b], [value(p) for p in f.takes[b]], insts))
    return Function(f.name, [value(p) for p in f.params], [shapes.types[t] for t in f.results], out)
