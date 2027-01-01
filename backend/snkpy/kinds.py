# SPDX-License-Identifier: MIT
"""What a register may hold, as numbers: a type of the image, or one of the few below. One table for an image."""

from __future__ import annotations

from snkbe.shape import T_F64, T_I8, T_PTR
from snkbe.table import Table
from snkbe.flat import Kit
from snkpy import image as im
from snkpy.image import Image

UNSET = -1  # nothing
# (K_SMALL: an int that is known to be a small one; only the guarded form has it)
K_SMALL, K_INT, K_FLOAT, K_BOOL, K_NONE, K_ANY, K_OBJECT, K_CLASH, K_STR, K_ANYS, K_UNKNOWN = range(11)
SMALL = [-5]
UNKNOWN = [-3]  # of what is read there is no telling here
REFERENCES = [im.STR, im.LIST, im.DICT, im.CLASS, im.TUPLE, 10, 11, 12, 14, 16, 20]
OBJECT = [-1]  # a reference, of what is not known
CLASH = [-2]  # it depends on the way here, so nothing may read it
T_ANY = [13]


class Kinds:
    def __init__(self, image: Image, table: Table) -> None:
        self.image = image
        self.kit = Kit(table)
        self.int = self.ref = self.any = -1
        self.numbers: dict[tuple[int, ...], int] = {}
        self.all: list[list[int]] = []  # by number: the type as the image has it, its tag first
        self.mir: list[int] = []  # ... and MIR's, by its number; -1: there is none
        self.typed: list[int] = []  # by the image's number for a type
        self.shapes: dict[str, int] = {}  # of the extension's ops, and others by a word
        self.runtime: dict[str, list[tuple[list[int], list[int], int, str]]] = {}  # by name: arguments, results, shape and own name
        self.functions = {name: i for i, name in enumerate(image.functions)}
        self.int = self.kit.type(table.types["py::int"])
        self.ref = self.kit.type(table.types["py::ref"])
        self.any = self.kit.type(table.types["py::any"])
        anys = image.types.index(T_ANY) if T_ANY in image.types else -1
        for t in [SMALL, [im.INT], [im.FLOAT], [im.BOOL], [im.NONE], T_ANY, OBJECT, CLASH, [im.STR], [im.LIST, anys, 0], UNKNOWN]:
            self.of(t)
        self.all[K_SMALL] = self.all[K_INT]
        self.typed = [self.of(t) for t in image.types]

    def of(self, t: list[int]) -> int:
        key = tuple(t)
        n = self.numbers.get(key, -1)
        if n < 0:
            n = len(self.all)
            self.numbers[key] = n
            self.all.append(t)
            self.mir.append(-1)
            m = self.made_of(t)
            if m == self.any and m >= 0 and n > K_ANY:  # (`int | None`, a union: the same word as an Any's, and no more is known of it)
                self.numbers[key] = K_ANY
                self.all.pop()
                self.mir.pop()
                return K_ANY
            self.mir[n] = m
        return n

    def at(self, i: int) -> int:
        """The image's type i."""
        return self.typed[i] if 0 <= i < len(self.typed) else K_OBJECT

    def made_of(self, t: list[int]) -> int:
        tag = t[0]
        if tag == im.INT or tag == 15 or tag == 17 or t == SMALL:  # (an Enum's member: its place; a type: where it is described)
            return self.int
        if tag == im.FLOAT:
            return T_F64
        if tag == im.BOOL:
            return T_I8
        if tag in REFERENCES or t == OBJECT:
            return self.ref
        if tag == im.OPT:  # None is no object, and beside a number it makes an Any
            of = self.image.types[t[1]] if t[1] < len(self.image.types) else OBJECT
            inner = self.made_of(of)
            return self.ref if inner == self.ref else self.any if inner >= 0 else -1
        if tag in [13, 18, 21]:  # (an Any, one of known members, a union)
            return self.any
        return T_PTR if t == CLASH else -1  # (none that a register has)
