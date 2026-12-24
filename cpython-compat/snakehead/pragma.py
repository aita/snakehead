# SPDX-License-Identifier: MIT
"""snakehead.pragma: the pragmas, marks that tell the compiler something about a function or a class. Under
CPython each gives back what it marks.

For programs:

- `noalloc` and `noraise`: claims the compiler checks (specification 4.5). `@noalloc`: on
  every path that does not raise, the function allocates nothing on the script heap (and
  calls no host function that can re-enter script code). `@noraise`: no exception leaves
  the function (`RecursionError` aside). No-ops here.

For host API stubs (`snakehead stubgen` writes them) and the standard modules:

- `cpp`, `reenters`, `allocates`, `virtual`, `not_overridable`.
"""
from __future__ import annotations

from typing import Callable, TypeVar

__all__ = ["allocates", "cpp", "noalloc", "noraise", "not_overridable", "reenters", "virtual"]

T = TypeVar("T")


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
