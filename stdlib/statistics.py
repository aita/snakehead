# SPDX-License-Identifier: MIT AND PSF-2.0
"""statistics: averages, spread and relations between data.

CPython 3.14's results and messages, with StatisticsError (a ValueError). mean, variance and the
others that CPython computes with exact fractions are computed exactly here too (with ints).

Snakehead: the data are floats. Of ints, a result is a float where CPython may give an int
(mean, median, variance), and ints past 2**53 are rounded first; no Fraction or Decimal data.
mode and multimode take the values a dict may key on (ints, floats, strs and bools), not every
hashable value. Not there: kde and kde_random. A NormalDist is not pickled. The exact sums need
ints of any size (not a build with int = 64 or 32).

The functions' docstrings are CPython 3.14's Lib/statistics.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written for floats, the exact sums with ints; a note where Snakehead is narrower.
"""

import math
import random
from collections.abc import Iterable
from typing import NamedTuple

from snakehead.types import Ordered

__all__ = ["LinearRegression", "NormalDist", "StatisticsError", "correlation", "covariance", "fmean", "geometric_mean",
           "harmonic_mean", "linear_regression", "mean", "median", "median_grouped", "median_high", "median_low", "mode",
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


def median_grouped(data: Iterable[float], interval: float = 1.0) -> float:
    """Estimates the median for numeric data binned around the midpoints
    of consecutive, fixed-width intervals.
    """
    values = sorted(_floats(data))
    n = len(values)
    if n == 0:
        raise StatisticsError("no median for empty data")
    # the midpoint of the class interval, and where its values are in the data
    x = values[n // 2]
    i = 0
    while i < n and values[i] < x:
        i += 1
    j = i
    while j < n and not x < values[j]:
        j += 1
    low = x - interval / 2.0  # the lower limit of the median interval
    return low + interval * (n / 2 - i) / (j - i)


def _counted[T: (int, float, str, bool)](data: Iterable[T]) -> tuple[list[T], list[int]]:
    # The values of data in the order they are met, and how many times each is there (one lookup for each)
    places: dict[T, int] = {}
    counts: list[int] = []
    for x in data:
        at = places.get(x, -1)
        if at < 0:
            places[x] = len(counts)
            counts.append(1)
        else:
            counts[at] += 1
    return list(places), counts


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
    order, counts = _counted(data)
    if not order:
        raise StatisticsError("no mode for empty data")
    return order[counts.index(max(counts))]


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
    order, counts = _counted(data)
    most = max(counts) if counts else 0
    return [x for x, n in zip(order, counts) if n == most]


def fmean(data: Iterable[float], weights: Iterable[float] | None = None) -> float:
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
    ws = _floats(weights)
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
    """math.sumprod() of floats: their products and sums in triple the precision, as CPython's tl_fma() and tl_to_d()"""
    high = low = tiny = 0.0
    for i in range(len(x)):
        p = x[i]
        q = y[i]
        product = p * q
        total = high + product
        if not math.isfinite(product) or not math.isfinite(total):
            return _dot_plain(x, y, i, tiny + low + high)
        rest = math.fma(p, q, -product)
        part = total - high
        error = (high - (total - part)) + (product - part)
        high = total
        r = low + rest
        part = r - low
        r_error = (low - (r - part)) + (rest - part)
        low = r + error
        part = low - r
        tiny += r_error + ((r - (low - part)) + (error - part))
    total = low + high
    part = total - low
    return tiny + ((low - (total - part)) + (high - part)) + total


def _dot_plain(x: list[float], y: list[float], start: int, total: float) -> float:
    """the rest of a _dot() that an infinity, a nan or an overflow ended"""
    for i in range(start, len(x)):
        total += x[i] * y[i]
    return total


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


def harmonic_mean(data: Iterable[float], weights: Iterable[float] | None = None) -> float:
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
        ws = _floats(weights)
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


def covariance(x: Iterable[float], y: Iterable[float], /) -> float:
    """Covariance

    Return the sample covariance of two inputs *x* and *y*. Covariance
    is a measure of the joint variability of two inputs.

    >>> x = [1, 2, 3, 4, 5, 6, 7, 8, 9]
    >>> y = [1, 2, 3, 1, 2, 3, 1, 2, 3]
    >>> covariance(x, y)
    0.75
    """
    xs = _floats(x)
    ys = _floats(y)
    n = len(xs)
    if len(ys) != n:
        raise StatisticsError("covariance requires that both inputs have same number of data points")
    if n < 2:
        raise StatisticsError("covariance requires at least two data points")
    xbar = math.fsum(xs) / n
    ybar = math.fsum(ys) / n
    return _dot([xi - xbar for xi in xs], [yi - ybar for yi in ys]) / (n - 1)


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


def correlation(x: Iterable[float], y: Iterable[float], /, *, method: str = "linear") -> float:
    """Pearson's correlation coefficient

    Return the Pearson's correlation coefficient for two inputs, or with
    *method* "ranked" Spearman's rank correlation coefficient.

    >>> x = [1, 2, 3, 4, 5, 6, 7, 8, 9]
    >>> y = [9, 8, 7, 6, 5, 4, 3, 2, 1]
    >>> correlation(x, y)
    -1.0
    """
    xs = _floats(x)
    ys = _floats(y)
    n = len(xs)
    if len(ys) != n:
        raise StatisticsError("correlation requires that both inputs have same number of data points")
    if n < 2:
        raise StatisticsError("correlation requires at least two data points")
    if method != "linear" and method != "ranked":
        raise ValueError(f"Unknown method: {method!r}")
    if method == "ranked":
        start = (n - 1) / -2  # Center rankings around zero
        a = _rank(xs, start)
        b = _rank(ys, start)
    else:
        xbar = math.fsum(xs) / n
        ybar = math.fsum(ys) / n
        a = [xi - xbar for xi in xs]
        b = [yi - ybar for yi in ys]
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


def linear_regression(x: Iterable[float], y: Iterable[float], /, *, proportional: bool = False) -> LinearRegression:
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
    xs = _floats(x)
    ys = _floats(y)
    n = len(xs)
    if len(ys) != n:
        raise StatisticsError("linear regression requires that both inputs have same number of data points")
    if n < 2:
        raise StatisticsError("linear regression requires at least two data points")
    a = xs
    b = ys
    xbar = 0.0
    ybar = 0.0
    if not proportional:
        xbar = math.fsum(xs) / n
        ybar = math.fsum(ys) / n
        a = [xi - xbar for xi in xs]
        b = [yi - ybar for yi in ys]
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


_SQRT2 = math.sqrt(2.0)


def _normal_dist_inv_cdf(p: float, mu: float, sigma: float) -> float:
    # There is no closed-form solution to the inverse CDF for the normal
    # distribution, so we use a rational approximation instead:
    # Wichura, M.J. (1988). "Algorithm AS241: The Percentage Points of the
    # Normal Distribution".  Applied Statistics. Blackwell Publishing. 37
    # (3): 477–484. doi:10.2307/2347330. JSTOR 2347330.
    q = p - 0.5

    if math.fabs(q) <= 0.425:
        r = 0.180625 - q * q
        # Hash sum: 55.88319_28806_14901_4439
        num = (((((((2.50908_09287_30122_6727e+3 * r +
                     3.34305_75583_58812_8105e+4) * r +
                     6.72657_70927_00870_0853e+4) * r +
                     4.59219_53931_54987_1457e+4) * r +
                     1.37316_93765_50946_1125e+4) * r +
                     1.97159_09503_06551_4427e+3) * r +
                     1.33141_66789_17843_7745e+2) * r +
                     3.38713_28727_96366_6080e+0) * q
        den = (((((((5.22649_52788_52854_5610e+3 * r +
                     2.87290_85735_72194_2674e+4) * r +
                     3.93078_95800_09271_0610e+4) * r +
                     2.12137_94301_58659_5867e+4) * r +
                     5.39419_60214_24751_1077e+3) * r +
                     6.87187_00749_20579_0830e+2) * r +
                     4.23133_30701_60091_1252e+1) * r +
                     1.0)
        x = num / den
        return mu + (x * sigma)

    r = p if q <= 0.0 else 1.0 - p
    r = math.sqrt(-math.log(r))
    if r <= 5.0:
        r = r - 1.6
        # Hash sum: 49.33206_50330_16102_89036
        num = (((((((7.74545_01427_83414_07640e-4 * r +
                     2.27238_44989_26918_45833e-2) * r +
                     2.41780_72517_74506_11770e-1) * r +
                     1.27045_82524_52368_38258e+0) * r +
                     3.64784_83247_63204_60504e+0) * r +
                     5.76949_72214_60691_40550e+0) * r +
                     4.63033_78461_56545_29590e+0) * r +
                     1.42343_71107_49683_57734e+0)
        den = (((((((1.05075_00716_44416_84324e-9 * r +
                     5.47593_80849_95344_94600e-4) * r +
                     1.51986_66563_61645_71966e-2) * r +
                     1.48103_97642_74800_74590e-1) * r +
                     6.89767_33498_51000_04550e-1) * r +
                     1.67638_48301_83803_84940e+0) * r +
                     2.05319_16266_37758_82187e+0) * r +
                     1.0)
    else:
        r = r - 5.0
        # Hash sum: 47.52583_31754_92896_71629
        num = (((((((2.01033_43992_92288_13265e-7 * r +
                     2.71155_55687_43487_57815e-5) * r +
                     1.24266_09473_88078_43860e-3) * r +
                     2.65321_89526_57612_30930e-2) * r +
                     2.96560_57182_85048_91230e-1) * r +
                     1.78482_65399_17291_33580e+0) * r +
                     5.46378_49111_64114_36990e+0) * r +
                     6.65790_46435_01103_77720e+0)
        den = (((((((2.04426_31033_89939_78564e-15 * r +
                     1.42151_17583_16445_88870e-7) * r +
                     1.84631_83175_10054_68180e-5) * r +
                     7.86869_13114_56132_59100e-4) * r +
                     1.48753_61290_85061_48525e-2) * r +
                     1.36929_88092_27358_05310e-1) * r +
                     5.99832_20655_58879_37690e-1) * r +
                     1.0)

    x = num / den
    if q < 0.0:
        x = -x

    return mu + (x * sigma)


class NormalDist:
    "Normal distribution of a random variable"

    def __init__(self, mu: float = 0.0, sigma: float = 1.0) -> None:
        "NormalDist where mu is the mean and sigma is the standard deviation."
        if sigma < 0.0:
            raise StatisticsError("sigma must be non-negative")
        self._mu = mu
        self._sigma = sigma

    @classmethod
    def from_samples(cls, data: Iterable[float]) -> "NormalDist":
        "Make a normal distribution instance from sample data."
        values = _floats(data)
        if len(values) < 2:
            raise StatisticsError("stdev requires at least two data points")
        return NormalDist(mean(values), stdev(values))

    def samples(self, n: int, *, seed: int | None = None) -> list[float]:
        "Generate *n* samples for a given mean and standard deviation."
        if seed is not None:
            rnd = random.Random(seed)
            return [_normal_dist_inv_cdf(rnd.random(), self._mu, self._sigma) for _ in range(n)]
        return [_normal_dist_inv_cdf(random.random(), self._mu, self._sigma) for _ in range(n)]

    def pdf(self, x: float) -> float:
        "Probability density function.  P(x <= X < x+dx) / dx"
        variance = self._sigma * self._sigma
        if not variance:
            raise StatisticsError("pdf() not defined when sigma is zero")
        diff = x - self._mu
        return math.exp(diff * diff / (-2.0 * variance)) / math.sqrt(math.tau * variance)

    def cdf(self, x: float) -> float:
        "Cumulative distribution function.  P(X <= x)"
        if not self._sigma:
            raise StatisticsError("cdf() not defined when sigma is zero")
        return 0.5 * math.erfc((self._mu - x) / (self._sigma * _SQRT2))

    def inv_cdf(self, p: float) -> float:
        """Inverse cumulative distribution function.  x : P(X <= x) = p"""
        if p <= 0.0 or p >= 1.0:
            raise StatisticsError("p must be in the range 0.0 < p < 1.0")
        return _normal_dist_inv_cdf(p, self._mu, self._sigma)

    def quantiles(self, n: int = 4) -> list[float]:
        """Divide into *n* continuous intervals with equal probability."""
        return [self.inv_cdf(i / n) for i in range(1, n)]

    def overlap(self, other: "NormalDist") -> float:
        """Compute the overlapping coefficient (OVL) between two normal distributions."""
        x, y = self, other
        # sort to assure commutativity
        if y._sigma < x._sigma or (y._sigma == x._sigma and y._mu < x._mu):
            x, y = y, x
        x_var = x._sigma * x._sigma
        y_var = y._sigma * y._sigma
        if not x_var or not y_var:
            raise StatisticsError("overlap() not defined when sigma is zero")
        dv = y_var - x_var
        dm = math.fabs(y._mu - x._mu)
        if not dv:
            return math.erfc(dm / (2.0 * x._sigma * _SQRT2))
        a = x._mu * y_var - y._mu * x_var
        b = x._sigma * y._sigma * math.sqrt(dm * dm + dv * math.log(y_var / x_var))
        x1 = (a + b) / dv
        x2 = (a - b) / dv
        return 1.0 - (math.fabs(y.cdf(x1) - x.cdf(x1)) + math.fabs(y.cdf(x2) - x.cdf(x2)))

    def zscore(self, x: float) -> float:
        """Compute the Standard Score.  (x - mean) / stdev"""
        if not self._sigma:
            raise StatisticsError("zscore() not defined when sigma is zero")
        return (x - self._mu) / self._sigma

    @property
    def mean(self) -> float:
        "Arithmetic mean of the normal distribution."
        return self._mu

    @property
    def median(self) -> float:
        "Return the median of the normal distribution"
        return self._mu

    @property
    def mode(self) -> float:
        """Return the mode of the normal distribution"""
        return self._mu

    @property
    def stdev(self) -> float:
        "Standard deviation of the normal distribution."
        return self._sigma

    @property
    def variance(self) -> float:
        "Square of the standard deviation."
        return self._sigma * self._sigma

    def __add__(self, x2: "float | NormalDist") -> "NormalDist":
        """Add a constant or another NormalDist instance."""
        if isinstance(x2, NormalDist):
            return NormalDist(self._mu + x2._mu, math.hypot(self._sigma, x2._sigma))
        return NormalDist(self._mu + x2, self._sigma)

    def __sub__(self, x2: "float | NormalDist") -> "NormalDist":
        """Subtract a constant or another NormalDist instance."""
        if isinstance(x2, NormalDist):
            return NormalDist(self._mu - x2._mu, math.hypot(self._sigma, x2._sigma))
        return NormalDist(self._mu - x2, self._sigma)

    def __mul__(self, x2: float) -> "NormalDist":
        """Multiply both mu and sigma by a constant."""
        return NormalDist(self._mu * x2, self._sigma * math.fabs(x2))

    def __radd__(self, x2: float) -> "NormalDist":
        return NormalDist(self._mu + x2, self._sigma)

    def __rsub__(self, x2: float) -> "NormalDist":
        "Subtract a NormalDist from a constant."
        return NormalDist(x2 - self._mu, self._sigma)

    def __rmul__(self, x2: float) -> "NormalDist":
        return NormalDist(self._mu * x2, self._sigma * math.fabs(x2))

    def __truediv__(self, x2: float) -> "NormalDist":
        """Divide both mu and sigma by a constant."""
        return NormalDist(self._mu / x2, self._sigma / math.fabs(x2))

    def __pos__(self) -> "NormalDist":
        "Return a copy of the instance."
        return NormalDist(self._mu, self._sigma)

    def __neg__(self) -> "NormalDist":
        "Negates mu while keeping sigma the same."
        return NormalDist(-self._mu, self._sigma)

    def __eq__(self, x2: object) -> bool:
        "Two NormalDist objects are equal if their mu and sigma are both equal."
        if not isinstance(x2, NormalDist):
            return False
        return self._mu == x2._mu and self._sigma == x2._sigma

    def __hash__(self) -> int:
        "NormalDist objects hash equal if their mu and sigma are both equal."
        return hash((self._mu, self._sigma))

    def __repr__(self) -> str:
        return f"NormalDist(mu={self._mu!r}, sigma={self._sigma!r})"
