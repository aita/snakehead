# SPDX-License-Identifier: MIT
"""A type as the compiler's messages write it (Hir.ty_name)."""

from __future__ import annotations

from hir import (
    Program,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TJob,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TPlain,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
)


def ty_name(p: Program, t: Ty) -> str:
    """A type as the compiler's messages write it (Hir.ty_name)."""
    match t:
        case TInt():
            return "int"
        case TFloat():
            return "float"
        case TBool():
            return "bool"
        case TStr():
            return "str"
        case TBytes():
            return "bytes"
        case TByteArray():
            return "bytearray"
        case TArray(item):
            return f"array[{ty_name(p, item)}]"
        case TNone():
            return "None"
        case TAny():
            return "Any"
        case TPlain(name):
            return {"executor": "InterpreterPoolExecutor", "exception_type": "type[BaseException]"}.get(name, "TracebackType")
        case TList(e):
            return f"list[{ty_name(p, e)}]"
        case TSet(e):
            return f"set[{ty_name(p, e)}]"
        case TFrozenSet(e):
            return f"frozenset[{ty_name(p, e)}]"
        case TOptional(e, maybe):
            return f"{ty_name(p, e)} | {'Any' if maybe else 'None'}"
        case TIter(e):
            return f"Iterator[{ty_name(p, e)}]"
        case TTupleOf(e):
            return f"tuple[{ty_name(p, e)}, ...]"
        case TTuple(ts):
            return f"tuple[{ty_names(p, ts)}]"
        case TUnion(ts, maybe):
            return f"{ty_name(p, ts[0])} | Any" if maybe else " | ".join([ty_name(p, u) for u in ts])
        case TDict(key, value):
            return f"dict[{ty_name(p, key)}, {ty_name(p, value)}]"
        case TDictView(view, key, value):
            return f"dict_{view}[{ty_name(p, key)}, {ty_name(p, value)}]"
        case TClass(i):
            c = p.classes[i]
            d = c.origin
            if c.is_self:
                return "Self"
            if d is not None:
                return f"{d.name}[{ty_names(p, tuple(c.targs))}]"
            return c.name if len(c.tparams) == 0 else f"{c.name}[{', '.join(c.tparams)}]"
        case TEnum(i):
            return p.enums[i].name
        case TFixed(name):
            return name
        case TFunc(params, r):
            return f"Callable[[{ty_names(p, params)}], {ty_name(p, r)}]"
        case TGen(y, s, r):
            return f"Generator[{ty_name(p, y)}, {ty_name(p, s)}, {ty_name(p, r)}]"
        case TCoro(r):
            return f"Coroutine[None, None, {ty_name(p, r)}]"
        case TJob(r):
            return f"Future[{ty_name(p, r)}]"
        case TVar(name):
            proto = p.protocols.get(name)
            return name.split("'")[0] if proto is None else proto.name
        case TType(e):
            return f"type[{ty_name(p, e)}]"
        case TLiteral(_, ()):
            return "Never"
        case TLiteral(b, values):
            return f"Literal[{', '.join([literal_name(p, b, v) for v in values])}]"


def ty_names(p: Program, ts: tuple[Ty, ...]) -> str:
    return ", ".join([ty_name(p, t) for t in ts])


def literal_name(p: Program, b: Ty, value: str) -> str:
    kind, _, text = value.partition(" ")
    if kind == "str":
        return "'" + "".join([escaped(ch) for ch in text]) + "'"
    match b:
        case TEnum(i) if kind == "enum":
            e = p.enums[i]
            return f"{e.name}.{e.members[int(text)][0]}"
        case _:
            return text


def escaped(ch: str) -> str:
    """As OCaml's String.escaped writes it, a byte at a time."""
    if ch in '\\"':
        return "\\" + ch
    if ch == "\n":
        return "\\n"
    if ch == "\t":
        return "\\t"
    if ch == "\r":
        return "\\r"
    if ch == "\b":
        return "\\b"
    if " " <= ch <= "~":
        return ch
    return "".join([f"\\{x:03d}" for x in ch.encode("utf-8")])
