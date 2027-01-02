# SPDX-License-Identifier: MIT
"""The VM image a program is written as (vmgen.ml, "the image's tables" and write_image): its tables,
each giving a key the next index the first time, whose entries are written as they are met."""

from __future__ import annotations

from syntax.own_member import written
from vm.inline import Inliner, Raw
from vm.vm_natives import OP_CODES

IMAGE_MAGIC = 0x43424853
IMAGE_VERSION = 39


class Unsupported(Exception):
    """What the VM does not run (vmgen.ml's Unsupported)."""

    def __init__(self, text: str, line: int) -> None:
        super().__init__(text)
        self.text = text
        self.line = line


def u8(b: bytearray, n: int) -> None:
    b.append(n & 255)


def u16(b: bytearray, n: int) -> None:
    b.append(n & 255)
    b.append(n >> 8 & 255)


def u32(b: bytearray, n: int) -> None:
    b.append(n & 255)
    b.append(n >> 8 & 255)
    b.append(n >> 16 & 255)
    b.append(n >> 24 & 255)


def u64(b: bytearray, n: int) -> None:
    u32(b, n)
    u32(b, n >> 32)


def float_bits(n: int) -> int:
    """The bits of the float an int is, rounded to the nearest, ties to even."""
    if n == 0:
        return 0
    sign = 1 << 63 if n < 0 else 0
    m = abs(n)
    shift = m.bit_length() - 53
    e = shift + 1075
    if shift > 0:
        low = m & (1 << shift) - 1
        m >>= shift
        half = 1 << shift - 1
        if low > half or (low == half and m & 1 == 1):
            m += 1  # (2**53 where all the bits were ones: the addition below carries into the exponent)
    else:
        m <<= -shift
    return sign | (e - 1 << 52) + m


def text(b: bytearray, s: bytes) -> None:
    s = written(s)  # (what is shown or found by its text is the name as the program writes it)
    u32(b, len(s))
    b.extend(s)


def ztext(b: bytearray, s: bytes) -> None:
    """With a NUL after it, not counted: read where the image is."""
    text(b, s)
    b.append(0)


def put_code(b: bytearray, f: Raw) -> None:
    """A function's code and tables, after its record's head."""
    u32(b, len(f.words))
    while len(b) & 3 != 0:
        b.append(0)
    for w in f.words:
        u32(b, w)
    u32(b, len(f.lines))
    for pc, line in f.lines:
        u32(b, pc)
        u32(b, line)
    u32(b, len(f.catches))
    for start, end, target, cls, reg in f.catches:
        u32(b, start)
        u32(b, end)
        u32(b, target)
        u32(b, cls)
        u16(b, reg)
        u16(b, 0)
    u32(b, len(f.types))
    for reg, k in f.types:
        u16(b, reg)
        u16(b, 0)
        u32(b, k)


class Names:
    """A table of names."""

    def __init__(self) -> None:
        self.index: dict[str, int] = {}
        self.out = bytearray()

    def intern(self, name: str) -> int:
        i = self.index.get(name)
        if i is not None:
            return i
        n = len(self.index)
        self.index[name] = n
        text(self.out, name.encode("utf-8"))
        return n


class Image:
    def __init__(self) -> None:
        self.nconsts = 0
        self.consts = bytearray()
        self.ints: dict[int, int] = {}
        self.floats: dict[int, int] = {}
        self.strs: dict[bytes, int] = {}
        self.bytes_: dict[bytes, int] = {}
        self.raws: dict[int, int] = {}
        self.types: dict[str, int] = {}
        self.types_out = bytearray()
        self.funcrefs = Names()
        self.classrefs = Names()
        self.natives = Names()
        self.globals: dict[str, int] = {}
        self.globals_out = bytearray()
        self.nfuncs = 0
        # each record's head, where in it the number of the registers stands, and the function
        self.funcs: list[tuple[bytearray, int, Raw]] = []
        self.classes: list[tuple[str, str, bytearray]] = []  # each class's link, its base's and its record
        self.src_lines: dict[tuple[str, int], str] = {}

    # -- the constants --

    def int_const(self, n: int) -> int:
        i = self.ints.get(n)
        if i is not None:
            return i
        self.ints[n] = self.nconsts
        u8(self.consts, 0)
        u64(self.consts, n)
        return self.next_const()

    def float_const(self, bits: int) -> int:
        i = self.floats.get(bits)
        if i is not None:
            return i
        self.floats[bits] = self.nconsts
        u8(self.consts, 1)
        u64(self.consts, bits)
        return self.next_const()

    def raw_const(self, bits: int) -> int:
        """A word's bits (an Any's)."""
        i = self.raws.get(bits)
        if i is not None:
            return i
        self.raws[bits] = self.nconsts
        u8(self.consts, 1)
        u64(self.consts, bits)
        return self.next_const()

    def str_const(self, s: bytes) -> int:
        s = written(s)  # (before it is looked up: the two names are one text)
        i = self.strs.get(s)
        if i is not None:
            return i
        self.strs[s] = self.nconsts
        u8(self.consts, 2)
        text(self.consts, s)
        return self.next_const()

    def bytes_const(self, s: bytes) -> int:
        i = self.bytes_.get(s)
        if i is not None:
            return i
        self.bytes_[s] = self.nconsts
        u8(self.consts, 3)
        text(self.consts, s)
        return self.next_const()

    def next_const(self) -> int:
        self.nconsts += 1
        return self.nconsts - 1

    # -- the others --

    def add_type(self, key: str, entry: list[int], tail: int = -1) -> int:
        """The index of the type `key` describes; entry: its kind's byte, then its words; tail: a last
        byte, for the kinds that have one."""
        i = self.types.get(key)
        if i is not None:
            return i
        n = len(self.types)
        self.types[key] = n
        u8(self.types_out, entry[0])
        for w in entry[1:]:
            u32(self.types_out, w)
        if tail >= 0:
            u8(self.types_out, tail)
        return n

    def add_global(self, link: str, ty: int) -> int:
        i = self.globals.get(link)
        if i is not None:
            return i
        n = len(self.globals)
        self.globals[link] = n
        text(self.globals_out, link.encode("utf-8"))
        u32(self.globals_out, ty)
        return n

    def add_func(self, head: bytearray, regs_at: int, f: Raw) -> None:
        self.funcs.append((head, regs_at, f))

    def inline_small(self) -> list[Raw]:
        """The functions, small ones in the place of their calls (inline.py), but in a program that loads modules
        while it runs."""
        funcs = [f for _, _, f in self.funcs]
        natives = list(self.natives.index)
        loads = any(n.startswith("import.") for n in natives)
        plain = {self.types[key] for key in ["i", "f", "b", "s"] if key in self.types}
        calls = {OP_CODES["call"], OP_CODES["callmethod"]}
        return Inliner(list(self.funcrefs.index), natives, plain, calls).run(funcs, not loads)

    def write(self, entry: str, modes: list[tuple[str, str]]) -> bytearray:
        """modes: each module's name, and the name of what it is written in."""
        funcs = self.inline_small()
        b = bytearray()
        u32(b, IMAGE_MAGIC)
        u16(b, IMAGE_VERSION)
        u16(b, 0)
        u32(b, self.nconsts)
        b.extend(self.consts)
        u32(b, len(self.types))
        b.extend(self.types_out)
        u32(b, len(self.funcs))
        for (head, regs_at, _), f in zip(self.funcs, funcs):
            b.extend(head[:regs_at])
            u16(b, f.count)
            b.extend(head[regs_at + 2 :])
            put_code(b, f)
        u32(b, len(self.classes))
        self.put_classes(b)
        for names in [self.funcrefs, self.classrefs]:
            u32(b, len(names.index))
            b.extend(names.out)
        u32(b, len(self.globals))
        b.extend(self.globals_out)
        u32(b, len(self.natives.index))
        b.extend(self.natives.out)
        text(b, entry.encode("utf-8"))
        u32(b, len(self.src_lines))
        for file, line in sorted(self.src_lines):
            text(b, file.encode("utf-8"))
            u32(b, line)
            text(b, self.src_lines[(file, line)].encode("utf-8"))
        u32(b, len(modes))
        for module, mode in modes:
            text(b, module.encode("utf-8"))
            text(b, mode.encode("utf-8"))
        return b

    def put_classes(self, b: bytearray) -> None:
        """Each class after its base (a generic class's instance is made when something names it)."""
        records = {link: (base, record) for link, base, record in reversed(self.classes)}
        written: dict[str, bool] = {}
        for link, _base, _record in self.classes:
            chain: list[str] = []
            at = link
            while at in records and at not in written:
                written[at] = True
                chain.append(at)
                at = records[at][0]
            for one in reversed(chain):
                b.extend(records[one][1])
