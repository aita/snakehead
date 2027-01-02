# SPDX-License-Identifier: MIT
"""snakehead.types: the types of Snakehead's own; `make`, a container whose items have the type that is written; and `is_type` and
`narrow`, which test what a value is.
`from snakehead import i32, Ordered` gives the same objects (kept from before this module).

- Fixed-width types (specification 3.3): `i8` ... `u64`, `f32`, `f64`.
  The integer types wrap modulo their width, as C's unsigned arithmetic does, and never
  raise OverflowError: `u64(-1)` is 2**64 - 1, and `+ - * // % & | ^`,
  unary `- + ~` and `<< >>` of one keep its type (`bb << 8` of a u64 is a u64). The other
  operand is the same type or an int, on either side; a shift's count is an int, and
  `int << u8` is an int. `/` and `**` give what the int gives, a float operand a float.
  Compiled code does the same in machine integers. `f32` rounds to the nearest float32;
  arithmetic on it gives a plain `float`, so storing one is explicit, `f32(a + b)`.
- `Ordered`: the bound of a type parameter whose values are compared (`def f[T: Ordered]`),
  as the standard modules heapq and bisect take them. Snakehead admits the types `sorted()` orders:
  int, float, str, bool, fixed-width numbers and tuples of int, float, str and bool; and classes with the
  four order methods, `@dataclass(order=True)` and NamedTuples.
- `Numeric`: the bound of a type parameter that is a number (`def f[T: Numeric]`): `+ - *` and the orders with
  its own type or an int, and unary `-`. Snakehead takes int, float, the fixed-width integers, `decimal.Decimal` and
  `fractions.Fraction`.
- `Closable` and `Seekable`: what has a `close()`, and a file's `seek()` and `tell()`: bounds, and types of parameters,
  fields and elements (`files: list[Closable]`). Files, `StringIO`, `BytesIO` and a program's classes meet them.
- `narrow(T, x)` (specification 3.4): `x` as a `T`, or `TypeError("expected T, got U")` where
  it is not one (`isinstance`), the same compiled. The checked form of `typing.cast`, which
  Snakehead accepts only where the value is a `T` already. `T` may be a container with its types too (`narrow(list[int], x)`).
- `is_type(x, T)`: whether `x` is a container of the type `T` (`is_type(x, list[int])`), which `isinstance` does not tell. Snakehead goes by
  the type that the container has; a container of CPython has none, so here each of its items is looked at.
- `make(T)`, `make(T, x)`: a new container of the type `T` (`make(list[float], [0, 1])` is `[0.0, 1.0]`) that holds what `x` does, an int
  where `T` has a float made a float, and a bool where it has an int an int, in the containers in it too. Compiled, it takes items of that
  type only from then on, unless `fixed_type=False` is given; here it is a list like any other.
"""
from __future__ import annotations

import os
import struct
import types
from collections import deque
from collections.abc import Iterable, Mapping
from typing import TYPE_CHECKING, Any, Literal, Protocol, Self, SupportsFloat, SupportsIndex, TypeVar, Union, get_args, get_origin, overload

if TYPE_CHECKING:
    from typing_extensions import TypeForm, TypeIs

__all__ = ["i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64", "Closable", "Numeric", "Ordered",
           "Seekable", "is_type", "make", "narrow"]

T = TypeVar("T")


# -- type parameters ----------------------------------------------------------------------

class Ordered(Protocol):
    """A type whose values compare with < <= > >= (`def smallest[T: Ordered](xs: list[T]) -> T`)."""

    def __lt__(self, other: Self, /) -> bool: ...
    def __le__(self, other: Self, /) -> bool: ...
    def __gt__(self, other: Self, /) -> bool: ...
    def __ge__(self, other: Self, /) -> bool: ...


class Numeric(Protocol):
    """A number: + - * and the orders with its own type or an int, and unary - (`def square[T: Numeric](x: T) -> T`)."""

    def __add__(self, other: Self | int, /) -> Self: ...
    def __radd__(self, other: int, /) -> Self: ...
    def __sub__(self, other: Self | int, /) -> Self: ...
    def __rsub__(self, other: int, /) -> Self: ...
    def __mul__(self, other: Self | int, /) -> Self: ...
    def __rmul__(self, other: int, /) -> Self: ...
    def __neg__(self) -> Self: ...
    def __lt__(self, other: Self | int, /) -> bool: ...
    def __le__(self, other: Self | int, /) -> bool: ...
    def __gt__(self, other: Self | int, /) -> bool: ...
    def __ge__(self, other: Self | int, /) -> bool: ...


# -- files --------------------------------------------------------------------------------

class Closable(Protocol):
    """What is closed when its use is over: a file, a program's own class."""

    def close(self) -> None: ...


class Seekable(Protocol):
    """A file, or what is read as one, with a position that can be set."""

    def seek(self, pos: int, whence: int = 0, /) -> int: ...
    def tell(self) -> int: ...


# -- fixed-width types ------------------------------------------------------------------

# Whether compiled code's int is Python's of any size (the default) or 64 bits that wrap
# (snakehead build int = "native"): SNAKEHEAD_BIGINT=0 in the environment says the latter.
_BIGINT = os.environ.get("SNAKEHEAD_BIGINT", "1") != "0"


def _wrap(x: int, bits: int, signed: bool) -> int:
    v = x & ((1 << bits) - 1)
    if signed and v >= 1 << (bits - 1):
        v -= 1 << bits
    return v


class _FixedInt(int):
    """An integer of a fixed width: made from any int modulo the width, and kept so by its
    operators (the other operand an int; a float one leaves it to float's)."""

    bits = 64
    signed = True

    def __new__(cls, value: SupportsIndex = 0) -> Self:
        return super().__new__(cls, _wrap(int(value.__index__()), cls.bits, cls.signed))

    def __add__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) + other)

    def __radd__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(other + int.__index__(self))

    def __sub__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) - other)

    def __rsub__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(other - int.__index__(self))

    def __mul__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) * other)

    def __rmul__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(other * int.__index__(self))

    def __floordiv__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) // int.__index__(type(self)(other)))

    def __rfloordiv__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(type(self)(other)) // int.__index__(self))

    def __mod__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) % int.__index__(type(self)(other)))

    def __rmod__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(type(self)(other)) % int.__index__(self))

    def __and__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) & other)

    def __rand__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(other & int.__index__(self))

    def __or__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) | other)

    def __ror__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(other | int.__index__(self))

    def __xor__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(int.__index__(self) ^ other)

    def __rxor__(self, other: int, /) -> Self:
        if not isinstance(other, int):
            return NotImplemented
        return type(self)(other ^ int.__index__(self))

    # a << n and a >> n: the type of a (int << u8 is int's, so there is no __rlshift__)
    def __lshift__(self, other: int, /) -> Self:
        if other < 0:
            raise ValueError("negative shift count")
        return type(self)(0 if other >= self.bits else int.__index__(self) << other)

    def __rshift__(self, other: int, /) -> Self:
        if other < 0:
            raise ValueError("negative shift count")
        return type(self)(int.__index__(self) >> other)

    def __neg__(self) -> Self:
        return type(self)(-int.__index__(self))

    def __pos__(self) -> Self:
        return self

    def __invert__(self) -> Self:
        return type(self)(~int.__index__(self))

    def __int__(self) -> int:
        """int(x) as compiled code gives it: the value; with big integers off (int = "native",
        SNAKEHEAD_BIGINT=0 here), a u64 above 2**63 - 1 does not fit an int (3.3)."""
        v = int.__index__(self)
        if not _BIGINT and not self.signed and v >= 1 << 63:
            raise OverflowError("a u64 value above 2**63 - 1 does not fit in an int")
        return v

    def __abs__(self) -> int:
        """abs(x) as a plain int, as compiled code gives it (with big integers off, int's
        arithmetic wraps)."""
        v = int.__index__(self)
        if _BIGINT:
            return abs(v)
        if not self.signed and v >= 1 << 63:
            raise OverflowError("a u64 value above 2**63 - 1 does not fit in an int")
        return _wrap(abs(v), 64, True)


class i8(_FixedInt):
    bits = 8


class i16(_FixedInt):
    bits = 16


class i32(_FixedInt):
    bits = 32


class i64(_FixedInt):
    bits = 64


class u8(_FixedInt):
    bits = 8
    signed = False


class u16(_FixedInt):
    bits = 16
    signed = False


class u32(_FixedInt):
    bits = 32
    signed = False


class u64(_FixedInt):
    bits = 64
    signed = False


class f32(float):
    """A float stored in 32 bits: the value rounds to the nearest float32."""

    def __new__(cls, value: SupportsFloat = 0.0) -> f32:
        v = float(value)
        try:
            rounded = struct.unpack("<f", struct.pack("<f", v))[0]
        except OverflowError:
            raise OverflowError(f"{v} does not fit in f32") from None
        return super().__new__(cls, rounded)


class f64(float):
    """A float stored in 64 bits: Python's float."""


# -- containers with the types of their items ---------------------------------------------

def _name(t: object) -> str:
    """A type as Snakehead's errors name it."""
    if t is None or t is type(None):
        return "None"
    if t is Ellipsis:
        return "..."
    if isinstance(t, (types.UnionType,)) or get_origin(t) is Union:
        return " | ".join(_name(a) for a in get_args(t))
    if args := get_args(t):
        return f"{_name(get_origin(t))}[{', '.join(_name(a) for a in args)}]"
    return t.__name__ if isinstance(t, type) else str(t)


def _members(t: Any) -> tuple[Any, ...]:
    """The types of a union, or the one that t is."""
    return get_args(t) if isinstance(t, types.UnionType) or get_origin(t) is Union else (t,)


def _class(t: Any) -> Any:
    """The class of a type, as isinstance() takes it."""
    return type(None) if t is None else get_origin(t) or t


_CONTAINERS = (list, dict, set, frozenset, tuple, deque)


def _wrong(t: Any, x: object) -> TypeError:
    return TypeError(f"expected {_name(t)}, got {type(x).__name__}")


def _made(t: Any, x: Any) -> Any:
    """x as a value of the type t: a container a new one."""
    if t is Any or t is object:
        return x
    members = _members(t)
    if len(members) > 1:
        plain = [_class(m) for m in members]
        if type(x) in plain and not isinstance(x, _CONTAINERS):
            return x
        if isinstance(x, int) and int in plain:
            return int(x)
        if isinstance(x, int) and float in plain:
            return float(x)
        for m, c in zip(members, plain, strict=True):
            if isinstance(x, c):
                return _made(m, x)
        raise _wrong(t, x)
    c, args = _class(t), get_args(t)
    if c is float and isinstance(x, int):
        return float(x)
    if c is int and isinstance(x, bool):
        return int(x)
    if c not in _CONTAINERS or not args:
        if isinstance(x, c):
            return x
        raise _wrong(t, x)
    if c is dict:
        return {_made(args[0], k): _made(args[1], v) for k, v in dict(x).items()}
    if c is tuple and not (len(args) == 2 and args[1] is Ellipsis):
        if not isinstance(x, (tuple, list)):
            raise _wrong(t, x)
        if args == ((),):
            args = ()
        if len(x) != len(args):
            raise TypeError(f"expected {_name(t)}, got {len(x)} items")
        return tuple(_made(a, v) for a, v in zip(args, x, strict=True))
    return c(_made(args[0], v) for v in x)


@overload
def make[T](t: type[list[T]], x: Iterable[T] = ..., /, *, fixed_type: bool = ...) -> list[T]: ...
@overload
def make[K, V](t: type[dict[K, V]], x: Mapping[K, V] | Iterable[tuple[K, V]] = ..., /, *, fixed_type: bool = ...) -> dict[K, V]: ...
@overload
def make[T](t: type[set[T]], x: Iterable[T] = ..., /, *, fixed_type: bool = ...) -> set[T]: ...
@overload
def make[T](t: type[deque[T]], x: Iterable[T] = ..., /, maxlen: int | None = ..., *, fixed_type: bool = ...) -> deque[T]: ...
@overload
def make[T](t: TypeForm[T], /, *args: Any, **kwargs: Any) -> T: ...
def make(t: Any, /, *args: Any, fixed_type: bool = True, **kwargs: Any) -> Any:
    """A new container of the type `t` with the items of the value given, or an object of a generic class
    (`make(Box[float], 1)` is `Box[float](1)`)."""
    c, types_ = get_origin(t), get_args(t)
    if c is None:
        raise TypeError(f"make() takes a container's type or a generic class's with its types, not {_name(t)}")
    if c not in _CONTAINERS:
        return t(*args, **kwargs)
    if c is deque:
        return deque((_made(types_[0], v) for v in (args[0] if args else ())), *args[1:], **kwargs)
    if len(args) > 1 or kwargs:
        raise TypeError(f"make({_name(t)}, ...) takes one value, what it is to hold")
    return _made(t, args[0] if args else ())


def _is(t: Any, x: Any) -> bool:
    """Whether x is of the type t, by its items where it is a container; a bool is no int."""
    if t is Any or t is object:
        return True
    members = _members(t)
    if len(members) > 1:
        return any(_is(m, x) for m in members)
    c, args = _class(t), get_args(t)
    if c is Literal:
        return any(type(x) is type(a) and x == a for a in args)
    if not isinstance(x, c) or c is int and isinstance(x, bool):
        return False
    if c is dict and args:
        return all(_is(args[0], k) and _is(args[1], v) for k, v in x.items())
    if c is tuple and args and not (len(args) == 2 and args[1] is Ellipsis):
        return len(x) == (0 if args == ((),) else len(args)) and all(_is(a, v) for a, v in zip(args, x, strict=False))
    if c in _CONTAINERS and args:
        return all(_is(args[0], v) for v in x)
    if args:
        made = getattr(x, "__orig_class__", None)
        if made is None:
            raise TypeError(f"{type(x).__name__}(...) without its types: whether it is a {_name(t)} is not known here (write {_name(t)}(...))")
        return get_args(made) == args
    return True


def _asked(who: str, t: Any) -> None:
    c = get_origin(t)
    if c is None or len(_members(t)) > 1 or not (c in _CONTAINERS or isinstance(c, type) and getattr(c, "__parameters__", False)
                                                 and not getattr(c, "_is_protocol", False)):
        raise TypeError(f"{who}() takes a container's type with the types of its items, or a generic class's, not {_name(t)}: ask isinstance()")


def is_type[T](x: object, t: TypeForm[T]) -> TypeIs[T]:
    """Whether `x` is a container of the type `t` (`list[int]`, `dict[str, int]`, `Box[int]`). Here its items are looked at; compiled,
    the type that it has tells."""
    _asked("is_type", t)
    return _is(t, x)


@overload
def narrow[T](cls: type[T], value: object) -> T: ...
@overload
def narrow[T](cls: TypeForm[T], value: object) -> T: ...
def narrow(cls: Any, value: Any) -> Any:
    """`value` as a `cls`, or TypeError("expected cls, got type(value)") with the classes' names.
    `cls` is one class `isinstance` takes, or a container's type as is_type() takes it (specification 3.4)."""
    if get_origin(cls) is not None:
        _asked("narrow", cls)
        if _is(cls, value):
            return value
        raise _wrong(cls, value)
    if isinstance(value, cls):
        return value
    raise TypeError(f"expected {cls.__name__}, got {type(value).__name__}")
