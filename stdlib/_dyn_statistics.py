# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""statistics for dynamic code: the averages, the spread and quantiles() of ints, floats, Fractions and Decimals, whose types the
results keep, the relations between two inputs, and mode() of any values (compiler/ocaml/src/syntax/twins.ml).

Adapted from CPython 3.14's Lib/statistics.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: an exact sum is two ints, not a Fraction, and a Fraction or a Decimal is known by its class's name, so that neither module
is imported here.
"""

import math
import statistics
from typing import Any

from snakehead.pragma import cpp


# d[key] += n, 0 where d has no key
@cpp("snakehead::dyn::bump", allocates="allocates")
def _bump(d: Any, key: Any, n: Any, /) -> None: ...


def _exact_ratio(x):
    try:
        return x.as_integer_ratio()
    except AttributeError:
        pass
    except (OverflowError, ValueError):
        # float NAN or INF.
        return (x, None)
    raise TypeError(f"can't convert type '{type(x).__name__}' to numerator/denominator")


def _named(T, name):
    """Whether T is the class of that name, of fractions or decimal"""
    return not issubclass(T, (int, float)) and T.__name__ == name


def _coerce(T, S):
    """Coerce types T and S to a common type, or raise TypeError."""
    if T is S:
        return T
    if S is int or S is bool:
        return T
    if T is int:
        return S
    if issubclass(S, T):
        return S
    if issubclass(T, S):
        return T
    if issubclass(T, int):
        return S
    if issubclass(S, int):
        return T
    if _named(T, "Fraction") and issubclass(S, float):
        return S
    if issubclass(T, float) and _named(S, "Fraction"):
        return T
    raise TypeError(f"don't know how to coerce {T.__name__} and {S.__name__}")


def _partials(data):
    """The type of the data, the sums of the numerators and of their squares by denominator, and the count"""
    count = 0
    types = []
    last = None
    zero = None
    sums = {}
    squares = {}
    for x in data:
        T = type(x)
        if T is not last:
            last = T
            if T not in types:
                types.append(T)
                if _named(T, "Fraction"):
                    zero = x - x
        n, d = _exact_ratio(x)
        count += 1
        sums[d] = sums.get(d, 0) + n
        squares[d] = squares.get(d, 0) + n * n
    T = int
    for S in types:
        T = _coerce(T, S)
    # (a Fraction stands for its class: n / d is made of it)
    return zero if _named(T, "Fraction") else T, sums, squares, count


def _total(partials, power):
    """The sum of n / d**power, in lowest terms"""
    n = 0
    d = 1
    for k in partials:
        q = k ** power
        n, d = n * q + partials[k] * d, d * q
        g = math.gcd(n, d)
        n //= g
        d //= g
    return n, d


def _sum(data):
    """The type, the exact sum (a numerator and a denominator, or a NAN or INF and None) and the count of the data"""
    T, sums, _, count = _partials(data)
    if None in sums:
        return T, sums[None], None, count
    n, d = _total(sums, 1)
    return T, n, d, count


def _ss(data, c):
    """The sum of the squares of the data's differences from c, or from their mean"""
    if c is not None:
        return _sum([(x - c) * (x - c) for x in data])
    T, sums, squares, count = _partials(data)
    if not count:
        return T, 0, 1, 0
    if None in sums:
        return T, sums[None], None, count
    n, d = _total(sums, 1)
    nn, dd = _total(squares, 2)
    # nn / dd - (n / d)**2 / count
    return T, count * nn * d * d - n * n * dd, count * dd * d * d, count


def _convert(n, d, T):
    """n / d as a T"""
    if not isinstance(T, type):
        return n if d is None else (T + n) / d
    if d is None:
        return n if type(n) is T else T(n)
    if d < 0:
        n, d = -n, -d
    g = math.gcd(n, d)
    n //= g
    d //= g
    if _named(T, "Decimal"):
        return T(n) / T(d)
    if issubclass(T, int):
        if d == 1:
            return n if T is int else T(n)
        return n / d
    return n / d if T is float else T(n / d)


def mean(data):
    """Return the sample arithmetic mean of data.

    >>> mean([1, 2, 3, 4, 4])
    2.8

    If ``data`` is empty, StatisticsError will be raised.

    Snakehead: a float, also of ints whose mean is a whole number.
    """
    T, n, d, count = _sum(data)
    if count < 1:
        raise statistics.StatisticsError("mean requires at least one data point")
    if d is None:
        return _convert(n / count, None, T)
    return _convert(n, d * count, T)


def harmonic_mean(data, weights=None):
    """Return the harmonic mean of data.

    The harmonic mean is the reciprocal of the arithmetic mean of the
    reciprocals of the data.  It can be used for averaging ratios or
    rates, for example speeds.

    >>> harmonic_mean([40, 60])
    48.0

    If ``data`` is empty, or any element is less than zero,
    ``harmonic_mean`` will raise ``StatisticsError``.
    """
    data = list(data)
    errmsg = "harmonic mean does not support negative values"
    n = len(data)
    if n < 1:
        raise statistics.StatisticsError("harmonic_mean requires at least one data point")
    if n == 1 and weights is None:
        x = data[0]
        if not isinstance(x, (int, float)) and not _named(type(x), "Fraction") and not _named(type(x), "Decimal"):
            raise TypeError("unsupported type")
        if x < 0:
            raise statistics.StatisticsError(errmsg)
        return x
    sn = n
    sd = 1
    if weights is None:
        weights = [1] * n
    else:
        weights = list(weights)
        if len(weights) != n:
            raise statistics.StatisticsError("Number of weights does not match data size")
        for w in weights:
            if w < 0:
                raise statistics.StatisticsError(errmsg)
        _, sn, sd, _ = _sum(weights)
    terms = []
    for i in range(n):
        x = data[i]
        if x < 0:
            raise statistics.StatisticsError(errmsg)
        w = weights[i]
        try:
            terms.append(w / x if w else 0)
        except ZeroDivisionError:
            return 0
    T, n, d, _ = _sum(terms)
    if n <= 0:
        raise statistics.StatisticsError("Weighted sum must be positive")
    if d is None or sd is None:
        return _convert((sn if sd is None else sn / sd) / (n if d is None else n / d), None, T)
    return _convert(sn * d, sd * n, T)


def median(data):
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
    data = sorted(data)
    n = len(data)
    if n == 0:
        raise statistics.StatisticsError("no median for empty data")
    if n % 2 == 1:
        return data[n // 2]
    i = n // 2
    return (data[i - 1] + data[i]) / 2


def median_low(data):
    """Return the low median of numeric data.

    When the number of data points is odd, the middle value is returned.
    When it is even, the smaller of the two middle values is returned.

    >>> median_low([1, 3, 5])
    3
    >>> median_low([1, 3, 5, 7])
    3
    """
    data = sorted(data)
    n = len(data)
    if n == 0:
        raise statistics.StatisticsError("no median for empty data")
    if n % 2 == 1:
        return data[n // 2]
    return data[n // 2 - 1]


def median_high(data):
    """Return the high median of data.

    When the number of data points is odd, the middle value is returned.
    When it is even, the larger of the two middle values is returned.

    >>> median_high([1, 3, 5])
    3
    >>> median_high([1, 3, 5, 7])
    5
    """
    data = sorted(data)
    n = len(data)
    if n == 0:
        raise statistics.StatisticsError("no median for empty data")
    return data[n // 2]


def _counts(data):
    counts = {}
    x = None
    try:
        for x in data:
            _bump(counts, x, 1)
    except TypeError:
        hash(x)  # (Counter's error for a value that has none)
        raise
    return counts


def mode(data):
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
    counts = _counts(data)
    if not counts:
        raise statistics.StatisticsError("no mode for empty data")
    return max(counts, key=counts.get)


def multimode(data):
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
    counts = _counts(data)
    if not counts:
        return []
    maxcount = max(counts.values())
    return [value for value, count in counts.items() if count == maxcount]


def quantiles(data, *, n=4, method="exclusive"):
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
        raise statistics.StatisticsError("n must be at least 1")
    data = sorted(data)
    ld = len(data)
    if ld < 2:
        if ld == 1:
            return data * (n - 1)
        raise statistics.StatisticsError("must have at least one data point")
    result = []
    if method == "inclusive":
        m = ld - 1
        for i in range(1, n):
            j, delta = divmod(i * m, n)
            result.append((data[j] * (n - delta) + data[j + 1] * delta) / n)
        return result
    if method == "exclusive":
        m = ld + 1
        for i in range(1, n):
            j = i * m // n                               # rescale i to m/n
            j = 1 if j < 1 else ld - 1 if j > ld - 1 else j  # clamp to 1 .. ld-1
            delta = i * m - j * n                        # exact integer math
            result.append((data[j - 1] * (n - delta) + data[j] * delta) / n)
        return result
    raise ValueError(f"Unknown method: {method!r}")


def variance(data, xbar=None):
    """Return the sample variance of data.

    data should be an iterable of Real-valued numbers, with at least two
    values. The optional argument xbar, if given, should be the mean of
    the data. If it is missing or None, the mean is automatically calculated.

    >>> data = [2.75, 1.75, 1.25, 0.25, 0.5, 1.25, 3.5]
    >>> variance(data)
    1.3720238095238095
    """
    T, n, d, count = _ss(data, xbar)
    if count < 2:
        raise statistics.StatisticsError("variance requires at least two data points")
    if d is None:
        return _convert(n / (count - 1), None, T)
    return _convert(n, d * (count - 1), T)


def pvariance(data, mu=None):
    """Return the population variance of ``data``.

    >>> data = [0.0, 0.25, 0.25, 1.25, 1.5, 1.75, 2.75, 3.25]
    >>> pvariance(data)
    1.25
    """
    T, n, d, count = _ss(data, mu)
    if count < 1:
        raise statistics.StatisticsError("pvariance requires at least one data point")
    if d is None:
        return _convert(n / count, None, T)
    return _convert(n, d * count, T)


def stdev(data, xbar=None):
    """Return the square root of the sample variance.

    >>> stdev([1.5, 2.5, 2.5, 2.75, 3.25, 4.75])
    1.0810874155219827
    """
    T, n, d, count = _ss(data, xbar)
    if count < 2:
        raise statistics.StatisticsError("stdev requires at least two data points")
    return _sqrt(n, d, count - 1, T)


def pstdev(data, mu=None):
    """Return the square root of the population variance.

    >>> pstdev([1.5, 2.5, 2.5, 2.75, 3.25, 4.75])
    0.986893273527251
    """
    T, n, d, count = _ss(data, mu)
    if count < 1:
        raise statistics.StatisticsError("pstdev requires at least one data point")
    return _sqrt(n, d, count, T)


def _sqrt(n, d, count, T):
    """The square root of n / d / count, correctly rounded"""
    if d is None:
        raise ValueError("inf or nan encountered in data")
    m = d * count
    g = math.gcd(n, m)
    n //= g
    m //= g
    if isinstance(T, type) and _named(T, "Decimal"):
        return _decimal_sqrt_of_frac(n, m, T)
    # 2 * 53 + 3 bits
    q = (n.bit_length() - m.bit_length() - 109) // 2
    if q >= 0:
        return float(_integer_sqrt_of_frac_rto(n, m << 2 * q) << q)
    return _integer_sqrt_of_frac_rto(n << -2 * q, m) / (1 << -q)


def _integer_sqrt_of_frac_rto(n, m):
    """Square root of n/m, rounded to the nearest integer using round-to-odd."""
    # https://bugs.python.org/msg407078
    a = math.isqrt(n // m)
    return a | (a * a * m != n)


def _decimal_sqrt_of_frac(n, m, Decimal):
    """Square root of n/m as a Decimal, correctly rounded."""
    # Premise:  For decimal, computing (n/m).sqrt() can be off
    #           by 1 ulp from the correctly rounded result.
    # Method:   Check the result, moving up or down a step if needed.
    if n <= 0:
        if not n:
            return Decimal("0.0")
        n, m = -n, -m
    root = (Decimal(n) / Decimal(m)).sqrt()
    nr, dr = root.as_integer_ratio()
    plus = root.next_plus()
    np, dp = plus.as_integer_ratio()
    # test: n / m > ((root + plus) / 2) ** 2
    if 4 * n * (dr * dp) ** 2 > m * (dr * np + dp * nr) ** 2:
        return plus
    minus = root.next_minus()
    nm, dm = minus.as_integer_ratio()
    # test: n / m < ((root + minus) / 2) ** 2
    if 4 * n * (dr * dm) ** 2 < m * (dr * nm + dm * nr) ** 2:
        return minus
    return root


def _real(x):
    """x as a float, as C code reads a number: an int, a float, or what has __float__ or __index__."""
    if isinstance(x, float):
        return x
    if isinstance(x, int) or hasattr(x, "__float__") or hasattr(x, "__index__"):
        return float(x)
    raise TypeError(f"must be real number, not {type(x).__name__}")


def _dot(p, q):
    """math.sumprod of ints and floats: the exact sum of the products, rounded once"""
    num = 0
    den = 1
    for i in range(len(p)):
        product = float(p[i]) * float(q[i])
        if math.isinf(product) or math.isnan(product):
            return math.fsum([_real(p[k]) * _real(q[k]) for k in range(len(p))])
        a, b = p[i].as_integer_ratio()
        c, d = q[i].as_integer_ratio()
        num, den = num * b * d + a * c * den, den * b * d
        g = math.gcd(num, den)
        num //= g
        den //= g
    return num / den


def fmean(data, weights=None):
    """Convert data to floats and compute the arithmetic mean.

    This runs faster than the mean() function and it always returns a float.
    If the input dataset is empty, it raises a StatisticsError.

    >>> fmean([3.5, 4.0, 5.25])
    4.25
    """
    if weights is None:
        values = [_real(x) for x in data]
        if not values:
            raise statistics.StatisticsError("fmean requires at least one data point")
        return math.fsum(values) / len(values)
    data = list(data)
    weights = list(weights)
    if len(data) != len(weights):
        raise statistics.StatisticsError("data and weights must be the same length")
    if all(isinstance(x, (int, float)) for x in data + weights):
        num = _dot(data, weights)
    else:
        num = 0
        for i in range(len(data)):
            num = num + data[i] * weights[i]
    den = math.fsum([_real(x) for x in weights])
    if not den:
        raise statistics.StatisticsError("sum of weights must be non-zero")
    return num / den


def geometric_mean(data):
    """Convert data to floats and compute the geometric mean.

    Raises a StatisticsError if the input dataset is empty
    or if it contains a negative value.

    Returns zero if the product of inputs is zero.

    >>> round(geometric_mean([54, 24, 36]), 9)
    36.0
    """
    n = 0
    found_zero = False
    logs = []
    for x in data:
        n += 1
        if x > 0.0 or math.isnan(_real(x)):
            logs.append(math.log(_real(x)))
        elif x == 0.0:
            found_zero = True
        else:
            raise statistics.StatisticsError("No negative inputs allowed", x)
    if not n:
        raise statistics.StatisticsError("Must have a non-empty dataset")
    total = math.fsum([_real(x) for x in logs])
    if math.isnan(total):
        return math.nan
    if found_zero:
        return math.nan if total == math.inf else 0.0
    return math.exp(total / n)


def median_grouped(data, interval=1.0):
    """Estimates the median for numeric data binned around the midpoints
    of consecutive, fixed-width intervals.
    """
    data = sorted(data)
    n = len(data)
    if not n:
        raise statistics.StatisticsError("no median for empty data")
    # the midpoint of the class interval, and where its values are in the data
    x = data[n // 2]
    i = 0
    while i < n and data[i] < x:
        i += 1
    j = i
    while j < n and not x < data[j]:
        j += 1
    try:
        interval = float(interval)
        x = float(x)
    except ValueError:
        raise TypeError("Value cannot be converted to a float")
    L = x - interval / 2.0  # the lower limit of the median interval
    return L + interval * (n / 2 - i) / (j - i)


def _sumprod(p, q):
    """math.sumprod: of ints an int, of ints and floats the exact sum rounded once, else the sum of the products"""
    if all(isinstance(x, int) for x in p) and all(isinstance(x, int) for x in q):
        total = 0
        for i in range(len(p)):
            total += p[i] * q[i]
        return total
    if all(isinstance(x, (int, float)) for x in p) and all(isinstance(x, (int, float)) for x in q):
        return _dot(p, q)
    total = 0
    for i in range(len(p)):
        total = total + p[i] * q[i]
    return total


def _mean_of(x, n):
    return math.fsum([_real(v) for v in x]) / n


def covariance(x, y, /):
    """Covariance

    Return the sample covariance of two inputs *x* and *y*. Covariance
    is a measure of the joint variability of two inputs.
    """
    n = len(x)
    if len(y) != n:
        raise statistics.StatisticsError("covariance requires that both inputs have same number of data points")
    if n < 2:
        raise statistics.StatisticsError("covariance requires at least two data points")
    xbar = _mean_of(x, n)
    ybar = _mean_of(y, n)
    return _sumprod([xi - xbar for xi in x], [yi - ybar for yi in y]) / (n - 1)


def _rank(data, start):
    """the ranks of the values, from start, ties averaged"""
    val_pos = sorted([(v, i) for i, v in enumerate(data)], key=lambda pair: pair[0])
    result = [0] * len(val_pos)
    i = 0
    while i < len(val_pos):
        j = i + 1
        while j < len(val_pos) and val_pos[j][0] == val_pos[i][0]:
            j += 1
        rank = start + i - 1 + (j - i + 1) / 2
        for k in range(i, j):
            result[val_pos[k][1]] = rank
        i = j
    return result


def _sqrtprod(x, y):
    """Return sqrt(x * y) computed with improved accuracy and without overflow/underflow."""
    h = math.sqrt(_real(x * y))
    if not math.isfinite(h):
        if math.isinf(h) and not math.isinf(_real(x)) and not math.isinf(_real(y)):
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
    d = _sumprod((x, h), (y, -h))
    return h + d / (2.0 * h)


def correlation(x, y, /, *, method="linear"):
    """Pearson's correlation coefficient

    Return the Pearson's correlation coefficient for two inputs, or with
    *method* "ranked" Spearman's rank correlation coefficient.
    """
    n = len(x)
    if len(y) != n:
        raise statistics.StatisticsError("correlation requires that both inputs have same number of data points")
    if n < 2:
        raise statistics.StatisticsError("correlation requires at least two data points")
    if method not in {"linear", "ranked"}:
        raise ValueError(f"Unknown method: {method!r}")
    if method == "ranked":
        start = (n - 1) / -2  # Center rankings around zero
        x = _rank(x, start)
        y = _rank(y, start)
    else:
        xbar = _mean_of(x, n)
        ybar = _mean_of(y, n)
        x = [xi - xbar for xi in x]
        y = [yi - ybar for yi in y]
    sxy = _sumprod(x, y)
    sxx = _sumprod(x, x)
    syy = _sumprod(y, y)
    try:
        return sxy / _sqrtprod(sxx, syy)
    except ZeroDivisionError:
        raise statistics.StatisticsError("at least one of the inputs is constant")


def linear_regression(x, y, /, *, proportional=False):
    """Slope and intercept for simple linear regression.

    Return the slope and intercept of simple linear regression
    parameters estimated using ordinary least squares. If
    *proportional* is true, the line is fitted through the origin.
    """
    n = len(x)
    if len(y) != n:
        raise statistics.StatisticsError("linear regression requires that both inputs have same number of data points")
    if n < 2:
        raise statistics.StatisticsError("linear regression requires at least two data points")
    xbar = ybar = 0.0
    if not proportional:
        xbar = _mean_of(x, n)
        ybar = _mean_of(y, n)
        x = [xi - xbar for xi in x]  # List because used three times below
        y = [yi - ybar for yi in y]
    sxy = _sumprod(x, y) + 0.0  # Add zero to coerce result to a float
    sxx = _sumprod(x, x)
    try:
        slope = sxy / sxx  # equivalent to:  covariance(x, y) / variance(x)
    except ZeroDivisionError:
        raise statistics.StatisticsError("x is constant")
    intercept = 0.0 if proportional else ybar - slope * xbar
    return statistics.LinearRegression(slope, intercept)
