# SPDX-License-Identifier: MIT
"""MIR's types: `i8 i16 i32 i64 f16 f32 f64 ptr<space>`, vectors of the scalars, opaque handles.

A type is one frozen record, not a class per kind, so types compare with `==` and are dictionary
keys everywhere. Integers have no sign: the instruction says how it reads them.
"""

from __future__ import annotations

from dataclasses import dataclass, replace
from enum import Enum


class Kind(Enum):
    INT = "int"
    FLOAT = "float"
    PTR = "ptr"
    HANDLE = "handle"
    PARAM = "parameter"  # an op's `T`, in its signature alone


@dataclass(frozen=True)
class Type:
    kind: Kind
    bits: int = 0  # an int's or a float's width; a pointer's is its space's, in the data layout
    name: str = ""  # a pointer's address space, or a handle's name
    lanes: int = 1  # more than 1: a vector
    lang: str = ""  # a language's type, `py::any`, whose bits are those of the rest of this record
    ref: bool = False  # ... an object of its collector's


# the default address space, of the stack, of globals and of the heap; it prints as plain `ptr`
DATA = "data"
# the address space functions are in
CODE = "code"

I8 = Type(Kind.INT, 8)
I16 = Type(Kind.INT, 16)
I32 = Type(Kind.INT, 32)
I64 = Type(Kind.INT, 64)
F16 = Type(Kind.FLOAT, 16)
F32 = Type(Kind.FLOAT, 32)
F64 = Type(Kind.FLOAT, 64)
PTR = Type(Kind.PTR, 0, DATA)
FNPTR = Type(Kind.PTR, 0, CODE)

INTS = [I8, I16, I32, I64]
FLOATS = [F32, F64]
HANDLES = ["image", "sampler"]
SCALARS: dict[str, Type] = {
    "i8": I8,
    "i16": I16,
    "i32": I32,
    "i64": I64,
    "f16": F16,
    "f32": F32,
    "f64": F64,
}


def ptr(space: str) -> Type:
    return Type(Kind.PTR, 0, space)


def core_type(t: Type) -> Type:
    """What a language's type is made of."""
    return t if t.lang == "" else replace(t, lang="", ref=False)


def show_type(t: Type) -> str:
    if t.lang:
        return t.lang
    if t.lanes > 1:
        return f"v{t.lanes}{show_type(Type(t.kind, t.bits, t.name))}"
    match t.kind:
        case Kind.INT:
            return f"i{t.bits}"
        case Kind.FLOAT:
            return f"f{t.bits}"
        case Kind.PTR:
            return "ptr" if t.name == DATA else f"ptr<{t.name}>"
        case Kind.HANDLE | Kind.PARAM:
            return t.name


def type_named(word: str) -> Type | None:
    """The type a word of text names, but for `ptr<space>`, whose space is words of its own."""
    if word in SCALARS:
        return SCALARS[word]
    if word == "ptr":
        return PTR
    if word in HANDLES:
        return Type(Kind.HANDLE, 0, word)
    if word.startswith("v"):
        for name in SCALARS:
            count = word[1 : len(word) - len(name)]
            if word.endswith(name) and count.isdigit() and int(count) > 1:
                return Type(SCALARS[name].kind, SCALARS[name].bits, "", int(count))
    return None


def is_type(known: Type | None, t: Type) -> bool:
    return known is not None and known == t


def is_int(t: Type) -> bool:
    return t.kind == Kind.INT and t.lanes == 1


def is_float(t: Type) -> bool:
    """The floats the instructions compute with; f16 is only a type so far."""
    return t.kind == Kind.FLOAT and t.lanes == 1 and t.bits != 16


def is_ptr(t: Type) -> bool:
    return t.kind == Kind.PTR


def is_scalar(t: Type) -> bool:
    return is_int(t) or is_float(t) or is_ptr(t)
