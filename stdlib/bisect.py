# SPDX-License-Identifier: MIT AND PSF-2.0
"""bisect: bisection on sorted lists, CPython 3.14's algorithm.

The values are compared with < only, as CPython's bisect compares them: the types snakehead.Ordered
admits (those sorted() orders), and objects whose class defines __lt__, for which the compiler calls the
functions at the end, `less` being `lambda a, b: a < b` (Check.objects_function). Not yet (COMPILER.md, Not yet): key= (the value searched for is
of the key's type, not the elements': generic overloads), and sequences other than lists.

Adapted from CPython 3.14's Lib/bisect.py (the loops, their order and message) and
Modules/_bisectmodule.c (hi == -1 standing for "not given", converted to C by Dmitry Vasiliev), and
the functions' docstrings, from Modules/_bisectmodule.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: type annotations; no key=; lists only; hi of None or -1.
"""

from collections.abc import Callable

from snakehead.types import Ordered

__all__ = ["bisect", "bisect_left", "bisect_right", "insort", "insort_left", "insort_right"]


def bisect_right[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> int:
    """Return the index where to insert item x in list a, assuming a is sorted.

    The return value i is such that all e in a[:i] have e <= x, and all e in
    a[i:] have e > x.  So if x already appears in the list, a.insert(i, x) will
    insert just after the rightmost x already there.

    Optional args lo (default 0) and hi (default len(a)) bound the
    slice of a to be searched.

    A custom key function can be supplied to customize the sort order.

    Snakehead: no key function yet, and a is a list (see the module docstring).
    """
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
    """Return the index where to insert item x in list a, assuming a is sorted.

    The return value i is such that all e in a[:i] have e < x, and all e in
    a[i:] have e >= x.  So if x already appears in the list, a.insert(i, x) will
    insert just before the leftmost x already there.

    Optional args lo (default 0) and hi (default len(a)) bound the
    slice of a to be searched.

    A custom key function can be supplied to customize the sort order.

    Snakehead: no key function yet, and a is a list (see the module docstring).
    """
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
    """Insert item x in list a, and keep it sorted assuming a is sorted.

    If x is already in a, insert it to the right of the rightmost x.

    Optional args lo (default 0) and hi (default len(a)) bound the
    slice of a to be searched.

    A custom key function can be supplied to customize the sort order.

    Snakehead: no key function yet, and a is a list (see the module docstring).
    """
    a.insert(bisect_right(a, x, lo, hi), x)


def insort_left[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> None:
    """Insert item x in list a, and keep it sorted assuming a is sorted.

    If x is already in a, insert it to the left of the leftmost x.

    Optional args lo (default 0) and hi (default len(a)) bound the
    slice of a to be searched.

    A custom key function can be supplied to customize the sort order.

    Snakehead: no key function yet, and a is a list (see the module docstring).
    """
    a.insert(bisect_left(a, x, lo, hi), x)


def bisect[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> int:
    """Return the index where to insert item x in list a, assuming a is sorted.

    The return value i is such that all e in a[:i] have e <= x, and all e in
    a[i:] have e > x.  So if x already appears in the list, a.insert(i, x) will
    insert just after the rightmost x already there.

    Optional args lo (default 0) and hi (default len(a)) bound the
    slice of a to be searched.

    A custom key function can be supplied to customize the sort order.

    Snakehead: no key function yet, and a is a list (see the module docstring).
    """
    return bisect_right(a, x, lo, hi)


def insort[T: Ordered](a: list[T], x: T, lo: int = 0, hi: int | None = None) -> None:
    """Insert item x in list a, and keep it sorted assuming a is sorted.

    If x is already in a, insert it to the right of the rightmost x.

    Optional args lo (default 0) and hi (default len(a)) bound the
    slice of a to be searched.

    A custom key function can be supplied to customize the sort order.

    Snakehead: no key function yet, and a is a list (see the module docstring).
    """
    insort_right(a, x, lo, hi)


def _bisect_right_objects[T](a: list[T], x: T, lo: int = 0, hi: int | None = None, *, less: Callable[[T, T], bool]) -> int:
    if lo < 0:
        raise ValueError("lo must be non-negative")
    end = len(a) if hi is None or hi == -1 else hi
    while lo < end:
        mid = (lo + end) // 2
        if less(x, a[mid]):
            end = mid
        else:
            lo = mid + 1
    return lo


def _bisect_left_objects[T](a: list[T], x: T, lo: int = 0, hi: int | None = None, *, less: Callable[[T, T], bool]) -> int:
    if lo < 0:
        raise ValueError("lo must be non-negative")
    end = len(a) if hi is None or hi == -1 else hi
    while lo < end:
        mid = (lo + end) // 2
        if less(a[mid], x):
            lo = mid + 1
        else:
            end = mid
    return lo


def _insort_right_objects[T](a: list[T], x: T, lo: int = 0, hi: int | None = None, *, less: Callable[[T, T], bool]) -> None:
    a.insert(_bisect_right_objects(a, x, lo, hi, less=less), x)


def _insort_left_objects[T](a: list[T], x: T, lo: int = 0, hi: int | None = None, *, less: Callable[[T, T], bool]) -> None:
    a.insert(_bisect_left_objects(a, x, lo, hi, less=less), x)
