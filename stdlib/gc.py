# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""gc: a collection asked for, and the automatic ones held off.

Snakehead frees every object by its collector, CPython most by their reference counts. So collect() has
no number of unreachable objects to give (the compiler refuses a use of its result), and after disable()
all that the program lets go of stays, cycle or not, until enable() or a collect() (the compiler warns).
freeze() collects first, and get_freeze_count() counts the collector's objects, not CPython's. Not here: get_count, the thresholds, get_objects and the rest, which say how CPython's
own collector works.
"""
from __future__ import annotations

from snakehead import cpp

__all__ = ["collect", "disable", "enable", "freeze", "get_freeze_count", "isenabled", "unfreeze"]


@cpp("snakehead::heap::collect", allocates=None, waits=True)
def _collect() -> None: ...


@cpp("snakehead::heap::hold", raises=False, allocates=None)
def _hold(held: bool, /) -> None: ...


@cpp("snakehead::heap::held", raises=False, allocates=None)
def _held() -> bool: ...


@cpp("snakehead::heap::freeze", allocates=None, waits=True)
def _freeze() -> None: ...


@cpp("snakehead::heap::unfreeze", raises=False, allocates=None)
def _unfreeze() -> None: ...


@cpp("snakehead::heap::frozen", raises=False, allocates=None)
def _frozen() -> int: ...


def enable() -> None:
    """Automatic collections go on."""
    _hold(False)


def disable() -> None:
    """No automatic collection is made, in any thread of the program, until enable()."""
    _hold(True)


def isenabled() -> bool:
    """Whether automatic collections are made."""
    return not _held()


def collect(generation: int = 2) -> None:
    """A whole collection, whichever generation is named: the collector has none."""
    if generation < 0 or generation > 2:
        raise ValueError("invalid generation")
    _collect()


def freeze() -> None:
    """What is alive now stays until unfreeze(): with the mini collector no collection looks at it again,
    but for what the program changes of it (docs/design/freeze.md)."""
    _freeze()


def unfreeze() -> None:
    """What freeze() kept is collected as all else again."""
    _unfreeze()


def get_freeze_count() -> int:
    """How many objects are frozen."""
    return _frozen()
