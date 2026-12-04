"""functools: reduce.

Not yet (COMPILER.md, Not yet): partial (its type is the function's minus the arguments given:
ParamSpec), cache, lru_cache, total_ordering and wraps (function and class decorators), and
cmp_to_key (sort keys that are objects with __lt__). reduce() with an initial value of another
type than the elements needs generic overloads: here the function takes two elements.

reduce() is adapted from CPython 3.14's Lib/functools.py (written by Nick Coghlan, Raymond
Hettinger and Łukasz Langa; Copyright (C) 2006 Python Software Foundation). Copyright (c) 2001
Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the
rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type
annotations; the first element taken with a helper instead of next() and StopIteration, and None
standing for "no initial value".
"""

from collections.abc import Callable, Iterable

__all__ = ["reduce"]


def reduce[T](function: Callable[[T, T], T], iterable: Iterable[T], initial: T | None = None, /) -> T:
    """function applied cumulatively from the left: reduce(f, [a, b, c]) is f(f(a, b), c); with
    initial, it starts from it (and gives it for an empty iterable)."""
    it = iter(iterable)
    if initial is None:
        first = _take(it)
        if len(first) == 0:
            raise TypeError("reduce() of empty iterable with no initial value")
        value = first[0]
    else:
        value = initial
    for element in it:
        value = function(value, element)
    return value


def _take[T](it: Iterable[T]) -> list[T]:
    for x in it:
        return [x]
    return []
