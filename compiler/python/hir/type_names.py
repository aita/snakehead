# SPDX-License-Identifier: MIT
"""A type as the compiler's messages write it (Hir.ty_name)."""

from __future__ import annotations

from hir.hir import (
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

GIVEN_CLASS = "_snk_class_"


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
            if c.name.startswith(GIVEN_CLASS):
                # a class of stdlib/ that stands for an instance of a generic one: Popen[str] of _snk_class_Popen_str
                name, _, arg = c.name.removeprefix(GIVEN_CLASS).rpartition("_")
                return f"{name}[{arg}]"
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
        case TLiteral(_, values) if any(is_new_type(v) for v in values):
            return " | ".join([v[v.rindex(".") + 1 :] if is_new_type(v) else literal_name(p, TNone(), v) for v in values])
        case TLiteral(b, values):
            return f"Literal[{', '.join([literal_name(p, b, v) for v in values])}]"


def is_new_type(value: str) -> bool:
    """Whether a Literal type's value stands for the name of a typing.NewType (Hir.is_new_type)."""
    return "$new:" in value


def ty_names(p: Program, ts: tuple[Ty, ...]) -> str:
    return ", ".join([ty_name(p, t) for t in ts])


def ty_key(p: Program, t: Ty) -> str:
    """A type's name with each class's module and every type argument: the same for two types that C++ writes alike."""
    match t:
        case TClass(i):
            c = p.classes[i]
            args = c.tparams if len(c.targs) == 0 else [ty_key(p, u) for u in c.targs]
            return f"{c.module}.{c.name}[{','.join(args)}]"
        case TOptional(e):
            return f"{ty_key(p, e)}|None"
        case TList(e):
            return f"list[{ty_key(p, e)}]"
        case TDict(k, v):
            return f"dict[{ty_key(p, k)},{ty_key(p, v)}]"
        case TSet(e):
            return f"set[{ty_key(p, e)}]"
        case TFrozenSet(e):
            return f"frozenset[{ty_key(p, e)}]"
        case TTuple(ts):
            return f"tuple[{ty_keys(p, ts)}]"
        case TTupleOf(e):
            return f"tuple[{ty_key(p, e)},...]"
        case TIter(e):
            return f"Iterator[{ty_key(p, e)}]"
        case TGen(y, s, r):
            return f"Generator[{ty_key(p, y)},{ty_key(p, s)},{ty_key(p, r)}]"
        case TCoro(e):
            return f"Coroutine[{ty_key(p, e)}]"
        case TJob(e):
            return f"Future[{ty_key(p, e)}]"
        case TUnion(ts):
            return f"Union[{ty_keys(p, ts)}]"
        case TFunc(ps, r):
            return f"Callable[{ty_keys(p, ps)},{ty_key(p, r)}]"
        case TType(e):
            return f"type[{ty_key(p, e)}]"
        case _:
            return ty_name(p, t)


def ty_keys(p: Program, ts: tuple[Ty, ...]) -> str:
    return ",".join([ty_key(p, t) for t in ts])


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
