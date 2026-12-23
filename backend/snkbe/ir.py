# SPDX-License-Identifier: MIT
"""MIR in memory: a module of globals and functions, functions of blocks with parameters.

Every instruction is one `Inst`, whatever it does; what its fields mean is the table's
(`table.py`). A value is written once and named, so blocks and values refer to each other by
name and the text form loses nothing. `Builder` is the way for a front end to write a function.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.layout import DataLayout, Layout, Layouts, Struct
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

    def function(self, name: str) -> Function | None:
        for f in self.functions:
            if f.name == name:
                return f
        return None

    def layouts(self) -> Layouts:
        return Layouts(self.data, self.structs)


CONVENTIONS = ["c", "fast", "wasm"]
ATTRIBUTES = ["patchable", "noinline", "cold"]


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
