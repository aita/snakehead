# SPDX-License-Identifier: MIT
"""statistics (tier 2): median_low, median_high, mode, multimode and fmean.

CPython 3.14's results and messages, with StatisticsError (a ValueError). The functions that
need CPython's exact sums of fractions (mean, variance, stdev, pvariance, pstdev), a result that
is an int or a float by the values (median), or a type chosen by the arguments (quantiles) wait
on the compiler: they are not here yet, nor are the functions of an int past 64 bits.

Narrower than typeshed: mode and multimode take the values a dict may key on (ints, floats,
strs and bools), not every hashable value; fmean has no weights. The messages are CPython 3.14's
Lib/statistics.py's; the implementations are Snakehead's, following its algorithms.
"""

import math
from collections.abc import Iterable

from snakehead import Ordered

__all__ = ["StatisticsError", "fmean", "median_high", "median_low", "mode", "multimode"]


class StatisticsError(ValueError):
    """A statistics function's error (CPython's, a ValueError)."""


def median_low[T: Ordered](data: Iterable[T]) -> T:
    """The lower median of the data (the middle value of an odd count, else the lower of the
    two middle ones)."""
    values = sorted(data)
    n = len(values)
    if n == 0:
        raise StatisticsError("no median for empty data")
    if n % 2 == 1:
        return values[n // 2]
    return values[n // 2 - 1]


def median_high[T: Ordered](data: Iterable[T]) -> T:
    """The higher median of the data (the middle value of an odd count, else the higher of the
    two middle ones)."""
    values = sorted(data)
    n = len(values)
    if n == 0:
        raise StatisticsError("no median for empty data")
    return values[n // 2]


def mode[T: (int, float, str, bool)](data: Iterable[T]) -> T:
    """The most common value, the first one met when several are equally common."""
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
    """The most common values, the first one met first when several are equally common. Of
    empty data it is the empty list, as CPython's multimode (mode() of empty data raises)."""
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
    """The arithmetic mean as a float, summed as math.fsum sums (no weights)."""
    values: list[float] = []
    for x in data:
        values.append(x)
    n = len(values)
    if n == 0:
        raise StatisticsError("fmean requires at least one data point")
    return math.fsum(values) / n
