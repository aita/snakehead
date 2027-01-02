# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""math for dynamic code: prod and sumprod, of numbers of any types (compiler/ocaml/src/syntax/twins.ml).

sumprod is CPython 3.14's Modules/mathmodule.c in Python. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

import math



def prod(iterable, /, *, start=1):
    """Calculate the product of all the elements in the input iterable.

    The default start value for the product is 1.

    When the iterable is empty, return the start value.  This function is
    intended specifically for use with numeric values and may reject
    non-numeric types."""
    for x in iterable:
        start = start * x
    return start


def _split_sum(a: float, b: float) -> tuple[float, float]:
    x = a + b
    z = x - a
    return (x, (a - (x - z)) + (b - z))


_end = object()


def sumprod(p, q, /):
    """Return the sum of products of values from two iterables p and q.

    Roughly equivalent to:

        sum(itertools.starmap(operator.mul, zip(p, q, strict=True)))

    For float and mixed int/float inputs, the intermediate products
    and sums are computed with extended precision."""
    ps = iter(p)
    qs = iter(q)
    total = 0
    # ints alone first, then floats with ints among them, then anything: a pair that does not fit ends a way for good
    ints = 0
    of_ints = True
    of_floats = True
    hi = 0.0  # (a sum of products of floats, in three parts)
    lo = 0.0
    tiny = 0.0
    used = False
    while True:
        a = next(ps, _end)
        b = next(qs, _end)
        if (a is _end) != (b is _end):
            raise ValueError("Inputs are not the same length")
        finished = a is _end
        if of_ints:
            if not finished and type(a) is int and type(b) is int:
                ints += a * b
                continue
            of_ints = False
            total += ints
        if of_floats:
            if not finished and ((type(a) is float and type(b) in _numbers) or (type(b) is float and type(a) in _numbers)):
                x = math.inf
                y = math.inf
                try:
                    x = float(a)
                    y = float(b)
                except OverflowError:
                    pass
                if math.isfinite(x) and math.isfinite(y):
                    z = x * y
                    h, h1 = _split_sum(hi, z)
                    if math.isfinite(h):
                        r, r1 = _split_sum(lo, math.fma(x, y, -z))
                        s, s1 = _split_sum(r, h1)
                        hi, lo, tiny = h, s, tiny + r1 + s1
                        used = True
                        continue
            of_floats = False
            if used:
                last, rest = _split_sum(lo, hi)
                total += tiny + rest + last
        if finished:
            return total
        total += a * b


_numbers = (float, int, bool)
