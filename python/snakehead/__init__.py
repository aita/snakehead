"""The Snakehead support package: what user programs and host API stubs import.

Under CPython these are ordinary Python; snakehead gives them their compiled meaning.

- Decorators of host API stubs (`snakehead stubgen` writes them): `cpp`, `reenters`,
  `virtual`. They return what they decorate.
- `realtime`: a claim the compiler checks (specification 4.3, 7.2): the function does not
  allocate, raise a user exception or call a host function that can re-enter script
  code. A no-op here.
- Fixed-width storage types (specification 3.3): `i8` ... `u64`, `f32`, `f64`.
  Arithmetic is done in Python's `int` and `float` (compiled: int64 and double),
  so the result of `a + b` is a plain `int`; storing it as a fixed-width value is
  explicit, `i32(a + b)`, and checks the range (an `OverflowError`, which compiled
  code reports as a fault) or, for `f32`, rounds to the nearest float32.
- Wrap-around only where asked for: `wrap_i32(x)`, `wrap_u8(x)` ..., defined
  identically in compiled code.
- `Ordered`: the bound of a type parameter whose values are compared (`def f[T: Ordered]`),
  as the standard modules heapq and bisect take them. snakehead admits the types `sorted()` orders:
  int, float, str, bool, fixed-width numbers and tuples of int, float, str and bool.
- Reflection (specification 3.6): the submodule `snakehead.reflect` (`from snakehead import
  reflect`), fields by name, typed.
- The tasks' exceptions (specification 9.4 C6): `TaskFailed`, what a waiter gets when the
  task it waits on faulted (decision D6; under CPython the original exception is its
  cause), and `TaskCancelled`, what a cancelled task and its waiters get.
"""
from __future__ import annotations

import struct
from typing import Callable, Protocol, Self, SupportsFloat, SupportsIndex, TypeVar

__all__ = [
    "allocates", "cpp", "not_overridable", "reenters", "virtual", "realtime",
    "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64",
    "wrap_i8", "wrap_i16", "wrap_i32", "wrap_i64", "wrap_u8", "wrap_u16", "wrap_u32", "wrap_u64",
    "TaskFailed", "TaskCancelled", "Ordered",
]

T = TypeVar("T")


# -- decorators -------------------------------------------------------------------------

def cpp(name: str) -> Callable[[T], T]:
    """@cpp("host::emit"): the C++ name of a host function or class (in stubs)."""

    def mark(obj: T) -> T:
        return obj

    return mark


def reenters(f: T) -> T:
    """A host function that can call back into script code (in stubs)."""
    return f


def allocates(f: T) -> T:
    """A host function that allocates on the script heap: not realtime (in stubs)."""
    return f


def virtual(f: T) -> T:
    """A host class's function that script subclasses may override (in stubs)."""
    return f


def not_overridable(reason: str) -> Callable[[T], T]:
    """@not_overridable("why"): a host class's method script subclasses may not override (in
    stubs); the compiler's error says why."""

    def mark(obj: T) -> T:
        return obj

    return mark


def realtime(f: T) -> T:
    """The function claims to be realtime: snakehead build fails when it is not."""
    return f


# -- type parameters ----------------------------------------------------------------------

class Ordered(Protocol):
    """A type whose values compare with < <= > >= (`def smallest[T: Ordered](xs: list[T]) -> T`)."""

    def __lt__(self, other: Self, /) -> bool: ...
    def __le__(self, other: Self, /) -> bool: ...
    def __gt__(self, other: Self, /) -> bool: ...
    def __ge__(self, other: Self, /) -> bool: ...


# -- tasks --------------------------------------------------------------------------------

class TaskFailed(Exception):
    """What a waiter gets at its suspension when the task it waits on faulted."""


class TaskCancelled(Exception):
    """What a cancelled task gets where it waits, and what its waiters get."""


# -- fixed-width storage types ------------------------------------------------------------

class _FixedInt(int):
    bits = 64
    signed = True

    def __new__(cls, value: SupportsIndex = 0) -> _FixedInt:
        v = int(value.__index__())
        lo = -(1 << (cls.bits - 1)) if cls.signed else 0
        hi = (1 << (cls.bits - 1)) - 1 if cls.signed else (1 << cls.bits) - 1
        if not lo <= v <= hi:
            raise OverflowError(f"{v} does not fit in {cls.__name__}")
        return super().__new__(cls, v)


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


# -- wrap-around ----------------------------------------------------------------------------

def _wrap(x: int, bits: int, signed: bool) -> int:
    v = x & ((1 << bits) - 1)
    if signed and v >= 1 << (bits - 1):
        v -= 1 << bits
    return v


def wrap_i8(x: int) -> i8:
    return i8(_wrap(x, 8, True))


def wrap_i16(x: int) -> i16:
    return i16(_wrap(x, 16, True))


def wrap_i32(x: int) -> i32:
    return i32(_wrap(x, 32, True))


def wrap_i64(x: int) -> i64:
    return i64(_wrap(x, 64, True))


def wrap_u8(x: int) -> u8:
    return u8(_wrap(x, 8, False))


def wrap_u16(x: int) -> u16:
    return u16(_wrap(x, 16, False))


def wrap_u32(x: int) -> u32:
    return u32(_wrap(x, 32, False))


def wrap_u64(x: int) -> u64:
    return u64(_wrap(x, 64, False))
