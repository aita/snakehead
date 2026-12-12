# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""math: CPython 3.14's math module on floats and ints.

The float functions are libm's (the runtime's snakehead::math, declared here with @cpp): libm
differences are accepted environment differences. Their errors are CPython's: a ValueError for
a domain error (with 3.14's message, `expected a positive input`), an OverflowError for a result
too large, as mathmodule.c raises them. hypot() and dist() are CPython's vector_norm; fsum() is
its exact sum (Shewchuk's partials, then its rounding correction).

The int functions (factorial, gcd, lcm, isqrt, comb, perm) are written here, with CPython's
argument checks. Snakehead's ints are 64-bit: a result past that wraps modulo 2**64, as int
arithmetic does, where CPython gives a larger int (SPEC.md 8.1 items 11 and 20). An int passed where a float is
taken is converted, as CPython converts it. Not yet: prod() and sumprod() (a result whose type
depends on the arguments': int or float).

Adapted from CPython 3.14's Modules/mathmodule.c: fsum() (math_fsum, after Shewchuk and Raymond
Hettinger's msum recipe), isqrt() (math_isqrt, Mark Dickinson's algorithm), isclose()
(math_isclose_impl), degrees() and radians() (math_degrees_impl, math_radians_impl, with their
constants) and the argument checks and messages of the int functions. Copyright (c) 2001 Python
Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: Snakehead
(typed Python) instead of C; fsum's partials in a list and its special values summed as
CPython does; isqrt's loop over 64-bit ints, its last test without squaring; the int functions on
64-bit ints (factorial, comb and perm by plain products).
"""

from collections.abc import Iterable
from typing import Final, overload

from snakehead import cpp

__all__ = [
    "acos", "acosh", "asin", "asinh", "atan", "atan2", "atanh", "cbrt", "ceil", "comb", "copysign",
    "cos", "cosh", "degrees", "dist", "e", "erf", "erfc", "exp", "exp2", "expm1", "fabs", "factorial",
    "floor", "fma", "fmod", "frexp", "fsum", "gamma", "gcd", "hypot", "inf", "isclose", "isfinite",
    "isinf", "isnan", "isqrt", "lcm", "ldexp", "lgamma", "log", "log10", "log1p", "log2", "modf",
    "nan", "nextafter", "perm", "pi", "pow", "radians", "remainder", "sin", "sinh", "sqrt", "tan",
    "tanh", "tau", "trunc", "ulp",
]

pi: Final = 3.141592653589793
e: Final = 2.718281828459045
tau: Final = 6.283185307179586
inf: Final = float("inf")
nan: Final = float("nan")


# -- power and logarithmic functions --------------------------------------------------------


@cpp("snakehead::math::sqrt", pure=True)
def sqrt(x: float, /) -> float:
    """The square root of x."""
    ...


@cpp("snakehead::math::cbrt", pure=True)
def cbrt(x: float, /) -> float:
    """The cube root of x."""
    ...


@cpp("snakehead::math::exp", pure=True)
def exp(x: float, /) -> float:
    """e raised to the power x."""
    ...


@cpp("snakehead::math::exp2", pure=True)
def exp2(x: float, /) -> float:
    """2 raised to the power x."""
    ...


@cpp("snakehead::math::expm1", pure=True)
def expm1(x: float, /) -> float:
    """exp(x) - 1, accurate for a small x."""
    ...


@cpp("snakehead::math::log", pure=True)
def _log(x: float, /) -> float: ...


def _ln(x: int | float) -> float:
    """The natural logarithm of x; an int not above zero is CPython's domain error, whose message
    (for an int) does not name the value, where a float's does."""
    if isinstance(x, int):
        if x <= 0:
            raise ValueError("expected a positive input")
        return _log(float(x))
    return _log(x)


# the int forms first (an int is converted to a float otherwise, and the message names it)
@overload
def log(x: int, /) -> float: ...
@overload
def log(x: float, /) -> float: ...
@overload
def log(x: int, base: int, /) -> float: ...
@overload
def log(x: int, base: float, /) -> float: ...
@overload
def log(x: float, base: int, /) -> float: ...
@overload
def log(x: float, base: float, /) -> float: ...
def log(x: int | float, base: int | float | None = None, /) -> float:
    """The natural logarithm of x, or the logarithm of x to the base."""
    if base is None:
        return _ln(x)
    return _ln(x) / _ln(base)


@cpp("snakehead::math::log2", pure=True)
def log2(x: float, /) -> float:
    """The base 2 logarithm of x."""
    ...


@cpp("snakehead::math::log10", pure=True)
def log10(x: float, /) -> float:
    """The base 10 logarithm of x."""
    ...


@cpp("snakehead::math::log1p", pure=True)
def log1p(x: float, /) -> float:
    """The natural logarithm of 1 + x, accurate for an x near zero."""
    ...


@cpp("snakehead::math::pow", pure=True)
def pow(x: float, y: float, /) -> float:
    """x raised to the power y, as floats."""
    ...


# -- trigonometric and hyperbolic functions -------------------------------------------------


@cpp("snakehead::math::sin", pure=True)
def sin(x: float, /) -> float:
    """The sine of x radians."""
    ...


@cpp("snakehead::math::cos", pure=True)
def cos(x: float, /) -> float:
    """The cosine of x radians."""
    ...


@cpp("snakehead::math::tan", pure=True)
def tan(x: float, /) -> float:
    """The tangent of x radians."""
    ...


@cpp("snakehead::math::asin", pure=True)
def asin(x: float, /) -> float:
    """The arc sine of x, in radians."""
    ...


@cpp("snakehead::math::acos", pure=True)
def acos(x: float, /) -> float:
    """The arc cosine of x, in radians."""
    ...


@cpp("snakehead::math::atan", pure=True)
def atan(x: float, /) -> float:
    """The arc tangent of x, in radians."""
    ...


@cpp("snakehead::math::atan2", raises=False, pure=True)
def atan2(y: float, x: float, /) -> float:
    """The arc tangent of y / x, in radians, in the quadrant of the point (x, y)."""
    ...


@cpp("snakehead::math::sinh", pure=True)
def sinh(x: float, /) -> float:
    """The hyperbolic sine of x."""
    ...


@cpp("snakehead::math::cosh", pure=True)
def cosh(x: float, /) -> float:
    """The hyperbolic cosine of x."""
    ...


@cpp("snakehead::math::tanh", pure=True)
def tanh(x: float, /) -> float:
    """The hyperbolic tangent of x."""
    ...


@cpp("snakehead::math::asinh", pure=True)
def asinh(x: float, /) -> float:
    """The inverse hyperbolic sine of x."""
    ...


@cpp("snakehead::math::acosh", pure=True)
def acosh(x: float, /) -> float:
    """The inverse hyperbolic cosine of x."""
    ...


@cpp("snakehead::math::atanh", pure=True)
def atanh(x: float, /) -> float:
    """The inverse hyperbolic tangent of x."""
    ...


# radians per degree and degrees per radian, as mathmodule.c computes them
_DEG_TO_RAD: Final = pi / 180.0
_RAD_TO_DEG: Final = 180.0 / pi


def degrees(x: float, /) -> float:
    """x radians in degrees."""
    return x * _RAD_TO_DEG


def radians(x: float, /) -> float:
    """x degrees in radians."""
    return x * _DEG_TO_RAD


def hypot(*coordinates: float) -> float:
    """The Euclidean distance of the point from the origin."""
    vec: list[float] = []
    biggest = 0.0
    found_nan = False
    for c in coordinates:
        x = fabs(c)
        vec.append(x)
        found_nan = found_nan or isnan(x)
        if x > biggest:
            biggest = x
    return _vector_norm(vec, biggest, found_nan)


def dist(p: Iterable[float], q: Iterable[float], /) -> float:
    """The Euclidean distance between the points p and q, of one dimension each."""
    ps = list(p)
    qs = list(q)
    if len(ps) != len(qs):
        raise ValueError("both points must have the same number of dimensions")
    vec: list[float] = []
    biggest = 0.0
    found_nan = False
    for i in range(len(ps)):
        x = fabs(ps[i] - qs[i])
        vec.append(x)
        found_nan = found_nan or isnan(x)
        if x > biggest:
            biggest = x
    return _vector_norm(vec, biggest, found_nan)


@cpp("snakehead::math::vector_norm", raises=False, pure=True)
def _vector_norm(vec: list[float], biggest: float, found_nan: bool, /) -> float: ...


# -- special functions ---------------------------------------------------------------------


@cpp("snakehead::math::erf", raises=False, pure=True)
def erf(x: float, /) -> float:
    """The error function at x."""
    ...


@cpp("snakehead::math::erfc", raises=False, pure=True)
def erfc(x: float, /) -> float:
    """The complementary error function at x."""
    ...


@cpp("snakehead::math::gamma", pure=True)
def gamma(x: float, /) -> float:
    """The gamma function at x."""
    ...


@cpp("snakehead::math::lgamma", pure=True)
def lgamma(x: float, /) -> float:
    """The natural logarithm of the absolute value of the gamma function at x."""
    ...


# -- floating point arithmetic and manipulation ---------------------------------------------


@cpp("snakehead::math::floor", pure=True)
def _floor(x: float, /) -> int: ...


@cpp("snakehead::math::ceil", pure=True)
def _ceil(x: float, /) -> int: ...


@cpp("snakehead::math::trunc", pure=True)
def _trunc(x: float, /) -> int: ...


# The int overload comes before the float one, in every pair below: overloads are tried in
# order, as mypy does, and an int is a float to the checker (an int argument is accepted where a
# float is), so a float overload first would take every int and the int overload would never be
# chosen: floor(10**18 + 1) would convert to a float and round.
@overload
def floor(x: int, /) -> int: ...
@overload
def floor(x: float, /) -> int: ...
def floor(x: int | float, /) -> int:
    """The largest int not above x."""
    if isinstance(x, int):
        return x
    return _floor(x)


@overload
def ceil(x: int, /) -> int: ...
@overload
def ceil(x: float, /) -> int: ...
def ceil(x: int | float, /) -> int:
    """The smallest int not below x."""
    if isinstance(x, int):
        return x
    return _ceil(x)


@overload
def trunc(x: int, /) -> int: ...
@overload
def trunc(x: float, /) -> int: ...
def trunc(x: int | float, /) -> int:
    """x without its fractional part, toward zero."""
    if isinstance(x, int):
        return x
    return _trunc(x)


@cpp("snakehead::math::fabs", raises=False, pure=True)
def fabs(x: float, /) -> float:
    """The absolute value of x, a float."""
    ...


@cpp("snakehead::math::copysign", raises=False, pure=True)
def copysign(x: float, y: float, /) -> float:
    """The magnitude of x with the sign of y."""
    ...


@cpp("snakehead::math::fmod", pure=True)
def fmod(x: float, y: float, /) -> float:
    """C's fmod(x, y): the remainder of x / y with the sign of x."""
    ...


@cpp("snakehead::math::remainder", pure=True)
def remainder(x: float, y: float, /) -> float:
    """IEEE 754's remainder of x / y: x - n * y, n the integer nearest x / y."""
    ...


@cpp("snakehead::math::fma", pure=True)
def fma(x: float, y: float, z: float, /) -> float:
    """x * y + z, rounded once."""
    ...


@cpp("snakehead::math::ldexp", pure=True)
def ldexp(x: float, i: int, /) -> float:
    """x * (2 ** i)."""
    ...


@cpp("snakehead::math::frexp_mantissa", raises=False, pure=True)
def _frexp_mantissa(x: float, /) -> float: ...


@cpp("snakehead::math::frexp_exponent", raises=False, pure=True)
def _frexp_exponent(x: float, /) -> int: ...


def frexp(x: float, /) -> tuple[float, int]:
    """(m, e) with x == m * 2 ** e and 0.5 <= abs(m) < 1; (x, 0) for a zero, an infinity, a nan."""
    return (_frexp_mantissa(x), _frexp_exponent(x))


@cpp("snakehead::math::modf_fraction", raises=False, pure=True)
def _modf_fraction(x: float, /) -> float: ...


@cpp("snakehead::math::modf_integer", raises=False, pure=True)
def _modf_integer(x: float, /) -> float: ...


def modf(x: float, /) -> tuple[float, float]:
    """The fractional and the integer part of x, both with the sign of x."""
    return (_modf_fraction(x), _modf_integer(x))


@cpp("snakehead::math::nextafter", raises=False, pure=True)
def _nextafter(x: float, y: float, /) -> float: ...


@cpp("snakehead::math::nextafter_steps", pure=True)
def _nextafter_steps(x: float, y: float, steps: int, /) -> float: ...


def nextafter(x: float, y: float, /, *, steps: int | None = None) -> float:
    """The float after x toward y (steps of them)."""
    if steps is None:
        return _nextafter(x, y)
    return _nextafter_steps(x, y, steps)


@cpp("snakehead::math::ulp", raises=False, pure=True)
def ulp(x: float, /) -> float:
    """The value of the least significant bit of x."""
    ...


@cpp("snakehead::math::isnan", raises=False, pure=True)
def isnan(x: float, /) -> bool:
    """Whether x is a nan."""
    ...


@cpp("snakehead::math::isinf", raises=False, pure=True)
def isinf(x: float, /) -> bool:
    """Whether x is an infinity."""
    ...


@cpp("snakehead::math::isfinite", raises=False, pure=True)
def isfinite(x: float, /) -> bool:
    """Whether x is neither an infinity nor a nan."""
    ...


def isclose(a: float, b: float, *, rel_tol: float = 1e-09, abs_tol: float = 0.0) -> bool:
    """Whether a and b are close: within rel_tol of the larger, or within abs_tol."""
    if rel_tol < 0.0 or abs_tol < 0.0:
        raise ValueError("tolerances must be non-negative")
    if a == b:
        return True
    if isinf(a) or isinf(b):
        return False
    diff = fabs(b - a)
    return diff <= fabs(rel_tol * b) or diff <= fabs(rel_tol * a) or diff <= abs_tol


def fsum(seq: Iterable[float], /) -> float:
    """The sum of the floats, exact until its one rounding (CPython's math_fsum)."""
    partials: list[float] = []
    special_sum = 0.0
    inf_sum = 0.0
    for item in seq:
        x = item
        xsave = x
        i = 0
        for j in range(len(partials)):
            y = partials[j]
            if fabs(x) < fabs(y):
                x, y = y, x
            hi = x + y
            yr = hi - x
            lo = y - yr
            if lo != 0.0:
                partials[i] = lo
                i += 1
            x = hi
        n = i
        if x != 0.0:
            if not isfinite(x):
                # an infinity or a nan among the floats, or an intermediate overflow
                if isfinite(xsave):
                    raise OverflowError("intermediate overflow in fsum")
                if isinf(xsave):
                    inf_sum += xsave
                special_sum += xsave
                n = 0
            else:
                if n < len(partials):
                    partials[n] = x
                else:
                    partials.append(x)
                n += 1
        del partials[n:]
    if special_sum != 0.0:
        if isnan(inf_sum):
            raise ValueError("-inf + inf in fsum")
        return special_sum
    n = len(partials)
    hi = 0.0
    if n > 0:
        n -= 1
        hi = partials[n]
        lo = 0.0
        # sum the partials from the top, stopping when the sum becomes inexact
        while n > 0:
            x = hi
            n -= 1
            y = partials[n]
            hi = x + y
            yr = hi - x
            lo = y - yr
            if lo != 0.0:
                break
        # half-way cases are rounded to even, as if the rest of the partials were summed exactly
        if n > 0 and ((lo < 0.0 and partials[n - 1] < 0.0) or (lo > 0.0 and partials[n - 1] > 0.0)):
            y = lo * 2.0
            x = hi + y
            yr = x - hi
            if y == yr:
                hi = x
    return hi


# -- number-theoretic functions -------------------------------------------------------------


def factorial(n: int, /) -> int:
    """n!: 1 * 2 * ... * n."""
    if n < 0:
        raise ValueError("factorial() not defined for negative values")
    r = 1
    for i in range(2, n + 1):
        r *= i
    return r


def gcd(*integers: int) -> int:
    """The greatest common divisor of the integers (0 for none, or all zero)."""
    # Euclid's steps on the signed values (Python's % keeps them in range), abs() at the end
    # only: abs(-2**63) passes 64 bits (it wraps), gcd(-2**63, 6) does not
    g = 0
    for a in integers:
        while a != 0:
            g, a = a, g % a
    return abs(g)


def lcm(*integers: int) -> int:
    """The least common multiple of the integers (1 for none, 0 if one is zero)."""
    # a zero anywhere gives 0 before any abs(): lcm(-2**63, 0) is 0, not a wrapped value
    for a in integers:
        if a == 0:
            return 0
    # |r| // g * |a|: the division first, on a value that has not wrapped, then the signs, then
    # the product, which wraps modulo 2**64 as CPython's value would (SPEC.md 8.1 item 11); past
    # 64 bits a further argument divides a wrapped value, and only two arguments are exact
    r = 1
    for a in integers:
        q = r // gcd(r, a)
        r = (-q if q < 0 else q) * abs(a)
    return r


def _bit_length(n: int) -> int:
    """n.bit_length() of an n >= 0."""
    bits = 0
    while n != 0:
        n >>= 1
        bits += 1
    return bits


def isqrt(n: int, /) -> int:
    """The integer square root of n: the largest a with a * a <= n."""
    if n < 0:
        raise ValueError("isqrt() argument must be nonnegative")
    if n == 0:
        return 0
    c = (_bit_length(n) - 1) // 2
    a = 1
    d = 0
    for s in reversed(range(_bit_length(c))):
        prev = d
        d = c >> s
        a = (a << d - prev - 1) + (n >> 2 * c - prev - d + 1) // a
    # a * a > n, without a * a, which could pass 64 bits
    return a - 1 if a > n // a else a


def comb(n: int, k: int, /) -> int:
    """The number of ways to choose k items of n, without order: n! / (k! * (n - k)!)."""
    if n < 0:
        raise ValueError("n must be a non-negative integer")
    if k < 0:
        raise ValueError("k must be a non-negative integer")
    if k > n:
        return 0
    k = min(k, n - k)
    # (n - k + 1) * ... * n / k!, with no division of a product: each prime p <= k is taken
    # out of the factors as often as k! holds it (Legendre's formula), then the factors are
    # multiplied, so that a result past 64 bits is CPython's value wrapped modulo 2**64
    # (SPEC.md 8.1 item 11)
    factors = [n - k + j for j in range(1, k + 1)]
    composite = [False] * (k + 1)
    first = n - k + 1
    for p in range(2, k + 1):
        if composite[p]:
            continue
        m = 2 * p
        while m <= k:
            composite[m] = True
            m += p
        e = 0
        q = k
        while q > 0:
            q //= p
            e += q
        j = (p - first % p) % p   # the first factor p divides; then every p-th
        while e > 0:
            while e > 0 and factors[j] % p == 0:
                factors[j] //= p
                e -= 1
            j += p
    r = 1
    for f in factors:
        r *= f
    return r


def perm(n: int, k: int | None = None, /) -> int:
    """The number of ways to choose k items of n, in order: n! / (n - k)! (n! without k)."""
    if k is None:
        return factorial(n)
    if n < 0:
        raise ValueError("n must be a non-negative integer")
    if k < 0:
        raise ValueError("k must be a non-negative integer")
    if k > n:
        return 0
    # n * (n - 1) * ... * (n - k + 1), without n + 1, which could pass 64 bits
    r = 1
    for i in range(k):
        r *= n - i
    return r
