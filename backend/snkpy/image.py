# SPDX-License-Identifier: MIT
"""Reads the register VM's image (compiler/ocaml/src/vm/vmgen.ml, write_image; version 39)."""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.bits import bits_float
from snkpy.natives import Signature

VERSION = 39
# a type's tag (runtime/vm/image_format.hpp)
INT, FLOAT, BOOL, NONE, STR, LIST, DICT, CLASS, OPT, TUPLE = range(10)
ENUM = 15
TYPE = 17

DROPPED = 0xFFFF  # a handler's register where the exception is not kept


@dataclass
class Handler:
    start: int
    end: int
    target: int
    of: int  # the class it is for, a classref
    register: int  # which gets the exception


@dataclass
class Region:
    """A function's body in the code of another (inline.py): a call that is open there."""

    start: int  # its first pc, which is the function's 0
    end: int
    name: str
    function: int  # by its place among the image's
    parent: int  # the region that the call is in; -1: the code itself
    call: int  # the call's pc
    shift: int  # its registers' place
    nregs: int
    params: list[int]
    result: int
    declared: dict[int, int]
    stubs: int  # behind `end`: a MOV and a JMP for each way to return, up to here
    slot: int  # a method's; -1: none
    into: int  # the register that gets its result, among all
    boxed: bool  # ... as an Any
    operands: list[int]  # of an operator's method (a - b): the registers of the two, among all; they are no arguments in the VM's registers


@dataclass
class Func:
    name: str
    nregs: int
    params: list[int]  # each one's type, by its number in the image; -1: it says none
    result: int
    code: list[int]
    lines: list[tuple[int, int]]  # from which word on, the source line
    handlers: list[Handler]
    declared: dict[int, int]  # a variable's register: its type
    regions: list[Region] = field(default_factory=list)
    yields: int = -1  # a generator function's: the type of what it yields, by its number
    cases: dict[int, list[tuple[int, int]]] = field(default_factory=dict)  # by the pc of a method's call: a class's number, and the region for its objects

    def region(self, pc: int) -> int:
        """The innermost that a pc is in, or -1."""
        for i in range(len(self.regions)):
            if self.regions[i].start <= pc < self.regions[i].stubs:
                return i
        return -1

    def type_at(self, pc: int, r: int) -> int:
        """A variable's type, by its register; -1: it is none's."""
        i = self.region(pc) if self.regions else -1
        if i < 0:
            return self.declared.get(r, -1)
        x = self.regions[i]
        if pc >= x.end:
            return -1 if x.boxed else x.result  # (what is returned)
        return x.declared.get(r - x.shift, -1)


@dataclass
class Class:
    name: str
    fields: list[tuple[str, int]]  # and each one's type
    vtable: list[str]  # its methods' functions, by slot
    base: str


@dataclass
class Image:
    constants: list[int | float | str | bytes] = field(default_factory=list)
    types: list[list[int]] = field(default_factory=list)  # a tag, and what belongs to it
    functions: dict[str, Func] = field(default_factory=dict)
    places: dict[str, int] = field(default_factory=dict)  # of the functions, in the image
    classes: dict[str, Class] = field(default_factory=dict)
    funcrefs: list[str] = field(default_factory=list)
    classrefs: list[str] = field(default_factory=list)
    globals: list[tuple[str, int]] = field(default_factory=list)  # and each one's type
    natives: list[str] = field(default_factory=list)
    signatures: dict[str, Signature] = field(default_factory=dict)  # of natives; whoever reads the image gives them
    raw: dict[int, int] = field(default_factory=dict)  # the bits of a float constant: it may be an Any's word


class Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.at = 0

    def number(self, size: int) -> int:
        n = 0
        for i in range(size):
            n |= self.data[self.at + i] << (8 * i)
        self.at += size
        return n

    def u8(self) -> int:
        return self.number(1)

    def u32(self) -> int:
        return self.number(4)

    def i64(self) -> int:
        n = self.number(8)
        return n - (1 << 64) if n >> 63 else n

    def raw(self) -> bytes:
        n = self.u32()
        self.at += n
        return self.data[self.at - n : self.at]

    def text(self) -> str:
        return self.raw().decode("utf-8", "surrogateescape")

    def ztext(self) -> str:
        s = self.text()
        self.at += 1
        return s

    def words(self) -> list[int]:
        return [self.u32() for _ in range(self.u32())]


def read_type(r: Reader) -> list[int]:
    kind = r.u8()
    if kind == LIST:
        return [kind, r.u32(), r.u8()]
    if kind in [DICT, 16, 24]:
        return [kind, r.u32(), r.u32()]
    if kind in [CLASS, OPT, 14]:
        return [kind, r.u32()]
    if kind in [TUPLE, 18, 21]:
        return [kind] + r.words()
    if kind == 15:
        head = [kind, r.u32(), r.u32()]
        for _ in range(2 * r.u32() + 3):
            r.u32()
        return head
    if kind in [22, 25]:
        of = [r.u32()] + r.words()
        return [12] if kind == 25 else [kind, *of]  # (a function value of known types: any function value; the VM converts one, where that is wanted)
    if kind in [19, 20]:
        return [kind, r.u8()]
    if kind == 23:  # a generator, with the type of what it yields
        return [11, r.u32()]
    return [kind]


def read_function(r: Reader) -> Func:
    name = r.ztext()
    for _ in range(3):
        r.ztext()
    r.u32()
    nparams, nregs = r.number(2), r.number(2)
    types = [r.u32() - 1 for _ in range(nparams + 3)]
    for _ in range(nparams):
        r.text()
        r.u8()
        default = r.u8()
        if default in [4, 5, 9]:
            r.at += 8
        elif default == 6:
            r.text()
    size = r.u32()
    r.at += -r.at % 4
    code = [r.u32() for _ in range(size)]
    lines = [(r.u32(), r.u32()) for _ in range(r.u32())]
    handlers: list[Handler] = []
    for _ in range(r.u32()):
        handlers.append(Handler(r.u32(), r.u32(), r.u32(), r.u32(), r.number(2)))
        r.number(2)
    declared: dict[int, int] = {}
    for _ in range(r.u32()):
        reg = r.number(2)
        r.number(2)
        declared[reg] = r.u32() - 1
    params = [types[i] if types[i] >= 0 else declared.get(i, -1) for i in range(nparams)]
    out = Func(name, nregs, params, types[nparams], code, lines, handlers, declared)
    out.yields = types[nparams + 1]
    return out


def skip_facts(r: Reader) -> None:
    """What reflection knows of the fields."""
    n = r.u32()
    r.at += 8 * n
    r.u8()
    for _ in range(r.u32()):
        r.u32()
        r.u8()
        if r.u32() or r.u32():
            raise ValueError("a field with metadata, which is not read here")


def read_class(r: Reader) -> Class:
    name = r.text()
    for _ in range(3):
        r.text()
    base = r.text()
    fields: list[tuple[str, int]] = []
    for _ in range(r.u32()):
        f = r.ztext()
        fields.append((f, r.u32()))
    flags = r.u8()
    for bit in [1, 2]:
        if flags & bit:
            n = r.u32() & 0xFFFFFFF
            r.at += 4 * n
    if flags & 16:
        r.words()
    if flags & 128:
        skip_facts(r)
    for _ in range(r.u32()):
        r.text()
        if r.u8() in [2, 3]:
            r.at += 8
    n = r.u32()
    r.at += 12 * n
    vtable = [r.text() for _ in range(r.u32())]
    r.text()
    r.text()
    return Class(name, fields, vtable, base)


def read_image(data: bytes) -> Image:
    r = Reader(data)
    if r.u32() != 0x43424853 or r.number(2) != VERSION:
        raise ValueError(f"no image of version {VERSION}")
    r.number(2)
    im = Image()
    for _ in range(r.u32()):
        kind = r.u8()
        if kind == 0:
            im.constants.append(r.i64())
        elif kind == 1:
            n = r.i64()
            im.raw[len(im.constants)] = n
            im.constants.append(bits_float(n, 64))
        else:
            im.constants.append(r.text() if kind == 2 else r.raw())
    im.types = [read_type(r) for _ in range(r.u32())]
    for i in range(r.u32()):
        f = read_function(r)
        im.functions[f.name] = f
        im.places[f.name] = i
    for _ in range(r.u32()):
        c = read_class(r)
        im.classes[c.name] = c
    im.funcrefs = [r.text() for _ in range(r.u32())]
    im.classrefs = [r.text() for _ in range(r.u32())]
    for _ in range(r.u32()):
        im.globals.append((r.text(), r.u32()))
    im.natives = [r.text() for _ in range(r.u32())]
    return im
