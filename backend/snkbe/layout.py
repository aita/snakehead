# SPDX-License-Identifier: MIT
"""How values lie in memory: a target's data layout, and the typed layouts of aggregates.

The data layout is a module's own (its `layout` line), so that no part of MIR assumes a pointer's
size, an 8-bit address unit or one address space (D9). Sizes and offsets are counted in address
units everywhere.

A typed layout (a type, an array, a struct) describes what a pointer points at, so an address is
an access chain (`addr [Point], %ps[%i].y`) that a target without raw pointers can still read
(D11).
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.ty import CODE, DATA, Kind, Type, show_type


class MirError(Exception):
    """What is wrong with a module, or what a backend does not take."""


@dataclass
class DataLayout:
    """A target's: the defaults are wasm32's."""

    unit: int = 8  # bits in an address unit
    endian: str = "little"
    logical: bool = False  # no raw pointers: access chains only
    ptrs: dict[str, int] = field(default_factory=lambda: {DATA: 32, CODE: 32})

    def bits(self, t: Type) -> int:
        """The width of one lane."""
        if t.kind == Kind.PTR:
            if t.name not in self.ptrs:
                raise MirError(f"the layout names no address space '{t.name}'")
            return self.ptrs[t.name]
        return t.bits

    def size(self, t: Type) -> int:
        bits = self.bits(t) * t.lanes
        if bits == 0 or bits % self.unit != 0:
            raise MirError(f"{show_type(t)} is no whole number of {self.unit}-bit address units")
        return bits // self.unit


def show_data_layout(d: DataLayout) -> str:
    words = [f"unit={d.unit}", f"endian={d.endian}"]
    for space in sorted(d.ptrs):
        words.append(f"ptr={d.ptrs[space]}" if space == DATA else f"ptr<{space}>={d.ptrs[space]}")
    if d.logical:
        words.append("logical")
    return "layout " + " ".join(words)


@dataclass
class Leaf:
    type: Type


@dataclass
class Array:
    element: Layout
    count: int | None  # None: as many as there are (only as what a pointer points at)


@dataclass
class Named:
    name: str  # of a struct of the module


type Layout = Leaf | Array | Named


@dataclass
class Field:
    name: str
    layout: Layout
    at: int | None = None  # the offset, where it is not C's next one


@dataclass
class Struct:
    name: str
    fields: list[Field]


def show_layout(lay: Layout) -> str:
    match lay:
        case Leaf(t):
            return show_type(t)
        case Array(element, None):
            return f"[{show_layout(element)}]"
        case Array(element, count):
            return f"[{count} x {show_layout(element)}]"
        case Named(name):
            return name


@dataclass
class Placed:
    """A layout's size and alignment, and its fields' offsets if it is a struct."""

    size: int
    align: int
    offsets: dict[str, int]


class Layouts:
    """The sizes and offsets of a module's layouts under its data layout, as C places them."""

    def __init__(self, data: DataLayout, structs: list[Struct]) -> None:
        self.data = data
        self.structs: dict[str, Struct] = {}
        self.placed: dict[str, Placed] = {}
        for s in structs:
            self.structs[s.name] = s
            self.placed[s.name] = self.place_struct(s)

    def place_struct(self, s: Struct) -> Placed:
        end = 0
        most = 1
        size = 0
        offsets: dict[str, int] = {}
        for f in s.fields:
            p = self.place(f.layout)
            at = f.at if f.at is not None else round_up(end, p.align)
            offsets[f.name] = at
            end = at + p.size
            size = max(size, end)
            most = max(most, p.align)
        return Placed(round_up(size, most), most, offsets)

    def place(self, lay: Layout) -> Placed:
        match lay:
            case Leaf(t):
                size = self.data.size(t)
                return Placed(size, size, {})
            case Array(element, count):
                if count is None:
                    raise MirError(f"{show_layout(lay)} has no size")
                p = self.place(element)
                return Placed(p.size * count, p.align, {})
            case Named(name):
                if name not in self.placed:
                    raise MirError(f"no struct '{name}' before its use")
                return self.placed[name]

    def field(self, lay: Layout, name: str) -> Field:
        if isinstance(lay, Named) and lay.name in self.structs:
            for f in self.structs[lay.name].fields:
                if f.name == name:
                    return f
        raise MirError(f"{show_layout(lay)} has no field '{name}'")

    def offset(self, lay: Layout, name: str) -> int:
        """A field's, in its struct."""
        assert isinstance(lay, Named)
        return self.placed[lay.name].offsets[name]


def round_up(n: int, to: int) -> int:
    return (n + to - 1) // to * to
