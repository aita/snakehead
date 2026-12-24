# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""The heap and its collector, as a program sees them: `from snakehead.runtime import heap_info, collect_for`
(the compiler reads that import as one of this module; cpython-compat has the CPython side)."""
from __future__ import annotations

from dataclasses import dataclass

from snakehead.pragma import cpp

__all__ = ["HeapInfo", "collect_for", "heap_info"]


@dataclass(frozen=True)
class HeapInfo:
    """The calling thread's heap. A pause is one uninterrupted piece of the collector's work (a step,
    a stop of all threads), not a whole collection."""

    live_bytes: int  # after the last collection
    used_bytes: int  # with what was allocated since
    collections: int
    shared_bytes: int  # several threads: their shared heap (what this one shared is in live_bytes too)
    shared_collections: int
    last_pause_us: float
    longest_pause_us: float  # since the thread began


@cpp("snakehead::heap::live_bytes", raises=False, allocates=None)
def _live_bytes() -> int: ...


@cpp("snakehead::heap::used_bytes", raises=False, allocates=None)
def _used_bytes() -> int: ...


@cpp("snakehead::heap::collections", raises=False, allocates=None)
def _collections() -> int: ...


@cpp("snakehead::heap::shared_bytes", raises=False, allocates=None)
def _shared_bytes() -> int: ...


@cpp("snakehead::heap::shared_collections", raises=False, allocates=None)
def _shared_collections() -> int: ...


@cpp("snakehead::heap::last_pause", raises=False, allocates=None)
def _last_pause() -> float: ...


@cpp("snakehead::heap::longest_pause", raises=False, allocates=None)
def _longest_pause() -> float: ...


def heap_info() -> HeapInfo:
    """The figures of the calling thread's heap and its collector now."""
    return HeapInfo(_live_bytes(), _used_bytes(), _collections(), _shared_bytes(), _shared_collections(),
                    _last_pause(), _longest_pause())


@cpp("snakehead::collect_for", allocates=None, waits=True)
def collect_for(us: int) -> bool:
    """Under a host that drives the program this does nothing and returns False: the host calls
    snakehead_collect_within() between frames. In a stand-alone program: the collector's work for about
    `us` microseconds at most; True when nothing was left to do as it ended. With
    several threads it may take longer: a stop of them all waits until each comes to a safe point."""
    ...
