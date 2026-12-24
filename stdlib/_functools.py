# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""functools.reduce for dynamic code: what the name means in a module of dynamic code
(Semantic.Dyn_operator), of a function and values of any types. Typed code has functools.py's.

The function's docstring is CPython 3.14's Modules/_functoolsmodule.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: none.
"""

__all__ = ["reduce"]

_MISSING = object()


def reduce(function, iterable, /, *args):
    """Apply a function of two arguments cumulatively to the items of an iterable, from left to right.

    This effectively reduces the iterable to a single value.  If initial is present,
    it is placed before the items of the iterable in the calculation, and serves as
    a default when the iterable is empty.

    For example, reduce(lambda x, y: x+y, [1, 2, 3, 4, 5])
    calculates ((((1 + 2) + 3) + 4) + 5).
    """
    if len(args) > 1:
        raise TypeError(f"reduce() takes at most 3 arguments ({len(args) + 2} given)")
    try:
        it = iter(iterable)
    except TypeError:
        raise TypeError("reduce() arg 2 must support iteration") from None
    if args:
        value = args[0]
    else:
        value = next(it, _MISSING)
        if value is _MISSING:
            raise TypeError("reduce() of empty iterable with no initial value")
    for element in it:
        value = function(value, element)
    return value
