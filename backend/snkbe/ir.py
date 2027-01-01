# SPDX-License-Identifier: MIT
"""MIR in memory: a module of globals and functions, functions of blocks with parameters.

Every instruction is one `Inst`, whatever it does; what its fields mean is the table's
(`table.py`). A value is written once and named, so blocks and values refer to each other by
name and the text form loses nothing. `Builder` is the way for a front end to write a function.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.layout import Array, DataLayout, Field, Layout, Layouts, Leaf, Named, Struct
from snkbe.ty import FNPTR, Type


@dataclass
class Value:
    name: str
    type: Type


@dataclass
class IntConst:
    type: Type  # a pointer type: null
    value: int


@dataclass
class FloatConst:
    type: Type
    value: float


@dataclass
class Sym:
    """The address of a global or a function."""

    name: str
    type: Type


Operand = Value | IntConst | FloatConst | Sym


def type_of(o: Operand) -> Type:
    match o:
        case Value(_, t) | IntConst(t, _) | FloatConst(t, _) | Sym(_, t):
            return t


def is_number(o: Operand) -> bool:
    """A constant that does not say its type when written bare."""
    return isinstance(o, (IntConst, FloatConst))


@dataclass
class Target:
    """Where a branch goes, and what the block's parameters get."""

    block: str
    args: list[Operand]


@dataclass
class Sig:
    params: list[Type]
    results: list[Type]


Generic = Type | int


@dataclass
class Inst:
    op: str
    type: Type | None = None  # the instruction's T: what it works on, or what it converts to
    args: list[Operand] = field(default_factory=list)
    results: list[Value] = field(default_factory=list)
    pred: str = ""  # a comparison's predicate
    align: int = 0  # an access's alignment; 0: the type's own
    callee: str = ""
    sig: Sig | None = None  # an indirect call's
    layout: Layout | None = None
    path: list[str] = field(default_factory=list)  # `addr`: a field's name, or "" for an index
    targets: list[Target] = field(default_factory=list)
    cases: list[int] = field(default_factory=list)  # `switch`: of the targets but the last
    line: int = 0  # of the front end's source; 0: none
    generics: list[Generic] = field(default_factory=list)  # an op's: what its `<T, const N: i64>` are here
    settings: dict[str, str] = field(default_factory=dict)  # `mem: items`: those its entry declares, as words


@dataclass
class Block:
    name: str
    params: list[Value]
    insts: list[Inst]  # the last one ends the block


@dataclass
class Function:
    name: str
    params: list[Value]
    results: list[Type]
    blocks: list[Block]  # the entry first; none: imported
    linkage: str = ""  # "export", "import" or neither
    conv: str = "fast"
    attrs: list[str] = field(default_factory=list)

    def sig(self) -> Sig:
        return Sig([p.type for p in self.params], self.results)


@dataclass
class Text:
    data: bytes


@dataclass
class Zero:
    pass


@dataclass
class Group:
    items: list[Init]


Init = IntConst | FloatConst | Sym | Text | Zero | Group


@dataclass
class Global:
    name: str
    layout: Layout
    init: Init | None  # None: imported
    space: str
    linkage: str = ""
    const: bool = False


@dataclass
class Module:
    data: DataLayout
    structs: list[Struct]
    globals: list[Global]
    functions: list[Function]
    name: str = ""
    uses: list[str] = field(default_factory=list)  # the modules whose ops and types it names
    types: list[Type] = field(default_factory=list)  # the language types it defines
    ops: list[str] = field(default_factory=list)  # ... and the ops, by their full names (the table has them)

    def function(self, name: str) -> Function | None:
        for f in self.functions:
            if f.name == name:
                return f
        return None

    def layouts(self) -> Layouts:
        return Layouts(self.data, self.structs)


class Copier:
    """Copies parts of a module under other names; what the maps do not name keeps its own."""

    def __init__(self) -> None:
        self.values: dict[str, Operand] = {}
        self.blocks: dict[str, str] = {}
        self.symbols: dict[str, str] = {}
        self.structs: dict[str, str] = {}

    def operand(self, o: Operand) -> Operand:
        if isinstance(o, Value) and o.name in self.values:
            return self.values[o.name]
        if isinstance(o, Sym) and o.name in self.symbols:
            return Sym(self.symbols[o.name], o.type)
        return o

    def operands(self, some: list[Operand]) -> list[Operand]:
        return [self.operand(o) for o in some]

    def target(self, t: Target) -> Target:
        return Target(self.blocks.get(t.block, t.block), self.operands(t.args))

    def layout(self, lay: Layout) -> Layout:
        if isinstance(lay, Array):
            return Array(self.layout(lay.element), lay.count)
        if isinstance(lay, Named):
            return Named(self.structs.get(lay.name, lay.name))
        return lay

    def struct(self, s: Struct) -> Struct:
        fields = [Field(f.name, self.layout(f.layout), f.at) for f in s.fields]
        return Struct(self.structs.get(s.name, s.name), fields)

    def value(self, v: Value) -> Value:
        """Where it is written."""
        o = self.values.get(v.name, v)
        assert isinstance(o, Value)
        return Value(o.name, v.type)

    def inst(self, i: Inst) -> Inst:
        return Inst(
            i.op, i.type, self.operands(i.args), [self.value(r) for r in i.results], i.pred, i.align,
            self.symbols.get(i.callee, i.callee), i.sig, None if i.layout is None else self.layout(i.layout),
            list(i.path), [self.target(t) for t in i.targets], list(i.cases), i.line, list(i.generics), dict(i.settings),
        )  # fmt: skip

    def function(self, f: Function) -> Function:
        blocks: list[Block] = []
        for b in f.blocks:
            name = self.blocks.get(b.name, b.name)
            blocks.append(Block(name, [self.value(p) for p in b.params], [self.inst(i) for i in b.insts]))
        params = [self.value(p) for p in f.params]
        name = self.symbols.get(f.name, f.name)
        return Function(name, params, list(f.results), blocks, f.linkage, f.conv, list(f.attrs))

    def init(self, init: Init) -> Init:
        if isinstance(init, Group):
            return Group([self.init(i) for i in init.items])
        if isinstance(init, Sym):
            return Sym(self.symbols.get(init.name, init.name), init.type)
        return init

    def global_(self, g: Global) -> Global:
        init = None if g.init is None else self.init(g.init)
        name = self.symbols.get(g.name, g.name)
        return Global(name, self.layout(g.layout), init, g.space, g.linkage, g.const)

    def module(self, m: Module) -> Module:
        return Module(
            m.data, [self.struct(s) for s in m.structs], [self.global_(g) for g in m.globals],
            [self.function(f) for f in m.functions], m.name, list(m.uses), list(m.types), list(m.ops),
        )  # fmt: skip


def leaves(lay: Layout) -> Type | str:
    """The one type or struct an array of any depth is made of."""
    while isinstance(lay, Array):
        lay = lay.element
    return lay.type if isinstance(lay, Leaf) else lay.name


CONVENTIONS = ["c", "fast", "wasm"]
ATTRIBUTES = ["patchable", "noinline", "cold", "pure"]


class Builder:
    """Writes one function, block by block; `emit` names the results that are given no name."""

    def __init__(self, fn: Function) -> None:
        self.fn = fn
        self.block: Block | None = None
        self.count = 0
        self.line = 0

    def start(self, name: str, params: list[Value]) -> None:
        self.block = Block(name, params, [])
        self.fn.blocks.append(self.block)

    def fresh(self, t: Type) -> Value:
        self.count += 1
        return Value(f"t{self.count}", t)

    def add(self, inst: Inst) -> None:
        assert self.block is not None, "no block started"
        inst.line = self.line
        self.block.insts.append(inst)

    def emit(self, op: str, t: Type, args: list[Operand], result: Type | None = None) -> Value:
        """An instruction of one result, which is of type t unless said."""
        out = self.fresh(result if result is not None else t)
        self.add(Inst(op, t, args, [out]))
        return out


def fn_sym(name: str) -> Sym:
    return Sym(name, FNPTR)
