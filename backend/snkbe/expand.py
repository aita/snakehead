# SPDX-License-Identifier: MIT
"""Expansion: a use of an op defined in MIR becomes its body, and a language's type what it is made of.

`EXPAND` requires nothing and provides `no-ops`. The body's names are made new where the function
has them already, so neither sees the other's (the op's words are its own module's: it is read
there, not here). What the body names of its module is brought along: an import or an exported
symbol as an import, a private function or constant as a private copy, `home::name`.

`ERASE` requires `no-ops` and provides `core-types`: no `py::any`, only the i64 that it is.
"""

from __future__ import annotations

from dataclasses import dataclass

from snkbe.cfg import drop_unreached
from snkbe.ir import (
    Block,
    Copier,
    FloatConst,
    Function,
    Global,
    Group,
    Init,
    Inst,
    IntConst,
    Module,
    Operand,
    Sig,
    Sym,
    Target,
    Value,
)
from snkbe.layout import Array, Layout, Leaf, MirError, Struct, show_layout
from snkbe.parser import instance
from snkbe.passes import Pass
from snkbe.table import Op, Table
from snkbe.ty import core_type


class Linker:
    """The bodies of ops as functions of one module, which gets what they need."""

    def __init__(self, module: Module, table: Table) -> None:
        self.module = module
        self.table = table
        self.bodies: dict[str, Function] = {}
        self.copiers: dict[str, Copier] = {}  # by the module the names are from
        self.functions: dict[str, Function] = {}
        self.globals: dict[str, Global] = {}
        for f in module.functions:
            self.functions[f.name] = f
        for g in module.globals:
            self.globals[g.name] = g

    def body(self, op: Op, inst: Inst) -> Function:
        fn = instance(op, inst.generics, self.table)
        if fn.name not in self.bodies:
            self.bodies[fn.name] = self.adopt(op.scope, fn)
        return self.bodies[fn.name]

    def adopt(self, home: Module, fn: Function) -> Function:
        """The function, naming what is of `home` as it is called here."""
        if home.name == self.module.name:
            return fn
        if home.name not in self.copiers:
            self.copiers[home.name] = Copier()
        c = self.copiers[home.name]
        for b in fn.blocks:
            for inst in b.insts:
                if inst.layout is not None:
                    self.structs(home, c, inst.layout)
                if inst.callee:
                    self.symbol(home, c, inst.callee)
                operands = list(inst.args)
                for t in inst.targets:
                    operands += t.args
                for o in operands:
                    if isinstance(o, Sym):
                        self.symbol(home, c, o.name)
        return c.function(fn)

    def structs(self, home: Module, c: Copier, lay: Layout) -> None:
        """The structs a layout is made of, the inner ones first."""
        while isinstance(lay, Array):
            lay = lay.element
        if isinstance(lay, Leaf) or lay.name in c.structs:
            return
        for s in home.structs:
            if s.name != lay.name:
                continue
            for f in s.fields:
                self.structs(home, c, f.layout)
            k = 0
            name = s.name
            while True:
                c.structs[s.name] = name
                there = self.struct(name)
                if there is None:
                    self.module.structs.append(c.struct(s))
                    return
                if there == c.struct(s):
                    return
                k += 1
                name = f"{home.name}_{s.name}" if k == 1 else f"{home.name}_{s.name}{k}"

    def struct(self, name: str) -> Struct | None:
        for s in self.module.structs:
            if s.name == name:
                return s
        return None

    def symbol(self, home: Module, c: Copier, name: str) -> None:
        if name in c.symbols:
            return
        f = home.function(name)
        if f is not None:
            private = f.linkage == ""
            c.symbols[name] = f"{home.name}::{name}" if private else name
            new = Function(c.symbols[name], f.params, f.results, [], "import", f.conv, f.attrs)
            if not private and name in self.functions:
                there = self.functions[name]
                if there.sig() != new.sig() or there.conv != new.conv:
                    raise MirError(f"'{name}' is declared here and in {home.name}, not alike")
                return
            if private:
                new = self.adopt(home, f)
            self.functions[new.name] = new
            self.module.functions.append(new)
            return
        for g in home.globals:
            if g.name != name:
                continue
            if g.linkage == "" and not g.const:
                raise MirError(f"an op of {home.name} uses '{name}', which is one there and would be another here: export it")
            private = g.linkage == ""
            c.symbols[name] = f"{home.name}::{name}" if private else name
            self.structs(home, c, g.layout)
            if private and g.init is not None:
                self.inits(home, c, g.init)
            copy = c.global_(g)
            if not private:
                copy.linkage = "import"
                copy.init = None
                if name in self.globals:
                    if show_layout(self.globals[name].layout) != show_layout(copy.layout):
                        raise MirError(f"'{name}' is declared here and in {home.name}, not alike")
                    return
            self.globals[copy.name] = copy
            self.module.globals.append(copy)

    def inits(self, home: Module, c: Copier, init: Init) -> None:
        if isinstance(init, Group):
            for i in init.items:
                self.inits(home, c, i)
        elif isinstance(init, Sym):
            self.symbol(home, c, init.name)


@dataclass
class Names:
    """New names of a function's: a word, with a number where it is taken."""

    taken: dict[str, int]  # the next number to try

    def fresh(self, word: str) -> str:
        if word not in self.taken:
            self.taken[word] = 1
            return word
        k = self.taken[word]
        while f"{word}{k}" in self.taken:
            k += 1
        self.taken[word] = k + 1
        self.taken[f"{word}{k}"] = 1
        return f"{word}{k}"


@dataclass
class Work:
    block: Block
    left: list[Inst]  # of its instructions, those that were not looked at, the next one last


class Expander:
    """The ops of one function. A body is put in as it is; the ops in it are met by the same walk."""

    def __init__(self, fn: Function, linker: Linker) -> None:
        self.fn = fn
        self.linker = linker
        self.values = Names({})
        self.blocks = Names({})
        for p in fn.params:
            self.values.taken[p.name] = 1
        for b in fn.blocks:
            self.blocks.taken[b.name] = 1
            for p in b.params:
                self.values.taken[p.name] = 1
            for inst in b.insts:
                for r in inst.results:
                    self.values.taken[r.name] = 1
        self.results = Copier()  # what a body of one exit gives, where its use's results are named
        self.slots: list[Inst] = []

    def run(self) -> None:
        out: list[Block] = []
        todo = [Work(b, list(reversed(b.insts))) for b in reversed(self.fn.blocks)]
        while todo:
            w = todo.pop()
            w.block.insts = []
            out.append(w.block)
            while w.left:
                inst = w.left.pop()
                d = self.linker.table.get(inst.op)
                if d.op is None:
                    w.block.insts.append(inst)
                else:
                    todo += list(reversed(self.put(w, inst, self.linker.body(d.op, inst))))
        self.fn.blocks = out
        out[0].insts = self.slots + out[0].insts
        if self.results.values:
            for name in self.results.values:
                self.results.values[name] = self.settled(self.results.values[name])
            for b in out:
                b.insts = [self.results.inst(i) for i in b.insts]
        drop_unreached(self.fn)

    def settled(self, o: Operand) -> Operand:
        """A result may be the result of a use before it."""
        while isinstance(o, Value) and o.name in self.results.values:
            o = self.results.values[o.name]
        return o

    def put(self, w: Work, use: Inst, body: Function) -> list[Work]:
        """Puts the body before what is left of w; the blocks that this makes, to be walked behind w.

        What was left goes on behind the body's one exit; if it has several, in a block of its
        own, whose parameters are the use's results."""
        c = Copier()
        for i in range(len(use.args)):
            c.values[body.params[i].name] = use.args[i]
        exits = 0
        for x in body.blocks:
            c.blocks[x.name] = self.blocks.fresh(x.name) if x is not body.blocks[0] else ""
            exits += 1 if x.insts[-1].op == "ret" else 0
            for v in x.params:
                c.values[v.name] = Value(self.values.fresh(v.name), v.type)
            for inst in x.insts:
                for v in inst.results:
                    c.values[v.name] = Value(self.values.fresh(v.name), v.type)
        rest = w.left
        after = self.blocks.fresh("after") if exits > 1 else ""
        made: list[Work] = []
        for x in body.blocks:
            new: list[Inst] = []
            left: list[Inst] = []
            for inst in x.insts:
                copy = c.inst(inst)
                copy.line = use.line
                if inst.op == "slot":
                    self.slots.append(copy)
                elif inst.op != "ret":
                    new.append(copy)
                elif exits > 1:
                    new.append(Inst("br", targets=[Target(after, copy.args)], line=use.line))
                else:
                    for i in range(len(copy.args)):
                        self.results.values[use.results[i].name] = copy.args[i]
                    left = rest
            left += list(reversed(new))
            if x is body.blocks[0]:
                w.left = left
            else:
                made.append(Work(Block(c.blocks[x.name], [c.value(p) for p in x.params], []), left))
        if exits > 1:
            made.append(Work(Block(after, list(use.results), []), rest))
        return made


def expand(module: Module, table: Table) -> None:
    linker = Linker(module, table)
    # functions are added behind the one at hand, and reached by the loop
    k = 0
    while k < len(module.functions):
        fn = module.functions[k]
        if any(table.get(i.op).op is not None for b in fn.blocks for i in b.insts):
            Expander(fn, linker).run()
        k += 1
    module.ops = []


EXPAND = Pass("expand", expand, [], ["no-ops"])


# ---- types


def core_layout(lay: Layout) -> Layout:
    if isinstance(lay, Array):
        return Array(core_layout(lay.element), lay.count)
    return Leaf(core_type(lay.type)) if isinstance(lay, Leaf) else lay


def core_init(init: Init) -> Init:
    match init:
        case Group(items):
            return Group([core_init(i) for i in items])
        case IntConst(t, n):
            return IntConst(core_type(t), n)
        case FloatConst(t, x):
            return FloatConst(core_type(t), x)
        case _:
            return init


def core_value(v: Value) -> Value:
    return Value(v.name, core_type(v.type))


class Eraser:
    def __init__(self) -> None:
        self.same: dict[str, Operand] = {}  # the results of `reinterpret`, which does nothing

    def operands(self, some: list[Operand]) -> list[Operand]:
        out: list[Operand] = []
        for o in some:
            if isinstance(o, Value):
                out.append(self.same[o.name] if o.name in self.same else core_value(o))
            elif isinstance(o, IntConst):
                out.append(IntConst(core_type(o.type), o.value))
            elif isinstance(o, FloatConst):
                out.append(FloatConst(core_type(o.type), o.value))
            else:
                out.append(o)
        return out

    def function(self, fn: Function) -> None:
        fn.params = [core_value(p) for p in fn.params]
        fn.results = [core_type(t) for t in fn.results]
        for b in fn.blocks:
            b.params = [core_value(p) for p in b.params]
            kept: list[Inst] = []
            for inst in b.insts:
                inst.args = self.operands(inst.args)
                for t in inst.targets:
                    t.args = self.operands(t.args)
                if inst.op == "reinterpret":
                    self.same[inst.results[0].name] = inst.args[0]
                    continue
                inst.results = [core_value(r) for r in inst.results]
                if inst.type is not None:
                    inst.type = core_type(inst.type)
                if inst.layout is not None:
                    inst.layout = core_layout(inst.layout)
                if inst.sig is not None:
                    params = [core_type(t) for t in inst.sig.params]
                    inst.sig = Sig(params, [core_type(t) for t in inst.sig.results])
                kept.append(inst)
            b.insts = kept


def erase(module: Module, table: Table) -> None:
    for s in module.structs:
        for f in s.fields:
            f.layout = core_layout(f.layout)
    for g in module.globals:
        g.layout = core_layout(g.layout)
        if g.init is not None:
            g.init = core_init(g.init)
    for fn in module.functions:
        Eraser().function(fn)
    module.types = []
    module.uses = []


ERASE = Pass("erase", erase, ["no-ops"], ["core-types"])
