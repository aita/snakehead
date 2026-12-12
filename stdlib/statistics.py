# SPDX-License-Identifier: MIT AND PSF-2.0
"""statistics (tier 2): median_low, median_high, mode, multimode and fmean.

CPython 3.14's results and messages, with StatisticsError (a ValueError). The functions that
need CPython's exact sums of fractions (mean, variance, stdev, pvariance, pstdev), a result that
is an int or a float by the values (median), or a type chosen by the arguments (quantiles) wait
on the compiler: they are not here yet, nor are the functions of an int past 64 bits.

Narrower than typeshed: mode and multimode take the values a dict may key on (ints, floats,
strs and bools), not every hashable value; fmean has no weights. The messages are CPython 3.14's
Lib/statistics.py's; the implementations are Snakehead's, following its algorithms.

The functions' docstrings are CPython 3.14's Lib/statistics.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: a note where Snakehead is narrower.
"""

import math
from collections.abc import Iterable

from snakehead import Ordered

__all__ = ["StatisticsError", "fmean", "median_high", "median_low", "mode", "multimode"]


class StatisticsError(ValueError):
    """A statistics function's error (CPython's, a ValueError)."""


def median_low[T: Ordered](data: Iterable[T]) -> T:
    """Return the low median of numeric data.

    When the number of data points is odd, the middle value is returned.
    When it is even, the smaller of the two middle values is returned.

    >>> median_low([1, 3, 5])
    3
    >>> median_low([1, 3, 5, 7])
    3
    """
    # The lower median of the data (the middle value of an odd count, else the lower of the
    # two middle ones).
    values = sorted(data)
    n = len(values)
    if n == 0:
        raise StatisticsError("no median for empty data")
    if n % 2 == 1:
        return values[n // 2]
    return values[n // 2 - 1]


def median_high[T: Ordered](data: Iterable[T]) -> T:
    """Return the high median of data.

    When the number of data points is odd, the middle value is returned.
    When it is even, the larger of the two middle values is returned.

    >>> median_high([1, 3, 5])
    3
    >>> median_high([1, 3, 5, 7])
    5
    """
    # The higher median of the data (the middle value of an odd count, else the higher of the
    # two middle ones).
    values = sorted(data)
    n = len(values)
    if n == 0:
        raise StatisticsError("no median for empty data")
    return values[n // 2]


def mode[T: (int, float, str, bool)](data: Iterable[T]) -> T:
    """Return the most common data point from discrete or nominal data.

    ``mode`` assumes discrete data, and returns a single value. This is the
    standard treatment of the mode as commonly taught in schools:

        >>> mode([1, 1, 2, 3, 3, 3, 3, 4])
        3

    This also works with nominal (non-numeric) data:

        >>> mode(["red", "blue", "blue", "red", "green", "red", "red"])
        'red'

    If there are multiple modes with same frequency, return the first one
    encountered:

        >>> mode(['red', 'red', 'green', 'blue', 'blue'])
        'red'

    If *data* is empty, ``mode``, raises StatisticsError.
    """
    counts: dict[T, int] = {}
    order: list[T] = []
    for x in data:
        if x in counts:
            counts[x] += 1
        else:
            counts[x] = 1
            order.append(x)
    if len(order) == 0:
        raise StatisticsError("no mode for empty data")
    best = order[0]
    for x in order:
        if counts[x] > counts[best]:
            best = x
    return best


def multimode[T: (int, float, str, bool)](data: Iterable[T]) -> list[T]:
    """Return a list of the most frequently occurring values.

    Will return more than one result if there are multiple modes
    or an empty list if *data* is empty.

    >>> multimode('aabbbbbbbbcc')
    ['b']
    >>> multimode('aabbbbccddddeeffffgg')
    ['b', 'd', 'f']
    >>> multimode('')
    []
    """
    # The most common values, the first one met first when several are equally common. Of
    # empty data it is the empty list, as CPython's multimode (mode() of empty data raises).
    counts: dict[T, int] = {}
    order: list[T] = []
    for x in data:
        if x in counts:
            counts[x] += 1
        else:
            counts[x] = 1
            order.append(x)
    most = 0
    for x in order:
        if counts[x] > most:
            most = counts[x]
    out: list[T] = []
    for x in order:
        if counts[x] == most:
            out.append(x)
    return out


def fmean(data: Iterable[float]) -> float:
    """Convert data to floats and compute the arithmetic mean.

    This runs faster than the mean() function and it always returns a float.
    If the input dataset is empty, it raises a StatisticsError.

    >>> fmean([3.5, 4.0, 5.25])
    4.25

    Snakehead: no weights.
    """
    values: list[float] = []
    for x in data:
        values.append(x)
    n = len(values)
    if n == 0:
        raise StatisticsError("fmean requires at least one data point")
    return math.fsum(values) / n
