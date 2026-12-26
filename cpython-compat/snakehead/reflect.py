# SPDX-License-Identifier: MIT
"""snakehead.reflect: fields by name, typed (step 1; specification 3.6).

Under CPython these are ordinary Python. They check what compiled code checks, and raise the
exception the compiled form raises (P3), so a program stops the same way on
both sides:

- `fields(x)`: the annotated fields of a class, or of an object's class, as `FieldInfo`s (the
  fields `dataclasses.fields()` lists, a base class's first).
- `get(o, name, T)`, `get_optional(o, name, T)`: a field read as a `T` (or `T | None`). `T` is
  int, float, bool, str, a class, an Enum or a fixed-width type; an int field read as a float
  converts, as `float(x)` does.
- `get_list(o, name, T)`, `get_dict(o, name, K, V)` (step 2): a field declared `list[T]` or
  `dict[K, V]` (or that `| None`), with exactly those types, read as itself: the list or dict the
  object holds, not a copy. `T` and `V` are a `type[T]` form or `Any`; another declared type is
  `TypeError: field 'n' of 'C' is not a list[T]`, and None `... is None, not a list[T]`.
- `set(o, name, value)`: a field written, converted (an int into a float field, a float into an f32 by rounding, a range check for fixed-width ints).
- `tag(f, T)`, `tags(f, T)`: the field's `Annotated[...]` extras of type `T` (exactly: a bool
  is not an int here). Extras and `field(metadata=...)` values are constants (N5).
- `Kind`: what kind of value a field holds, one member per `snakehead::Kind`.
- `method(o, name, R, A1, ..., An)`, `as_method(m, R, A1, ..., An)` (step 3, N1): a bound method
  read by name, as a `MethodN[R, A1, ..., An]` (0 to 4 parameters), whose signature must be
  exactly that (an int parameter is not a float one): another is `TypeError: method 'n' of 'C' is
  not a (A1, ...) -> R`, a field, property, static or class method `TypeError: 'n' of 'C' is not a
  method` (`reflect.as_method() takes a bound method` for what getattr read), a name that is no
  attribute (or a dunder) CPython's AttributeError.
- `find_type(name, C)` (step 4): the class named "module.Name" ("Name": the main module's) where
  it is C or derives from C, or None where the program has no such module or the module no such
  name; another attribute, or a dunder name, is `TypeError: 'name' is not a class derived from
  C`. The standard library's modules and snakehead's are not the program's (None). A class found
  is constructed by calling it, as a `type[C]` value is.

Fields reflection reads by name from step 2 on (a `list[int]`, a union, a value struct...) are
listed by `fields()`, and `get`/`set` of one raise `TypeError` here as compiled code does.
The other errors are CPython's own where it has them (specification 4.3, rows 14 to 23): a name
that is no attribute, a dunder name, `AttributeError`; a frozen dataclass,
`dataclasses.FrozenInstanceError`; a value of another type, `TypeError: field 'n' of 'C' takes
T, not U`.
"""
from __future__ import annotations

import dataclasses
import enum
import inspect
import sys
import types
import typing
from collections.abc import Callable, Mapping
from typing import Any, TypeVar

import snakehead

__all__ = ["Kind", "FieldInfo", "fields", "get", "get_optional", "get_list", "get_dict", "set", "tag", "tags",
           "Method0", "Method1", "Method2", "Method3", "Method4", "method", "as_method", "find_type"]

T = TypeVar("T")
R = TypeVar("R", covariant=True)
A1 = TypeVar("A1", contravariant=True)
A2 = TypeVar("A2", contravariant=True)
A3 = TypeVar("A3", contravariant=True)
A4 = TypeVar("A4", contravariant=True)


class Kind(enum.Enum):
    NONE = 0
    BOOL = 1
    INT = 2
    FLOAT = 3
    STR = 4
    FIXED = 5
    ENUM = 6
    CLASS = 7
    VALUE = 8
    LIST = 9
    DICT = 10
    SET = 11
    TUPLE = 12
    TYPE = 13
    FUNCTION = 14
    ANY = 15


@dataclasses.dataclass(frozen=True)
class FieldInfo:
    name: str
    kind: Kind
    optional: bool               # T | None
    cls: type | None             # the class, for CLASS, VALUE and ENUM kinds
    metadata: Mapping[str, Any]  # field(metadata=...), read-only
    _tags: tuple[object, ...] = dataclasses.field(default=(), repr=False, compare=False)
    _opaque: bool = dataclasses.field(default=False, repr=False, compare=False)
    _literal: bool = dataclasses.field(default=False, repr=False, compare=False)


_FIXED_INT: tuple[type, ...] = (snakehead.i8, snakehead.i16, snakehead.i32, snakehead.i64, snakehead.u8, snakehead.u16, snakehead.u32, snakehead.u64)
_FIXED_FLOAT: tuple[type, ...] = (snakehead.f32, snakehead.f64)
_VALUE_SCALARS: tuple[type, ...] = (int, float, bool) + _FIXED_INT + _FIXED_FLOAT


def _is_dunder(name: str) -> bool:
    return len(name) > 4 and name.startswith("__") and name.endswith("__")


def _hints(cls: type) -> dict[str, Any]:
    # (a hint with no arguments, dynamic code's: as compiled code takes it, a list or a tuple of Anys, an Any for others)
    bare: dict[Any, Any] = {list: list[Any], tuple: tuple[Any, ...], dict: Any, set: Any, frozenset: Any}
    hints = typing.get_type_hints(cls, include_extras=True)
    return {n: bare.get(t, t) if isinstance(t, type) else t for n, t in hints.items()}


def _is_value_struct(cls: type, seen: tuple[type, ...] = ()) -> bool:
    """A frozen dataclass (or a NamedTuple) of value fields, with no base: a C++ value struct."""
    if cls in seen:
        return True
    namedtuple = issubclass(cls, tuple) and hasattr(cls, "_fields")
    if namedtuple:
        if cls.__bases__ != (tuple,):
            return False
    elif not (dataclasses.is_dataclass(cls) and cls.__dataclass_params__.frozen  # type: ignore[attr-defined]
              and cls.__bases__ == (object,)):
        return False
    hints = _hints(cls)
    names = list(getattr(cls, "_fields", ())) if namedtuple else [f.name for f in dataclasses.fields(cls)]
    return all(_is_value_type(hints[n], seen + (cls,)) for n in names)


def _is_value_type(t: Any, seen: tuple[type, ...]) -> bool:
    if typing.get_origin(t) is typing.Annotated:
        return _is_value_type(typing.get_args(t)[0], seen)
    if typing.get_origin(t) is typing.Literal:
        return all(isinstance(a, (int, enum.Enum)) and not isinstance(a, str) for a in typing.get_args(t))
    if t in _VALUE_SCALARS:
        return True
    if isinstance(t, type) and issubclass(t, enum.Enum):
        return True
    return isinstance(t, type) and _is_value_struct(t, seen)


class _Type(typing.NamedTuple):
    kind: Kind
    optional: bool
    cls: type | None
    opaque: bool       # listed, but read and written by name from step 2 on
    literal: bool
    any_elems: bool    # list[Any], dict[str, Any]


def _classify(t: Any) -> _Type:
    """A field's annotation as compiled code's table holds it (Reflect_tables.field_type)."""
    origin, args = typing.get_origin(t), typing.get_args(t)
    if origin is typing.Annotated:
        return _classify(args[0])
    if t is None or t is type(None):
        return _Type(Kind.NONE, False, None, False, False, False)
    if origin is typing.Union or origin is types.UnionType:
        rest = [a for a in args if a is not type(None)]
        if len(rest) == 1 and len(args) == 2:
            inner = _classify(rest[0])
            # T | None of an object is a pointer; of a value, a variant (step 2)
            return inner._replace(optional=True, opaque=inner.opaque or inner.kind not in (Kind.CLASS, Kind.ANY))
        return _Type(Kind.ANY, False, None, True, False, False)
    if origin is typing.Literal:
        first = args[0]
        base: Any = type(first) if not isinstance(first, enum.Enum) else type(first)
        return _classify(base)._replace(literal=True)
    if t is bool:
        return _Type(Kind.BOOL, False, None, False, False, False)
    if t is int:
        return _Type(Kind.INT, False, None, False, False, False)
    if t is float:
        return _Type(Kind.FLOAT, False, None, False, False, False)
    if t is str:
        return _Type(Kind.STR, False, None, False, False, False)
    if t in _FIXED_INT or t in _FIXED_FLOAT:
        return _Type(Kind.FIXED, False, None, False, False, False)
    if t is Any:
        return _Type(Kind.ANY, False, None, False, False, False)
    if origin is list:
        boxes = args == (Any,)
        return _Type(Kind.LIST, False, None, not boxes, False, boxes)
    if origin is dict:
        boxes = args == (str, Any)
        return _Type(Kind.DICT, False, None, not boxes, False, boxes)
    if origin in (set, frozenset):
        return _Type(Kind.SET, False, None, True, False, False)
    if origin is tuple:
        return _Type(Kind.TUPLE, False, None, True, False, False)
    if origin is type:
        return _Type(Kind.TYPE, False, None, True, False, False)
    if origin is Callable or origin is typing.Callable:
        return _Type(Kind.FUNCTION, False, None, True, False, False)
    if isinstance(t, type):
        if issubclass(t, enum.Enum):
            return _Type(Kind.ENUM, False, t, False, False, False)
        if typing.is_typeddict(t):
            return _Type(Kind.DICT, False, None, True, False, False)
        if _is_value_struct(t):
            return _Type(Kind.VALUE, False, t, True, False, False)
        if getattr(t, "_is_protocol", False):
            return _Type(Kind.CLASS, False, None, True, False, False)
        return _Type(Kind.CLASS, False, t, False, False, False)
    if origin is not None and isinstance(origin, type):   # an instance of a generic class
        return _Type(Kind.CLASS, False, None, True, False, False)
    return _Type(Kind.ANY, False, None, True, False, False)


def _class_of(x: object) -> type:
    return x if isinstance(x, type) else type(x)


def _dataclass_fields(cls: type) -> tuple[dataclasses.Field[Any], ...]:
    return dataclasses.fields(cls) if dataclasses.is_dataclass(cls) else ()


def fields(x: object) -> list[FieldInfo]:
    """The annotated fields of a class, or of an object's class, a base class's first."""
    cls = _class_of(x)
    hints = _hints(cls)
    out: list[FieldInfo] = []
    for f in _dataclass_fields(cls):
        ann = hints[f.name]
        ty = _classify(ann)
        extras = typing.get_args(ann)[1:] if typing.get_origin(ann) is typing.Annotated else ()
        out.append(FieldInfo(f.name, ty.kind, ty.optional, ty.cls, f.metadata, tuple(extras), ty.opaque, ty.literal))
    return out


def _absent(o: object, name: str) -> AttributeError:
    return AttributeError(f"'{type(o).__name__}' object has no attribute '{name}'")


def _type_text(t: Any) -> str:
    """A field's annotation as compiled code names it (reflect.cpp's field_type_text)."""
    origin, args = typing.get_origin(t), typing.get_args(t)
    if origin is typing.Annotated:
        return _type_text(args[0])
    if t is None or t is type(None):
        return "None"
    if t is Any:
        return "Any"
    if origin is typing.Union or origin is types.UnionType:
        rest = [a for a in args if a is not type(None)]
        if len(rest) == 1 and len(args) == 2:
            return f"{_type_text(rest[0])} | None"
        return "Any"
    if origin is typing.Literal:
        return _type_text(type(args[0]))
    if origin is not None and isinstance(origin, type):
        return f"{origin.__name__}[{', '.join(_type_text(a) for a in args)}]"
    if isinstance(t, type):
        return t.__name__
    return str(t)


def _field(o: object, name: str) -> tuple[_Type, dataclasses.Field[Any]]:
    """The annotated field [name] of o's class, as get and set read it (reflect.cpp's checks)."""
    if _is_dunder(name):
        raise _absent(o, name)
    cls = type(o)
    for f in _dataclass_fields(cls):
        if f.name == name:
            return _classify(_hints(cls)[name]), f
    if _class_member(cls, name):
        raise TypeError(f"'{name}' of '{cls.__name__}' is not a field")
    if not hasattr(o, name):
        raise _absent(o, name)
    raise TypeError(f"'{name}' of '{cls.__name__}' has no class-body annotation: "
                    "reflect.get() and reflect.set() read annotated fields (M5)")


def _class_member(cls: type, name: str) -> bool:
    """A member of the class that is no field (a method, a property, a ClassVar, an InitVar's
    default), found without running a property's getter, as compiled code's table finds it."""
    try:
        inspect.getattr_static(cls, name)
    except AttributeError:
        return False
    return True


def _int_like(v: object) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _get(o: object, name: str, t: type[Any], optional: bool) -> Any:
    ty, _ = _field(o, name)
    cls = type(o).__name__
    if ty.opaque:
        raise TypeError(f"field '{name}' of '{cls}' is of a type reflection reads by name from step 2 on (4.3)")
    v = getattr(o, name)
    if v is None:
        if not optional or ty.kind not in (Kind.CLASS, Kind.ANY, Kind.NONE):
            raise TypeError(f"field '{name}' of '{cls}' is None: read it with reflect.get_optional()")
        return None
    wrong = TypeError(f"field '{name}' of '{cls}' holds a {type(v).__name__}, not the type reflect.get() asked for "
                      "(only an int converts, to a float: 4.2)")
    anyf = ty.kind is Kind.ANY
    if t is int:
        if _int_like(v) and (anyf or ty.kind is Kind.INT or (ty.kind is Kind.FIXED and not isinstance(v, float))):
            return int(v)
        raise wrong
    if t is float:
        if isinstance(v, float) and (anyf or ty.kind in (Kind.FLOAT, Kind.FIXED)):
            return float(v)
        if _int_like(v) and (anyf or ty.kind in (Kind.INT, Kind.FIXED)):
            return float(v)
        raise wrong
    if t is bool:
        if type(v) is bool:
            return v
        raise wrong
    if t is str:
        if isinstance(v, str):
            return v
        raise wrong
    if isinstance(t, type) and issubclass(t, enum.Enum):
        if ty.kind is Kind.ENUM and ty.cls is t:
            return v
        raise wrong
    if t in _FIXED_INT:
        if _int_like(v):
            return t(v)   # kept modulo its width, as i32(x) keeps it
        raise wrong
    if t in _FIXED_FLOAT:
        if isinstance(v, float) or _int_like(v):
            return t(v)   # an f32 rounds, on both sides
        raise wrong
    if isinstance(t, type) and isinstance(v, t) and not isinstance(v, (int, float, str, enum.Enum)):
        return v
    raise wrong


def get(o: object, name: str, t: type[T]) -> T:
    """Field [name] of o, read as a T."""
    result: T = _get(o, name, t, False)
    return result


def get_optional(o: object, name: str, t: type[T]) -> T | None:
    """Field [name] of o, read as a T or None."""
    result: T | None = _get(o, name, t, True)
    return result


def _container(o: object, name: str, origin: type, args: tuple[Any, ...]) -> Any:
    ty, _ = _field(o, name)
    cls = type(o).__name__
    want = f"{origin.__name__}[{', '.join(_type_text(a) for a in args)}]"
    ann = _hints(type(o))[name]
    if typing.get_origin(ann) is typing.Annotated:
        ann = typing.get_args(ann)[0]
    if typing.get_origin(ann) in (typing.Union, types.UnionType):
        rest = [a for a in typing.get_args(ann) if a is not type(None)]
        if len(rest) == 1 and len(typing.get_args(ann)) == 2:
            ann = rest[0]
    if typing.get_origin(ann) is not origin or typing.get_args(ann) != args:
        raise TypeError(f"field '{name}' of '{cls}' is not a {want}")
    v = getattr(o, name)
    if v is None:
        raise TypeError(f"field '{name}' of '{cls}' is None, not a {want}")
    return v


def get_list(o: object, name: str, t: type[T]) -> list[T]:
    """Field [name] of o, declared list[T], as the list itself."""
    result: list[T] = _container(o, name, list, (t,))
    return result


K = TypeVar("K")
V = TypeVar("V")


def get_dict(o: object, name: str, k: type[K], v: type[V]) -> dict[K, V]:
    """Field [name] of o, declared dict[K, V], as the dict itself."""
    result: dict[K, V] = _container(o, name, dict, (k, v))
    return result


def set(o: object, name: str, value: Any) -> None:  # noqa: A001 (the design's name)
    """Field [name] of o written, converted: an int into a float field, a float into an f32."""
    cls = type(o)
    # a frozen dataclass's own __setattr__ refuses every name, a field of one above it its own
    params = getattr(cls, "__dataclass_params__", None)
    own_frozen = params is not None and params.frozen and "__setattr__" in cls.__dict__
    if own_frozen or any(f.name == name for k in cls.__mro__[1:] if _frozen_dataclass(k) for f in dataclasses.fields(k)):
        raise dataclasses.FrozenInstanceError(f"cannot assign to field '{name}'")
    if _is_dunder(name):
        raise _absent(o, name)
    found = [f for f in _dataclass_fields(cls) if f.name == name]
    if not found:
        if _class_member(cls, name):
            raise TypeError(f"'{name}' of '{cls.__name__}' is not a field")
        if not hasattr(o, name):
            raise AttributeError(f"'{cls.__name__}' object has no attribute '{name}' and no __dict__ for setting new attributes")
        raise TypeError(f"'{name}' of '{cls.__name__}' has no class-body annotation: "
                        "reflect.get() and reflect.set() read annotated fields (M5)")
    ann = _hints(cls)[name]
    ty = _classify(ann)
    if ty.opaque or ty.literal or ty.kind is Kind.ENUM:
        raise TypeError(f"field '{name}' of '{cls.__name__}' is of a type reflection writes by name from step 2 on (4.3)")
    wrong = TypeError(f"field '{name}' of '{cls.__name__}' takes {_type_text(ann)}, not {type(value).__name__}")
    v: Any = value
    k = ty.kind
    base = typing.get_args(ann)[0] if typing.get_origin(ann) is typing.Annotated else ann
    if k is Kind.NONE:
        if value is not None:
            raise wrong
    elif k is Kind.BOOL:
        if type(value) is not bool:
            raise wrong
    elif k is Kind.INT:
        if not _int_like(value):
            raise wrong
    elif k is Kind.FLOAT:
        if isinstance(value, float):
            pass
        elif _int_like(value):
            v = float(value)
        else:
            raise wrong
    elif k is Kind.STR:
        if not isinstance(value, str):
            raise wrong
    elif k is Kind.FIXED:
        if base in _FIXED_FLOAT:
            if not (isinstance(value, float) or _int_like(value)):
                raise wrong
            v = float(base(value))
        else:
            if not _int_like(value):
                raise wrong
            v = int(base(value))   # kept modulo its width when stored
    elif k is Kind.CLASS:
        if value is None:
            if not ty.optional:
                raise wrong
        elif ty.cls is None or not isinstance(value, ty.cls):
            raise wrong
    elif k is Kind.LIST:
        if type(value) is not list:
            raise wrong
    elif k is Kind.DICT:
        if type(value) is not dict:
            raise wrong
    setattr(o, name, v)


def _frozen_dataclass(k: type) -> bool:
    params = getattr(k, "__dataclass_params__", None)
    return params is not None and bool(params.frozen) and "__dataclass_fields__" in k.__dict__


def tag(f: FieldInfo, t: type[T]) -> T | None:
    """The field's first Annotated extra of type T (exactly), or None."""
    for x in f._tags:
        if type(x) is t:
            found: T = x
            return found
    return None


def tags(f: FieldInfo, t: type[T]) -> list[T]:
    """The field's Annotated extras of type T (exactly)."""
    return [x for x in f._tags if type(x) is t]


# -- methods by name (step 3, N1) -----------------------------------------------------------

class Method0(typing.Protocol[R]):
    """A bound method of no parameters returning R, read by name."""
    def __call__(self) -> R: ...


class Method1(typing.Protocol[R, A1]):
    """A bound method of one parameter, read by name."""
    def __call__(self, a1: A1, /) -> R: ...


class Method2(typing.Protocol[R, A1, A2]):
    """A bound method of two parameters, read by name."""
    def __call__(self, a1: A1, a2: A2, /) -> R: ...


class Method3(typing.Protocol[R, A1, A2, A3]):
    """A bound method of three parameters, read by name."""
    def __call__(self, a1: A1, a2: A2, a3: A3, /) -> R: ...


class Method4(typing.Protocol[R, A1, A2, A3, A4]):
    """A bound method of four parameters, read by name."""
    def __call__(self, a1: A1, a2: A2, a3: A3, a4: A4, /) -> R: ...


def _none(t: Any) -> Any:
    return type(None) if t is None else t


def _signature_text(r: Any, params: tuple[Any, ...]) -> str:
    return "(" + ", ".join(_type_text(p) for p in params) + ") -> " + _type_text(r)


def _checked(o: object, name: str, f: Any, r: Any, params: tuple[Any, ...]) -> None:
    """f, the function of o's method [name], has exactly the signature (params) -> r."""
    sig = inspect.signature(f)
    ps = list(sig.parameters.values())[1:]
    hints = typing.get_type_hints(f)
    same = (len(ps) == len(params)
            and all(p.kind in (p.POSITIONAL_ONLY, p.POSITIONAL_OR_KEYWORD) and p.name in hints
                    and hints[p.name] == _none(t) for p, t in zip(ps, params))
            and "return" in hints and hints["return"] == _none(r))
    if not same:
        raise TypeError(f"method '{name}' of '{type(o).__name__}' is not a {_signature_text(r, params)}")


def method(o: object, name: str, r: Any, *params: Any) -> Any:
    """o's bound method [name], of exactly the signature (params) -> r."""
    if len(params) > 4:
        raise TypeError("reflect.method() takes at most 4 parameter types (Method0 to Method4)")
    if _is_dunder(name):
        raise _absent(o, name)
    cls = type(o)
    try:
        static = inspect.getattr_static(cls, name)
    except AttributeError:
        if hasattr(o, name):
            raise TypeError(f"'{name}' of '{cls.__name__}' is not a method") from None
        raise _absent(o, name) from None
    if not inspect.isfunction(static):
        raise TypeError(f"'{name}' of '{cls.__name__}' is not a method")
    _checked(o, name, static, r, params)
    return getattr(o, name)


def as_method(m: Any, r: Any, *params: Any) -> Any:
    """m, a bound method (getattr(o, name)), checked to be of exactly the signature (params) -> r."""
    if not inspect.ismethod(m) or isinstance(m.__self__, type):   # a field's value, a static or class method
        raise TypeError("reflect.as_method() takes a bound method")
    return method(m.__self__, m.__func__.__name__, r, *params)


# -- classes by name (step 4) ---------------------------------------------------------------

def find_type(name: str, base: type[T]) -> type[T] | None:
    """The class [name] ("module.Name", or "Name" of the main module) that is base or derives from it."""
    mod, _, attr = name.rpartition(".")
    mod = mod or "__main__"
    if _is_dunder(attr):
        raise TypeError(f"'{name}' is not a class derived from {base.__name__}")
    top = mod.split(".")[0]
    if top in sys.stdlib_module_names or top in ("builtins", "snakehead"):
        return None
    m = sys.modules.get(mod)
    if m is None or not hasattr(m, attr):
        return None
    t = getattr(m, attr)
    if not (isinstance(t, type) and issubclass(t, base)):
        raise TypeError(f"'{name}' is not a class derived from {base.__name__}")
    found: type[T] = t
    return found
