# SPDX-License-Identifier: MIT AND PSF-2.0
"""statistics: averages, spread and relations between data.

CPython 3.14's results and messages, with StatisticsError (a ValueError). mean, variance and the
others that CPython computes with exact fractions are computed exactly here too (with ints).

Snakehead: the data are floats. Of ints, a result is a float where CPython may give an int
(mean, median, variance), and ints past 2**53 are rounded first; no Fraction or Decimal data.
mode and multimode take the values a dict may key on (ints, floats, strs and bools), not every
hashable value. Not there: NormalDist, median_grouped, kde and kde_random. The exact sums need
ints of any size (not the build with --no-bigint).

The functions' docstrings are CPython 3.14's Lib/statistics.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written for floats, the exact sums with ints; a note where Snakehead is narrower.
"""

import math
from collections.abc import Iterable
from typing import NamedTuple

from snakehead.types import Ordered

__all__ = ["LinearRegression", "StatisticsError", "correlation", "covariance", "fmean", "geometric_mean",
           "harmonic_mean", "linear_regression", "mean", "median", "median_high", "median_low", "mode",
           "multimode", "pstdev", "pvariance", "quantiles", "stdev", "variance"]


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


def fmean(data: Iterable[float], weights: list[float] | None = None) -> float:
    """Convert data to floats and compute the arithmetic mean.

    This runs faster than the mean() function and it always returns a float.
    If the input dataset is empty, it raises a StatisticsError.

    >>> fmean([3.5, 4.0, 5.25])
    4.25
    """
    values = _floats(data)
    n = len(values)
    if weights is None:
        if n == 0:
            raise StatisticsError("fmean requires at least one data point")
        return math.fsum(values) / n
    ws = weights
    if len(ws) != n:
        raise StatisticsError("data and weights must be the same length")
    num = _dot(values, ws)
    den = math.fsum(ws)
    if not den:
        raise StatisticsError("sum of weights must be non-zero")
    return num / den


def _floats(data: Iterable[float]) -> list[float]:
    values: list[float] = []
    for x in data:
        values.append(x)
    return values


class _Sum:
    """An exact sum of floats: total * 2**exponent, the nonfinite values apart (as CPython's
    _sum, which answers with their float sum where there is one)."""

    def __init__(self) -> None:
        self.total = 0
        self.exponent = 0
        self.special = 0.0
        self.nonfinite = False

    def add(self, x: float) -> None:
        if not math.isfinite(x):
            self.special += x
            self.nonfinite = True
            return
        mantissa, exponent = math.frexp(x)
        self.add_scaled(int(math.ldexp(mantissa, 53)), exponent - 53)

    def add_product(self, x: float, y: float) -> None:
        if not math.isfinite(x) or not math.isfinite(y):
            self.special += x * y
            self.nonfinite = True
            return
        a, i = math.frexp(x)
        b, j = math.frexp(y)
        self.add_scaled(int(math.ldexp(a, 53)) * int(math.ldexp(b, 53)), i + j - 106)

    def add_scaled(self, value: int, exponent: int) -> None:
        if not value:
            return
        if not self.total:
            self.total = value
            self.exponent = exponent
        elif exponent >= self.exponent:
            self.total += value << (exponent - self.exponent)
        else:
            self.total = (self.total << (self.exponent - exponent)) + value
            self.exponent = exponent

    def over(self, count: int) -> float:
        """the sum divided by count, correctly rounded"""
        if self.nonfinite:
            return self.special / count
        return _ratio(self.total, self.exponent, count)


def _ratio(numerator: int, exponent: int, denominator: int) -> float:
    """numerator * 2**exponent / denominator, correctly rounded"""
    if exponent >= 0:
        return (numerator << exponent) / denominator
    return numerator / (denominator << -exponent)


def _dot(x: list[float], y: list[float]) -> float:
    """the sum of the products, rounded once"""
    total = _Sum()
    for i in range(len(x)):
        total.add_product(x[i], y[i])
    return total.over(1)


def mean(data: Iterable[float]) -> float:
    """Return the sample arithmetic mean of data.

    >>> mean([1, 2, 3, 4, 4])
    2.8

    If ``data`` is empty, StatisticsError will be raised.

    Snakehead: a float, also of ints whose mean is a whole number.
    """
    total = _Sum()
    n = 0
    for x in data:
        total.add(x)
        n += 1
    if n < 1:
        raise StatisticsError("mean requires at least one data point")
    return total.over(n)


def median(data: Iterable[float]) -> float:
    """Return the median (middle value) of numeric data.

    When the number of data points is odd, return the middle data point.
    When the number of data points is even, the median is interpolated by
    taking the average of the two middle values:

    >>> median([1, 3, 5])
    3
    >>> median([1, 3, 5, 7])
    4.0

    Snakehead: a float, also of ints.
    """
    values = sorted(data)
    n = len(values)
    if n == 0:
        raise StatisticsError("no median for empty data")
    if n % 2 == 1:
        return values[n // 2]
    i = n // 2
    return (values[i - 1] + values[i]) / 2


def geometric_mean(data: Iterable[float]) -> float:
    """Convert data to floats and compute the geometric mean.

    Raises a StatisticsError if the input dataset is empty
    or if it contains a negative value.

    Returns zero if the product of inputs is zero.

    >>> round(geometric_mean([54, 24, 36]), 9)
    36.0
    """
    n = 0
    found_zero = False
    logs: list[float] = []
    for x in data:
        n += 1
        if x > 0.0 or math.isnan(x):
            logs.append(math.log(x))
        elif x == 0.0:
            found_zero = True
        else:
            raise StatisticsError("No negative inputs allowed", x)
    total = math.fsum(logs)
    if not n:
        raise StatisticsError("Must have a non-empty dataset")
    if math.isnan(total):
        return math.nan
    if found_zero:
        return math.nan if total == math.inf else 0.0
    return math.exp(total / n)


def harmonic_mean(data: Iterable[float], weights: list[float] | None = None) -> float:
    """Return the harmonic mean of data.

    The harmonic mean is the reciprocal of the arithmetic mean of the
    reciprocals of the data.  It can be used for averaging ratios or
    rates, for example speeds.

    >>> harmonic_mean([40, 60])
    48.0

    If ``data`` is empty, or any element is less than zero,
    ``harmonic_mean`` will raise ``StatisticsError``.
    """
    errmsg = "harmonic mean does not support negative values"
    values = _floats(data)
    n = len(values)
    if n < 1:
        raise StatisticsError("harmonic_mean requires at least one data point")
    if n == 1 and weights is None:
        if values[0] < 0:
            raise StatisticsError(errmsg)
        return values[0]
    ws: list[float] = []
    sum_weights = _Sum()
    if weights is None:
        sum_weights.add(float(n))
    else:
        ws = weights
        if len(ws) != n:
            raise StatisticsError("Number of weights does not match data size")
        for w in ws:
            if w < 0:
                raise StatisticsError(errmsg)
            sum_weights.add(w)
    total = _Sum()
    for i in range(n):
        x = values[i]
        if x < 0:
            raise StatisticsError(errmsg)
        w = 1.0 if weights is None else ws[i]
        if w:
            if x == 0:
                return 0.0
            total.add(w / x)
    if total.nonfinite or sum_weights.nonfinite:
        over = total.over(1)
        if over <= 0:
            raise StatisticsError("Weighted sum must be positive")
        return sum_weights.over(1) / over
    if total.total <= 0:
        raise StatisticsError("Weighted sum must be positive")
    # one rounding, of the exact quotient of the two sums
    return _ratio(sum_weights.total, sum_weights.exponent - total.exponent, total.total)


def _squares(data: Iterable[float], center: float | None) -> tuple[int, int, int, float, int]:
    """The sum of squared deviations from the mean (or from center), exactly: numerator,
    exponent and denominator; the float it is where the data holds a nan or an infinity
    (then the denominator is 0); and the number of values."""
    squares = _Sum()
    n = 0
    if center is not None:
        for x in data:
            d = x - center
            squares.add(d * d)
            n += 1
        if squares.nonfinite:
            return 0, 0, 0, squares.special, n
        return squares.total, squares.exponent, 1, 0.0, n
    total = _Sum()
    for x in data:
        total.add(x)
        squares.add_product(x, x)
        n += 1
    if total.nonfinite:
        return 0, 0, 0, total.special, n
    if not n:
        return 0, 0, 1, 0.0, 0
    # (n * sum(x*x) - sum(x)**2) / n, at the smaller of the two exponents
    a, i = n * squares.total, squares.exponent
    b, j = total.total * total.total, 2 * total.exponent
    exponent = min(i, j)
    return (a << (i - exponent)) - (b << (j - exponent)), exponent, n, 0.0, n


def variance(data: Iterable[float], xbar: float | None = None) -> float:
    """Return the sample variance of data.

    data should be an iterable of Real-valued numbers, with at least two
    values. The optional argument xbar, if given, should be the mean of
    the data. If it is missing or None, the mean is automatically calculated.

    >>> data = [2.75, 1.75, 1.25, 0.25, 0.5, 1.25, 3.5]
    >>> variance(data)
    1.3720238095238095
    """
    numerator, exponent, denominator, special, n = _squares(data, xbar)
    if n < 2:
        raise StatisticsError("variance requires at least two data points")
    if not denominator:
        return special / (n - 1)
    return _ratio(numerator, exponent, denominator * (n - 1))


def pvariance(data: Iterable[float], mu: float | None = None) -> float:
    """Return the population variance of ``data``.

    >>> data = [0.0, 0.25, 0.25, 1.25, 1.5, 1.75, 2.75, 3.25]
    >>> pvariance(data)
    1.25
    """
    numerator, exponent, denominator, special, n = _squares(data, mu)
    if n < 1:
        raise StatisticsError("pvariance requires at least one data point")
    if not denominator:
        return special / n
    return _ratio(numerator, exponent, denominator * n)


def stdev(data: Iterable[float], xbar: float | None = None) -> float:
    """Return the square root of the sample variance.

    >>> stdev([1.5, 2.5, 2.5, 2.75, 3.25, 4.75])
    1.0810874155219827
    """
    numerator, exponent, denominator, _, n = _squares(data, xbar)
    if n < 2:
        raise StatisticsError("stdev requires at least two data points")
    if not denominator:
        raise ValueError("inf or nan encountered in data")
    return _sqrt_of_ratio(numerator, exponent, denominator * (n - 1))


def pstdev(data: Iterable[float], mu: float | None = None) -> float:
    """Return the square root of the population variance.

    >>> pstdev([1.5, 2.5, 2.5, 2.75, 3.25, 4.75])
    0.986893273527251
    """
    numerator, exponent, denominator, _, n = _squares(data, mu)
    if n < 1:
        raise StatisticsError("pstdev requires at least one data point")
    if not denominator:
        raise ValueError("inf or nan encountered in data")
    return _sqrt_of_ratio(numerator, exponent, denominator * n)


def _sqrt_of_ratio(numerator: int, exponent: int, m: int) -> float:
    """the square root of numerator * 2**exponent / m, correctly rounded
    (https://bugs.python.org/msg407078)"""
    n = numerator
    if exponent >= 0:
        n <<= exponent
    else:
        m <<= -exponent
    # 2 * 53 + 3 bits
    q = (n.bit_length() - m.bit_length() - 109) // 2
    if q >= 0:
        return float(_isqrt_rto(n, m << 2 * q) << q)
    return _isqrt_rto(n << -2 * q, m) / (1 << -q)


def _isqrt_rto(n: int, m: int) -> int:
    """the square root of n / m, rounded to odd"""
    a = math.isqrt(n // m)
    return a | 1 if a * a * m != n else a


def covariance(x: list[float], y: list[float], /) -> float:
    """Covariance

    Return the sample covariance of two inputs *x* and *y*. Covariance
    is a measure of the joint variability of two inputs.

    >>> x = [1, 2, 3, 4, 5, 6, 7, 8, 9]
    >>> y = [1, 2, 3, 1, 2, 3, 1, 2, 3]
    >>> covariance(x, y)
    0.75
    """
    n = len(x)
    if len(y) != n:
        raise StatisticsError("covariance requires that both inputs have same number of data points")
    if n < 2:
        raise StatisticsError("covariance requires at least two data points")
    xbar = math.fsum(x) / n
    ybar = math.fsum(y) / n
    return _dot([xi - xbar for xi in x], [yi - ybar for yi in y]) / (n - 1)


def _rank(data: list[float], start: float) -> list[float]:
    """the ranks of the values, from start, ties averaged"""
    order = sorted(range(len(data)), key=lambda i: data[i])
    result = [0.0] * len(data)
    i = 0
    while i < len(order):
        j = i + 1
        while j < len(order) and data[order[j]] == data[order[i]]:
            j += 1
        rank = start + i - 1 + (j - i + 1) / 2
        for k in range(i, j):
            result[order[k]] = rank
        i = j
    return result


def _sqrtprod(x: float, y: float) -> float:
    """sqrt(x * y) computed with improved accuracy and without overflow/underflow."""
    h = math.sqrt(x * y)
    if not math.isfinite(h):
        if math.isinf(h) and not math.isinf(x) and not math.isinf(y):
            # Finite inputs overflowed, so scale down, and recompute.
            scale = 2.0 ** -512
            return _sqrtprod(scale * x, scale * y) / scale
        return h
    if not h:
        if x and y:
            # Non-zero inputs underflowed, so scale up, and recompute.
            scale = 2.0 ** 537
            return _sqrtprod(scale * x, scale * y) / scale
        return h
    # Improve accuracy with a differential correction.
    d = _dot([x, h], [y, -h])
    return h + d / (2.0 * h)


def correlation(x: list[float], y: list[float], /, *, method: str = "linear") -> float:
    """Pearson's correlation coefficient

    Return the Pearson's correlation coefficient for two inputs, or with
    *method* "ranked" Spearman's rank correlation coefficient.

    >>> x = [1, 2, 3, 4, 5, 6, 7, 8, 9]
    >>> y = [9, 8, 7, 6, 5, 4, 3, 2, 1]
    >>> correlation(x, y)
    -1.0
    """
    n = len(x)
    if len(y) != n:
        raise StatisticsError("correlation requires that both inputs have same number of data points")
    if n < 2:
        raise StatisticsError("correlation requires at least two data points")
    if method != "linear" and method != "ranked":
        raise ValueError(f"Unknown method: {method!r}")
    if method == "ranked":
        start = (n - 1) / -2  # Center rankings around zero
        a = _rank(x, start)
        b = _rank(y, start)
    else:
        xbar = math.fsum(x) / n
        ybar = math.fsum(y) / n
        a = [xi - xbar for xi in x]
        b = [yi - ybar for yi in y]
    sxy = _dot(a, b)
    sxx = _dot(a, a)
    syy = _dot(b, b)
    root = _sqrtprod(sxx, syy)
    if not root:
        raise StatisticsError("at least one of the inputs is constant")
    return sxy / root


class LinearRegression(NamedTuple):
    slope: float
    intercept: float


def linear_regression(x: list[float], y: list[float], /, *, proportional: bool = False) -> LinearRegression:
    """Slope and intercept for simple linear regression.

    Return the slope and intercept of simple linear regression
    parameters estimated using ordinary least squares.

    >>> x = [1, 2, 3, 4, 5]
    >>> noise = NormalDist().samples(5, seed=42)
    >>> y = [3 * x[i] + 2 + noise[i] for i in range(5)]
    >>> linear_regression(x, y)  #doctest: +ELLIPSIS
    LinearRegression(slope=3.17495..., intercept=1.00925...)

    If *proportional* is True, the line is fitted through the origin.
    """
    n = len(x)
    if len(y) != n:
        raise StatisticsError("linear regression requires that both inputs have same number of data points")
    if n < 2:
        raise StatisticsError("linear regression requires at least two data points")
    a = x
    b = y
    xbar = 0.0
    ybar = 0.0
    if not proportional:
        xbar = math.fsum(x) / n
        ybar = math.fsum(y) / n
        a = [xi - xbar for xi in x]
        b = [yi - ybar for yi in y]
    sxy = _dot(a, b) + 0.0  # Add zero to coerce result to a float
    sxx = _dot(a, a)
    if not sxx:
        raise StatisticsError("x is constant")
    slope = sxy / sxx
    intercept = 0.0 if proportional else ybar - slope * xbar
    return LinearRegression(slope, intercept)


def quantiles(data: Iterable[float], *, n: int = 4, method: str = "exclusive") -> list[float]:
    """Divide *data* into *n* continuous intervals with equal probability.

    Returns a list of (n - 1) cut points separating the intervals.

    Set *n* to 4 for quartiles (the default).  Set *n* to 10 for deciles.
    Set *n* to 100 for percentiles which gives the 99 cuts points that
    separate *data* in to 100 equal sized groups.

    The *data* can be any iterable containing sample.
    The cut points are linearly interpolated between data points.

    If *method* is set to *inclusive*, *data* is treated as population
    data.  The minimum value is treated as the 0th percentile and the
    maximum value is treated as the 100th percentile.
    """
    if n < 1:
        raise StatisticsError("n must be at least 1")
    values = sorted(data)
    ld = len(values)
    if ld < 2:
        if ld == 1:
            return values * (n - 1)
        raise StatisticsError("must have at least one data point")
    result: list[float] = []
    if method == "inclusive":
        m = ld - 1
        for i in range(1, n):
            j, delta = divmod(i * m, n)
            result.append((values[j] * (n - delta) + values[j + 1] * delta) / n)
        return result
    if method == "exclusive":
        m = ld + 1
        for i in range(1, n):
            j = i * m // n  # rescale i to m/n
            j = 1 if j < 1 else ld - 1 if j > ld - 1 else j  # clamp to 1 .. ld-1
            delta = i * m - j * n  # exact integer math
            result.append((values[j - 1] * (n - delta) + values[j] * delta) / n)
        return result
    raise ValueError(f"Unknown method: {method!r}")
