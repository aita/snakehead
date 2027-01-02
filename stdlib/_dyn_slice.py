# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The built-in slice of dynamic code: a module that names it imports it from here (Syntax.Implicit_import), and
o[a:b] of an object whose class has a __getitem__, __setitem__ or __delitem__ makes one (Check.slice_maker). Its
bounds are any values. A built-in sequence indexed by one asks it (_snk_get, _snk_set and _snk_del).
"""

_none_given = object()


class slice:
    __slots__ = ("start", "stop", "step")

    def __init__(self, first=_none_given, second=_none_given, step=None, /, *more):
        if more:
            raise TypeError(f"slice expected at most 3 arguments, got {3 + len(more)}")
        if first is _none_given:
            raise TypeError("slice expected at least 1 argument, got 0")
        if second is _none_given:
            self.start = None
            self.stop = first
        else:
            self.start = first
            self.stop = second
        self.step = step

    def __repr__(self):
        return f"slice({self.start!r}, {self.stop!r}, {self.step!r})"

    def __eq__(self, other):
        if not isinstance(other, slice):
            return NotImplemented
        return (self.start, self.stop, self.step) == (other.start, other.stop, other.step)

    def __hash__(self):
        return hash((self.start, self.stop, self.step))

    def indices(self, length, /):
        # CPython's PySlice_GetLongIndices, by the slice of a range
        if length < 0:
            raise ValueError("length should not be negative")
        step = 1 if self.step is None else _index(self.step)
        if step == 0:
            raise ValueError("slice step cannot be zero")
        lower = -1 if step < 0 else 0
        upper = length - 1 if step < 0 else length
        start = _bound(self.start, length, lower, upper, upper if step < 0 else lower)
        stop = _bound(self.stop, length, lower, upper, lower if step < 0 else upper)
        return start, stop, step

    def _snk_get(self, of, /):
        return of[self.start:self.stop:self.step]

    def _snk_set(self, of, values, /):
        of[self.start:self.stop:self.step] = values

    def _snk_del(self, of, /):
        del of[self.start:self.stop:self.step]


def _index(x):
    if isinstance(x, int):
        return x
    if hasattr(x, "__index__"):
        return x.__index__()
    raise TypeError("slice indices must be integers or None or have an __index__ method")


def _bound(x, length, lower, upper, default):
    if x is None:
        return default
    at = _index(x)
    if at < 0:
        return max(at + length, lower)
    return min(at, upper)
