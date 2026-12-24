# SPDX-License-Identifier: MIT
"""The Snakehead support package: what user programs and host API stubs import.

Under CPython these are ordinary Python; Snakehead gives them their compiled meaning.

- Decorators of host API stubs (`snakehead stubgen` writes them): `cpp`, `reenters`,
  `virtual`. They return what they decorate.
- `noalloc` and `noraise`: claims the compiler checks (specification 4.5). `@noalloc`: on
  every path that does not raise, the function allocates nothing on the script heap (and
  calls no host function that can re-enter script code). `@noraise`: no exception leaves
  the function (`RecursionError` aside). No-ops here.
- `snakehead.types`: the fixed-width types `i8` ... `u64`, `f32`, `f64` and `Ordered`, the bound of a type
  parameter whose values are compared. This package gives the same names too.
- `wrap_i32(x)`, `wrap_u8(x)` ...: the same as `i32(x)`, `u8(x)` (kept from before the
  integer types wrapped).
- `third_party_notices()`: the third-party notices a program carries, for a credits screen.
  Compiled, the text of the THIRD-PARTY-NOTICES.txt that snakehead build writes beside the
  program (the runtime's and the standard modules' notices, then what the program's hosts
  added); here, under CPython, the Snakehead part alone (the copy
  beside this file).
- `narrow(T, x)` (specification 3.4): `x` as a `T`, or `TypeError("expected T, got U")` where
  it is not one (`isinstance`), the same compiled. The checked form of `typing.cast`, which
  Snakehead accepts only where the value is a `T` already.
- Reflection (specification 3.6): the submodule `snakehead.reflect` (`from snakehead import
  reflect`), fields by name, typed.
- C functions of a library ("snakehead.ffi"): a static subset of cffi's API mode; under
  CPython, the real cffi (COMPILER.md, "snakehead.ffi"). There is no module of this package for it.

A host's own types, its exception classes included, come from that host's stub (`from host
import Name`), not from this package.
"""
from __future__ import annotations

from pathlib import Path
from typing import Callable, TypeVar

from snakehead.types import Ordered, _wrap, f32, f64, i8, i16, i32, i64, u8, u16, u32, u64

__all__ = [
    "allocates", "cpp", "not_overridable", "reenters", "virtual", "noalloc", "noraise",
    "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64",
    "wrap_i8", "wrap_i16", "wrap_i32", "wrap_i64", "wrap_u8", "wrap_u16", "wrap_u32", "wrap_u64",
    "Ordered", "third_party_notices", "narrow",
]

T = TypeVar("T")


# -- decorators -------------------------------------------------------------------------

def cpp(name: str, *, raises: bool = True, pure: bool = False, keeps: bool = False,
        allocates: str | None = None) -> Callable[[T], T]:
    """@cpp("host::emit"): the C++ name of a host function or class (in stubs). In a standard
    module (snakehead/stdlib), a function whose body is the runtime's C++: `raises` says whether
    it may raise, `pure` that its result depends on its arguments alone, `keeps` that the runtime
    keeps its arguments after the call, `allocates` what it allocates (None: nothing)."""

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


# -- narrowing ----------------------------------------------------------------------------

def narrow(cls: type[T], value: object) -> T:
    """`value` as a `cls`, or TypeError("expected cls, got type(value)") with the classes' names.
    `cls` is one class `isinstance` takes (specification 3.4)."""
    if isinstance(value, cls):
        return value
    raise TypeError(f"expected {cls.__name__}, got {type(value).__name__}")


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
