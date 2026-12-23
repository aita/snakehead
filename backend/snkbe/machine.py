# SPDX-License-Identifier: MIT
"""The interpreter's memory: allocations that know their bounds, life and written parts.

Every access is checked, and what C or a CPU would leave undefined raises `Undefined`, naming the
allocation. A pointer is an address together with the allocation it was made from, so one that
strays into a neighbour is caught even where the address is a valid one; a pointer stored in memory
keeps its allocation beside the bytes.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field

from snkbe.bits import bits_float, float_bits, wrap
from snkbe.layout import Layouts
from snkbe.ty import CODE, DATA, Kind, Type, show_type


@dataclass(frozen=True)
class Ptr:
    alloc: int  # 0: of no allocation (null, or made from an integer that is no address)
    addr: int  # unsigned


# an iN is its signed value; an f32 is the double of the same value
Scalar = int | float | Ptr


class Undefined(Exception):
    """The program did what MIR leaves undefined."""


class Trap(Exception):
    """The program ran a `trap`: a defined stop."""


class OutOfFuel(Exception):
    """The interpreter's step limit."""


@dataclass
class Alloc:
    name: str
    space: str
    base: int
    size: int
    writable: bool
    live: bool = True
    cells: list[int] = field(default_factory=list)  # an address unit each; -1: never written
    ptrs: dict[int, int] = field(default_factory=dict)  # offset of a stored pointer: its alloc


CallFn = Callable[[str, list[Scalar]], list[Scalar]]


def no_call(name: str, args: list[Scalar]) -> list[Scalar]:
    raise Undefined(f"${name} is called, and nothing runs functions here")


class Machine:
    def __init__(self, layouts: Layouts) -> None:
        self.layouts = layouts
        self.data = layouts.data
        self.call: CallFn = no_call  # how a meaning calls a function; the interpreter's
        self.allocs: list[Alloc] = [Alloc("null", DATA, 0, 0, False, False)]
        self.next: dict[str, int] = {}
        self.symbols: dict[str, Ptr] = {}
        self.functions: dict[int, str] = {}  # by allocation

    # ---- allocations

    def allocate(self, name: str, space: str, size: int, align: int, writable: bool) -> Ptr:
        """New addresses every time, with a gap after each: a stale or stray one meets nothing."""
        at = self.next.get(space, 1024)
        base = (at + align - 1) // align * align
        self.next[space] = base + size + 16
        if (base + size + 16) >> self.data.ptrs[space] != 0:
            raise Undefined(f"address space '{space}' is full")
        self.allocs.append(Alloc(name, space, base, size, writable, True, [-1] * size))
        return Ptr(len(self.allocs) - 1, base)

    def release(self, p: Ptr) -> None:
        a = self.allocs[p.alloc]
        if not a.live:
            raise Undefined(f"{a.name} is freed twice, or was never allocated")
        if p.addr != a.base:
            raise Undefined(f"freeing an address inside {a.name}, not its start")
        a.live = False
        a.cells = []
        a.ptrs = {}

    def find(self, space: str, addr: int) -> Ptr:
        """The pointer an integer makes: of the live allocation the address lies in, if one."""
        for i in range(len(self.allocs) - 1, 0, -1):
            a = self.allocs[i]
            if a.live and a.space == space and a.base <= addr <= a.base + a.size:
                return Ptr(i, addr)
        return Ptr(0, addr)

    def move(self, p: Ptr, space: str, by: int) -> Ptr:
        return Ptr(p.alloc, (p.addr + by) & ((1 << self.data.ptrs[space]) - 1))

    def reach(self, p: Ptr, size: int, align: int, what: str) -> tuple[Alloc, int]:
        """The allocation and the offset of an access, checked."""
        a = self.allocs[p.alloc]
        if p.alloc == 0:
            raise Undefined(f"{what} through " + ("null" if p.addr == 0 else "no allocation"))
        if not a.live:
            raise Undefined(f"{what} of {a.name} after its end")
        at = p.addr - a.base
        if at < 0 or at + size > a.size:
            raise Undefined(f"{what} of {size} at offset {at} of {a.name}, whose size is {a.size}")
        if p.addr % align != 0:
            raise Undefined(f"{what} at offset {at} of {a.name} is not aligned to {align}")
        return a, at

    # ---- cells

    def write_cells(self, a: Alloc, at: int, cells: list[int]) -> None:
        if not a.writable:
            raise Undefined(f"a store into {a.name}, which is constant")
        wide = 1
        for kept in a.ptrs:
            alloc_space = self.allocs[a.ptrs[kept]].space
            wide = max(wide, self.data.ptrs[alloc_space] // self.data.unit)
        for i in range(at - wide + 1, at + len(cells)):
            if i in a.ptrs:
                del a.ptrs[i]
        for i in range(len(cells)):
            a.cells[at + i] = cells[i]

    def split(self, n: int, size: int) -> list[int]:
        unit = self.data.unit
        cells = [(n >> (unit * i)) & ((1 << unit) - 1) for i in range(size)]
        if self.data.endian == "big":
            cells.reverse()
        return cells

    def join(self, cells: list[int]) -> int:
        if self.data.endian == "big":
            cells = cells[::-1]
        n = 0
        for i in range(len(cells)):
            n |= cells[i] << (self.data.unit * i)
        return wrap(n, self.data.unit * len(cells))

    # ---- typed access

    def load(self, t: Type, p: Ptr, align: int) -> Scalar:
        size = self.data.size(t)
        a, at = self.reach(p, size, align if align else size, f"a load of {show_type(t)}")
        cells = a.cells[at : at + size]
        for i in range(size):
            if cells[i] < 0:
                raise Undefined(
                    f"a load of {show_type(t)} at offset {at} of {a.name}, never written"
                )
        n = self.join(cells)
        match t.kind:
            case Kind.PTR:
                addr = n & ((1 << self.data.bits(t)) - 1)
                if at in a.ptrs:
                    return Ptr(a.ptrs[at], addr)
                return self.find(t.name, addr)
            case Kind.FLOAT:
                return bits_float(n, t.bits)
            case _:
                return n

    def store(self, t: Type, v: Scalar, p: Ptr, align: int) -> None:
        size = self.data.size(t)
        a, at = self.reach(p, size, align if align else size, f"a store of {show_type(t)}")
        self.write_cells(a, at, self.split(self.to_bits(t, v), size))
        if isinstance(v, Ptr) and v.alloc != 0:
            a.ptrs[at] = v.alloc

    def to_bits(self, t: Type, v: Scalar) -> int:
        if isinstance(v, Ptr):
            return v.addr
        if isinstance(v, float):
            return float_bits(v, t.bits)
        return v

    def copy(self, to: Ptr, source: Ptr, size: int, overlap: bool) -> None:
        """Copies cells as they are, unwritten ones too: padding is no error."""
        if size == 0:
            return
        a, at = self.reach(source, size, 1, "a copy")
        b, bt = self.reach(to, size, 1, "a copy")
        if not overlap and a is b and abs(at - bt) < size:
            raise Undefined(f"memcpy of overlapping parts of {a.name}")
        cells = a.cells[at : at + size]
        kept: list[tuple[int, int]] = []
        for i in a.ptrs:
            if at <= i < at + size:
                kept.append((i - at + bt, a.ptrs[i]))
        self.write_cells(b, bt, cells)
        for place, alloc in kept:
            b.ptrs[place] = alloc

    def fill(self, to: Ptr, cell: int, size: int) -> None:
        if size == 0:
            return
        a, at = self.reach(to, size, 1, "a fill")
        self.write_cells(a, at, [cell & ((1 << self.data.unit) - 1)] * size)

    # ---- symbols

    def function_at(self, p: Ptr) -> str:
        if p.alloc not in self.functions or p.addr != self.allocs[p.alloc].base:
            raise Undefined("an indirect call through what is no function's address")
        return self.functions[p.alloc]

    def add_function(self, name: str) -> None:
        p = self.allocate(f"function ${name}", CODE, 0, 1, False)
        self.functions[p.alloc] = name
        self.symbols[name] = p
