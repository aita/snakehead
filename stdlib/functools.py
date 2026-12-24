# SPDX-License-Identifier: MIT AND PSF-2.0
"""functools: reduce.

Not yet (COMPILER.md, Not yet): partial (its type is the function's minus the arguments given:
ParamSpec) and cmp_to_key (sort keys that are objects with __lt__). reduce() with an initial value of another
type than the elements needs generic overloads: here the function takes two elements.
cache and lru_cache (Syntax.Memo), @wraps(f) on a nested function (Syntax.Decorate) and
@total_ordering on a class of a module's top (Semantic.Total_ordering) are the
compiler's own; CacheInfo is what cache_info() gives (CPython's functools._CacheInfo).

reduce() is adapted from CPython 3.14's Lib/functools.py (its docstring from
Modules/_functoolsmodule.c) (written by Nick Coghlan, Raymond
Hettinger and Łukasz Langa; Copyright (C) 2006 Python Software Foundation). Copyright (c) 2001
Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the
rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type
annotations; the first element taken with a helper instead of next() and StopIteration, and the
arity counted instead of a `None` sentinel.
"""

from collections.abc import Callable, Iterable
from typing import NamedTuple

__all__ = ["reduce", "CacheInfo"]


class CacheInfo(NamedTuple):
    hits: int
    misses: int
    maxsize: int | None
    currsize: int


def reduce[T](function: Callable[[T, T], T], iterable: Iterable[T], /, *args: T) -> T:
    """Apply a function of two arguments cumulatively to the items of an iterable, from left to right.

    This effectively reduces the iterable to a single value.  If initial is present,
    it is placed before the items of the iterable in the calculation, and serves as
    a default when the iterable is empty.

    For example, reduce(lambda x, y: x+y, [1, 2, 3, 4, 5])
    calculates ((((1 + 2) + 3) + 4) + 5).
    """
    # function applied cumulatively from the left: reduce(f, [a, b, c]) is f(f(a, b), c); with
    # initial, it starts from it (and gives it for an empty iterable).
    # the initial is counted, not carried by None, which is a real initial in CPython;
    # an initial of another type than the elements is not supported, and is a compile-time error
    if len(args) > 1:
        raise TypeError(f"reduce() takes at most 3 arguments ({len(args) + 2} given)")
    it = iter(iterable)
    if len(args) == 1:
        value = args[0]
    else:
        first = _take(it)
        if len(first) == 0:
            raise TypeError("reduce() of empty iterable with no initial value")
        value = first[0]
    for element in it:
        value = function(value, element)
    return value


def _take[T](it: Iterable[T]) -> list[T]:
    for x in it:
        return [x]
    return []
