# SPDX-License-Identifier: MIT
"""The Snakehead support package. Under CPython its modules are ordinary Python; Snakehead gives them
their compiled meaning. Nothing is meant to be imported from the package itself:

- `snakehead.types`: the fixed-width types, `Ordered`, `narrow`.
- `snakehead.pragma`: marks for the compiler, `noalloc` and `noraise` for programs, `cpp` and others for the
  stubs of host APIs.
- `snakehead.runtime`: what a running program asks of the runtime.
- `snakehead.reflect` (specification 3.6): fields by name, typed.
- `snakehead.log`: records with fields, for a program's log.
- `snakehead.futures`: the jobs of `concurrent.futures`, by the package's own name.
- "snakehead.ffi", C functions of a library: a static subset of cffi's API mode; under CPython, the real
  cffi (COMPILER.md, "snakehead.ffi"). There is no module of this package for it.

The names below were the package's own in 0.2 and are kept in 0.3 as the same objects: import them from
their modules (SPEC.md 3.3). `wrap_i32(x)`, `wrap_u8(x)`... have no new place: `i32(x)` wraps the same way.

A host's own types, its exception classes included, come from that host's stub (`from host
import Name`), not from this package.
"""
from __future__ import annotations

from typing import TYPE_CHECKING

from snakehead.pragma import (
    allocates as allocates,
    cpp as cpp,
    noalloc as noalloc,
    noraise as noraise,
    not_overridable as not_overridable,
    reenters as reenters,
    virtual as virtual,
)
from snakehead.types import (
    Ordered as Ordered,
    f32 as f32,
    f64 as f64,
    i8 as i8,
    i16 as i16,
    i32 as i32,
    i64 as i64,
    narrow as narrow,
    u8 as u8,
    u16 as u16,
    u32 as u32,
    u64 as u64,
)
from snakehead.types import _wrap

if TYPE_CHECKING:
    from snakehead.runtime import (
        HeapInfo as HeapInfo,
        collect_for as collect_for,
        heap_info as heap_info,
        third_party_notices as third_party_notices,
    )

__all__: list[str] = []


def __getattr__(name: str) -> object:
    """The runtime's names, whose module is loaded where a program first asks for one."""
    if name in ("HeapInfo", "collect_for", "heap_info", "third_party_notices"):
        from snakehead import runtime
        return getattr(runtime, name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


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
