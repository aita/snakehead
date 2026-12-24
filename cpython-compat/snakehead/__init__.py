# SPDX-License-Identifier: MIT
"""The Snakehead support package: what user programs and host API stubs import.

Under CPython these are ordinary Python; Snakehead gives them their compiled meaning.

- Decorators of host API stubs (`snakehead stubgen` writes them): `cpp`, `reenters`,
  `virtual`. They return what they decorate.
- `noalloc` and `noraise`: claims the compiler checks (specification 4.5). `@noalloc`: on
  every path that does not raise, the function allocates nothing on the script heap (and
  calls no host function that can re-enter script code). `@noraise`: no exception leaves
  the function (`RecursionError` aside). No-ops here.
- Fixed-width types (specification 3.3): `i8` ... `u64`, `f32`, `f64`.
  The integer types wrap modulo their width, as C's unsigned arithmetic does, and never
  raise OverflowError: `u64(-1)` is 2**64 - 1, and `+ - * // % & | ^`,
  unary `- + ~` and `<< >>` of one keep its type (`bb << 8` of a u64 is a u64). The other
  operand is the same type or an int, on either side; a shift's count is an int, and
  `int << u8` is an int. `/` and `**` give what the int gives, a float operand a float.
  Compiled code does the same in machine integers. `f32` rounds to the nearest float32;
  arithmetic on it gives a plain `float`, so storing one is explicit, `f32(a + b)`.
- `wrap_i32(x)`, `wrap_u8(x)` ...: the same as `i32(x)`, `u8(x)` (kept from before the
  integer types wrapped).
- `Ordered`: the bound of a type parameter whose values are compared (`def f[T: Ordered]`),
  as the standard modules heapq and bisect take them. Snakehead admits the types `sorted()` orders:
  int, float, str, bool, fixed-width numbers and tuples of int, float, str and bool.
- `third_party_notices()`: the third-party notices a program carries, for a credits screen.
  Compiled, the text of the THIRD-PARTY-NOTICES.txt that snakehead build writes beside the
  program (the runtime's and the standard modules' notices, then what the program's hosts
  added); here, under CPython, the Snakehead part alone (the copy
  beside this file).
- `narrow(T, x)` (specification 3.4): `x` as a `T`, or `TypeError("expected T, got U")` where
  it is not one (`isinstance`), the same compiled. The checked form of `typing.cast`, which
  Snakehead accepts only where the value is a `T` already.
- `heap_info()` and `collect_for(us)`: the heap's figures and its collector's pauses, and the collector's work
  for what is left of a frame. Under a host that drives the program, `collect_for` does nothing and returns
  False (the host calls `snakehead_collect_within`).
- Reflection (specification 3.6): the submodule `snakehead.reflect` (`from snakehead import
  reflect`), fields by name, typed.
- C functions of a library ("snakehead.ffi"): a static subset of cffi's API mode; under
  CPython, the real cffi (COMPILER.md, "snakehead.ffi"). There is no module of this package for it.

A host's own types, its exception classes included, come from that host's stub (`from host
import Name`), not from this package.
"""
from __future__ import annotations

import gc
import os
import struct
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Protocol, Self, SupportsFloat, SupportsIndex, TypeVar

__all__ = [
    "allocates", "cpp", "not_overridable", "reenters", "virtual", "noalloc", "noraise",
    "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64",
    "wrap_i8", "wrap_i16", "wrap_i32", "wrap_i64", "wrap_u8", "wrap_u16", "wrap_u32", "wrap_u64",
    "Ordered", "third_party_notices", "narrow", "HeapInfo", "heap_info", "collect_for",
]

T = TypeVar("T")


# -- decorators -------------------------------------------------------------------------

def cpp(name: str, *, raises: bool = True, pure: bool = False, keeps: bool = False,
        waits: bool = False, allocates: str | None = None) -> Callable[[T], T]:
    """@cpp("host::emit"): the C++ name of a host function or class (in stubs). In a standard
    module (snakehead/stdlib), a function whose body is the runtime's C++: `raises` says whether
    it may raise, `pure` that its result depends on its arguments alone, `keeps` that the runtime
    keeps its arguments after the call, `waits` that it may wait while other threads run (what the
    caller holds is then kept in a frame), `allocates` what it allocates (None: nothing)."""

    def mark(obj: T) -> T:
        return obj

    return mark


def reenters(f: T) -> T:
    """A host function that can call back into script code (in stubs)."""
    return f


def allocates(f: T) -> T:
    """A host function that allocates on the script heap: not @noalloc (in stubs)."""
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


def noalloc(f: T) -> T:
    """The function claims to allocate nothing on the script heap on the paths that do not raise:
    snakehead build fails when it may (specification 4.5)."""
    return f


def noraise(f: T) -> T:
    """The function claims that no exception leaves it (RecursionError aside): snakehead build
    fails when one may (specification 4.5)."""
    return f


def third_party_notices() -> str:
    """The third-party notices of Snakehead's runtime and standard modules (licenses/notices.toml).

    A compiled program returns its whole THIRD-PARTY-NOTICES.txt, with what its hosts added."""
    return (Path(__file__).with_name("THIRD-PARTY-NOTICES.txt")).read_text(encoding="utf-8")


# -- the collector ------------------------------------------------------------------------

@dataclass(frozen=True)
class HeapInfo:
    """What `heap_info()` gives. A pause is one uninterrupted piece of the collector's work.

    Under CPython, which does not say how many bytes its objects take, the byte figures are 0, and so is what threads share."""

    live_bytes: int
    used_bytes: int
    collections: int
    shared_bytes: int
    shared_collections: int
    last_pause_us: float
    longest_pause_us: float


class _Pauses:
    """The length of CPython's collections, from the first import of this package on."""

    def __init__(self) -> None:
        self.began = 0
        self.last = 0.0
        self.longest = 0.0

    def __call__(self, phase: str, info: dict[str, int]) -> None:
        if phase == "start":
            self.began = time.perf_counter_ns()
        else:
            self.last = (time.perf_counter_ns() - self.began) / 1000
            self.longest = max(self.longest, self.last)


_pauses = _Pauses()
gc.callbacks.append(_pauses)


def heap_info() -> HeapInfo:
    """The figures of the calling thread's heap and its collector now."""
    return HeapInfo(0, 0, sum(g["collections"] for g in gc.get_stats()), 0, 0, _pauses.last, _pauses.longest)


def collect_for(us: int) -> bool:
    """Under a host that drives the program this does nothing and returns False: the host calls
    snakehead_collect_within() between frames. In a stand-alone program: the collector's work for about
    `us` microseconds at most; True when nothing was left to do as it ended. With several
    threads it may take longer: a stop of them all waits until each comes to a safe point. Under CPython: nothing,
    True."""
    return True


# -- narrowing ----------------------------------------------------------------------------

def narrow(cls: type[T], value: object) -> T:
    """`value` as a `cls`, or TypeError("expected cls, got type(value)") with the classes' names.
    `cls` is one class `isinstance` takes (specification 3.4)."""
    if isinstance(value, cls):
        return value
    raise TypeError(f"expected {cls.__name__}, got {type(value).__name__}")


# -- type parameters ----------------------------------------------------------------------

class Ordered(Protocol):
    """A type whose values compare with < <= > >= (`def smallest[T: Ordered](xs: list[T]) -> T`)."""

    def __lt__(self, other: Self, /) -> bool: ...
    def __le__(self, other: Self, /) -> bool: ...
    def __gt__(self, other: Self, /) -> bool: ...
    def __ge__(self, other: Self, /) -> bool: ...


# -- fixed-width types ------------------------------------------------------------------

# Whether compiled code's int is Python's of any size (the default) or 64 bits that wrap
# (snakehead build --no-bigint): SNAKEHEAD_BIGINT=0 in the environment says the latter.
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
        """int(x) as compiled code gives it: the value; with big integers off (--no-bigint,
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


# -- wrap-around ----------------------------------------------------------------------------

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
