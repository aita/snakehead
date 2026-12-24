# SPDX-License-Identifier: MIT
"""The built-in slice, of typed code: a module that names it imports it from here (Syntax.Implicit_import), and
o[a:b] of a class whose __getitem__, __setitem__ or __delitem__ takes one makes it. Its bounds are ints or None."""
from __future__ import annotations

from typing import Any


class slice:
    __slots__ = ("_start", "_stop", "_step")

    def __init__(self, a: int | None, *rest: int | None) -> None:
        if len(rest) > 2:
            raise TypeError(f"slice expected at most 3 arguments, got {len(rest) + 1}")
        self._start: int | None = a if rest else None
        self._stop: int | None = rest[0] if rest else a
        self._step: int | None = rest[1] if len(rest) == 2 else None

    # (typeshed's Any: None where the bound was left out)
    @property
    def start(self) -> int | Any:
        return self._start

    @property
    def stop(self) -> int | Any:
        return self._stop

    @property
    def step(self) -> int | Any:
        return self._step

    def __repr__(self) -> str:
        return f"slice({self._start}, {self._stop}, {self._step})"

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, slice):
            return NotImplemented
        return self._start == other._start and self._stop == other._stop and self._step == other._step

    def indices(self, length: int, /) -> tuple[int, int, int]:
        # CPython's PySlice_GetLongIndices
        step = 1 if self._step is None else self._step
        if length < 0:
            raise ValueError("length should not be negative")
        if step == 0:
            raise ValueError("slice step cannot be zero")
        lower = -1 if step < 0 else 0
        upper = length - 1 if step < 0 else length
        start = self._start
        if start is None:
            first = upper if step < 0 else lower
        elif start < 0:
            first = max(start + length, lower)
        else:
            first = min(start, upper)
        stop = self._stop
        if stop is None:
            last = lower if step < 0 else upper
        elif stop < 0:
            last = max(stop + length, lower)
        else:
            last = min(stop, upper)
        return first, last, step

    def _snk_bounds(self, length: int) -> tuple[int, int, int]:
        """indices() as bounds that a slice written out takes: the place before the first is -length - 1."""
        first, last, step = self.indices(length)
        return first if first >= 0 else -length - 1, last if last >= 0 else -length - 1, step
