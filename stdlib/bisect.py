# SPDX-License-Identifier: MIT AND PSF-2.0
"""bisect: bisection on sorted lists, CPython 3.14's algorithm.

The values are compared with < only, as CPython's bisect compares them: the types snakehead.Ordered
admits (those sorted() orders). Not yet (COMPILER.md, Not yet): key= (the value searched for is
of the key's type, not the elements': generic overloads), and sequences other than lists.

Adapted from CPython 3.14's Lib/bisect.py (the loops, their order and message) and
Modules/_bisectmodule.c (hi == -1 standing for "not given", converted to C by Dmitry Vasiliev).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: type annotations; no key=; lists only; hi of None or -1.
"""

from snakehead import Ordered

__all__ = ["bisect", "bisect_left", "bisect_right", "insort", "insort_left", "insort_right"]


def bisect_right[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> int:
    """The index where to insert x in the sorted list a, after the items equal to x."""
    if lo < 0:
        raise ValueError("lo must be non-negative")
    end = len(a) if hi is None or hi == -1 else hi
    while lo < end:
        mid = (lo + end) // 2
        if x < a[mid]:
            end = mid
        else:
            lo = mid + 1
    return lo


def bisect_left[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> int:
    """The index where to insert x in the sorted list a, before the items equal to x."""
    if lo < 0:
        raise ValueError("lo must be non-negative")
    end = len(a) if hi is None or hi == -1 else hi
    while lo < end:
        mid = (lo + end) // 2
        if a[mid] < x:
            lo = mid + 1
        else:
            end = mid
    return lo


def insort_right[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> None:
    """Insert x in the sorted list a, after the items equal to x."""
    a.insert(bisect_right(a, x, lo, hi), x)


def insort_left[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> None:
    """Insert x in the sorted list a, before the items equal to x."""
    a.insert(bisect_left(a, x, lo, hi), x)


def bisect[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> int:
    """bisect_right."""
    return bisect_right(a, x, lo, hi)


def insort[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> None:
    """insort_right."""
    insort_right(a, x, lo, hi)
