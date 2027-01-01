# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""math: CPython 3.14's math module on floats and ints.

The float functions are libm's (the runtime's snakehead::math, declared here with @cpp): libm
differences are accepted environment differences. Their errors are CPython's: a ValueError for
a domain error (with 3.14's message, `expected a positive input`), an OverflowError for a result
too large, as mathmodule.c raises them. hypot() and dist() are CPython's vector_norm; fsum() is
its exact sum (Shewchuk's partials, then its rounding correction).

The int functions (factorial, gcd, lcm, isqrt, comb, perm) are written here, with CPython's
argument checks and results. With an int of a fixed size (int in [build]) a result past it wraps, as int
arithmetic does there (SPEC.md 8.1 items 11 and 20). An int passed where a float is
taken is converted, as CPython converts it. prod() gives what its items are: of no floats 1.0, where
CPython gives the int 1. Not yet: sumprod() (a result whose type depends on the arguments': int or float).

Adapted from CPython 3.14's Modules/mathmodule.c: fsum() (math_fsum, after Shewchuk and Raymond
Hettinger's msum recipe), isqrt() (math_isqrt, Mark Dickinson's algorithm), isclose()
(math_isclose_impl), degrees() and radians() (math_degrees_impl, math_radians_impl, with their
constants), the argument checks and messages of the int functions, and the functions'
docstrings. Copyright (c) 2001 Python
Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: Snakehead
(typed Python) instead of C; fsum's partials in a list and its special values summed as
CPython does; isqrt's loop over 64-bit ints, its last test without squaring; the int functions on
64-bit ints (factorial, comb and perm by plain products).
"""

from collections.abc import Iterable
from typing import Final, overload

from snakehead.pragma import cpp

__all__ = [
    "acos", "acosh", "asin", "asinh", "atan", "atan2", "atanh", "cbrt", "ceil", "comb", "copysign",
    "cos", "cosh", "degrees", "dist", "e", "erf", "erfc", "exp", "exp2", "expm1", "fabs", "factorial",
    "floor", "fma", "fmod", "frexp", "fsum", "gamma", "gcd", "hypot", "inf", "isclose", "isfinite",
    "isinf", "isnan", "isqrt", "lcm", "ldexp", "lgamma", "log", "log10", "log1p", "log2", "modf",
    "nan", "nextafter", "perm", "pi", "pow", "prod", "radians", "remainder", "sin", "sinh", "sqrt", "tan",
    "tanh", "tau", "trunc", "ulp",
]

pi: Final = 3.141592653589793
e: Final = 2.718281828459045
tau: Final = 6.283185307179586
inf: Final = float("inf")
nan: Final = float("nan")


# -- power and logarithmic functions --------------------------------------------------------


@cpp("snakehead::math::sqrt", pure=True, allocates=None)
def sqrt(x: float, /) -> float:
    """Return the square root of x."""
    ...


@cpp("snakehead::math::cbrt", pure=True, allocates=None)
def cbrt(x: float, /) -> float:
    """Return the cube root of x."""
    ...


@cpp("snakehead::math::exp", pure=True, allocates=None)
def exp(x: float, /) -> float:
    """Return e raised to the power of x."""
    ...


@cpp("snakehead::math::exp2", pure=True, allocates=None)
def exp2(x: float, /) -> float:
    """Return 2 raised to the power of x."""
    ...


@cpp("snakehead::math::expm1", pure=True, allocates=None)
def expm1(x: float, /) -> float:
    """Return exp(x)-1.

    This function avoids the loss of precision involved in the direct evaluation of exp(x)-1 for small x.
    """
    ...


@cpp("snakehead::math::log", pure=True, allocates=None)
def _log(x: float, /) -> float: ...


def _ln(x: int | float) -> float:
    """The natural logarithm of x; an int not above zero is CPython's domain error, whose message
    (for an int) does not name the value, where a float's does."""
    if isinstance(x, int):
        return _log_int(x, 0)
    return _log(x)


@cpp("snakehead::math::log2", pure=True, allocates=None)
def _log2(x: float, /) -> float: ...


@cpp("snakehead::math::log10", pure=True, allocates=None)
def _log10(x: float, /) -> float: ...


def _log_by(x: float, which: int) -> float:
    """The natural logarithm of x (which 0), its base 2 (1) or base 10 one (2)."""
    return _log(x) if which == 0 else _log2(x) if which == 1 else _log10(x)


def _log_int(x: int, which: int) -> float:
    """The logarithm of an int of any size (mathmodule.c's loghelper): of one no float holds, that
    of its 64 leading bits, as m * 2**e with m from 0.5 to 1, and e times that of 2."""
    if x <= 0:
        raise ValueError("expected a positive input")
    e = _bit_length(x)
    if e <= 1023 or (e == 1024 and x >> 970 < 2**54 - 1):
        return _log_by(float(x), which)
    m = x >> (e - 64)
    if m << (e - 64) != x:
        m |= 1   # (what is cut off, for the rounding of float(m))
    return _log_by(float(m) / 2.0**64, which) + _log_by(2.0, which) * float(e)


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
    """log(x, [base=math.e])
    Return the logarithm of x to the given base.

    If the base is not specified, returns the natural logarithm (base e) of x.
    """
    if base is None:
        return _ln(x)
    return _ln(x) / _ln(base)


@overload
def log2(x: int, /) -> float: ...
@overload
def log2(x: float, /) -> float: ...
def log2(x: int | float, /) -> float:
    """Return the base 2 logarithm of x."""
    if isinstance(x, int):
        return _log_int(x, 1)
    return _log2(x)


@overload
def log10(x: int, /) -> float: ...
@overload
def log10(x: float, /) -> float: ...
def log10(x: int | float, /) -> float:
    """Return the base 10 logarithm of x."""
    if isinstance(x, int):
        return _log_int(x, 2)
    return _log10(x)


@cpp("snakehead::math::log1p", pure=True, allocates=None)
def log1p(x: float, /) -> float:
    """Return the natural logarithm of 1+x (base e).

    The result is computed in a way which is accurate for x near zero.
    """
    ...


@cpp("snakehead::math::pow", pure=True, allocates=None)
def pow(x: float, y: float, /) -> float:
    """Return x**y (x to the power of y)."""
    ...


# -- trigonometric and hyperbolic functions -------------------------------------------------


@cpp("snakehead::math::sin", pure=True, allocates=None)
def sin(x: float, /) -> float:
    """Return the sine of x (measured in radians)."""
    ...


@cpp("snakehead::math::cos", pure=True, allocates=None)
def cos(x: float, /) -> float:
    """Return the cosine of x (measured in radians)."""
    ...


@cpp("snakehead::math::tan", pure=True, allocates=None)
def tan(x: float, /) -> float:
    """Return the tangent of x (measured in radians)."""
    ...


@cpp("snakehead::math::asin", pure=True, allocates=None)
def asin(x: float, /) -> float:
    """Return the arc sine (measured in radians) of x.

    The result is between -pi/2 and pi/2.
    """
    ...


@cpp("snakehead::math::acos", pure=True, allocates=None)
def acos(x: float, /) -> float:
    """Return the arc cosine (measured in radians) of x.

    The result is between 0 and pi.
    """
    ...


@cpp("snakehead::math::atan", pure=True, allocates=None)
def atan(x: float, /) -> float:
    """Return the arc tangent (measured in radians) of x.

    The result is between -pi/2 and pi/2.
    """
    ...


@cpp("snakehead::math::atan2", raises=False, pure=True, allocates=None)
def atan2(y: float, x: float, /) -> float:
    """Return the arc tangent (measured in radians) of y/x.

    Unlike atan(y/x), the signs of both x and y are considered.
    """
    ...


@cpp("snakehead::math::sinh", pure=True, allocates=None)
def sinh(x: float, /) -> float:
    """Return the hyperbolic sine of x."""
    ...


@cpp("snakehead::math::cosh", pure=True, allocates=None)
def cosh(x: float, /) -> float:
    """Return the hyperbolic cosine of x."""
    ...


@cpp("snakehead::math::tanh", pure=True, allocates=None)
def tanh(x: float, /) -> float:
    """Return the hyperbolic tangent of x."""
    ...


@cpp("snakehead::math::asinh", pure=True, allocates=None)
def asinh(x: float, /) -> float:
    """Return the inverse hyperbolic sine of x."""
    ...


@cpp("snakehead::math::acosh", pure=True, allocates=None)
def acosh(x: float, /) -> float:
    """Return the inverse hyperbolic cosine of x."""
    ...


@cpp("snakehead::math::atanh", pure=True, allocates=None)
def atanh(x: float, /) -> float:
    """Return the inverse hyperbolic tangent of x."""
    ...


# radians per degree and degrees per radian, as mathmodule.c computes them
_DEG_TO_RAD: Final = pi / 180.0
_RAD_TO_DEG: Final = 180.0 / pi


def degrees(x: float, /) -> float:
    """Convert angle x from radians to degrees."""
    return x * _RAD_TO_DEG


def radians(x: float, /) -> float:
    """Convert angle x from degrees to radians."""
    return x * _DEG_TO_RAD


def hypot(*coordinates: float) -> float:
    """Multidimensional Euclidean distance from the origin to a point.

    Roughly equivalent to:
        sqrt(sum(x**2 for x in coordinates))

    For a two dimensional point (x, y), gives the hypotenuse
    using the Pythagorean theorem:  sqrt(x*x + y*y).

    For example, the hypotenuse of a 3/4/5 right triangle is:

        >>> hypot(3.0, 4.0)
        5.0
    """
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
    """Return the Euclidean distance between two points p and q.

    The points should be specified as sequences (or iterables) of
    coordinates.  Both inputs must have the same dimension.

    Roughly equivalent to:
        sqrt(sum((px - qx) ** 2.0 for px, qx in zip(p, q)))
    """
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


@cpp("snakehead::math::vector_norm", raises=False, pure=True, allocates=None)
def _vector_norm(vec: list[float], biggest: float, found_nan: bool, /) -> float: ...


# -- special functions ---------------------------------------------------------------------


@cpp("snakehead::math::erf", raises=False, pure=True, allocates=None)
def erf(x: float, /) -> float:
    """Error function at x."""
    ...


@cpp("snakehead::math::erfc", raises=False, pure=True, allocates=None)
def erfc(x: float, /) -> float:
    """Complementary error function at x."""
    ...


@cpp("snakehead::math::gamma", pure=True, allocates=None)
def gamma(x: float, /) -> float:
    """Gamma function at x."""
    ...


@cpp("snakehead::math::lgamma", pure=True, allocates=None)
def lgamma(x: float, /) -> float:
    """Natural logarithm of absolute value of Gamma function at x."""
    ...


# -- floating point arithmetic and manipulation ---------------------------------------------


@cpp("snakehead::math::floor", pure=True, allocates=None)
def _floor(x: float, /) -> int: ...


@cpp("snakehead::math::ceil", pure=True, allocates=None)
def _ceil(x: float, /) -> int: ...


@cpp("snakehead::math::trunc", pure=True, allocates=None)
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
    """Return the floor of x as an Integral.

    This is the largest integer <= x.
    """
    if isinstance(x, int):
        return x
    return _floor(x)


@overload
def ceil(x: int, /) -> int: ...
@overload
def ceil(x: float, /) -> int: ...
def ceil(x: int | float, /) -> int:
    """Return the ceiling of x as an Integral.

    This is the smallest integer >= x.
    """
    if isinstance(x, int):
        return x
    return _ceil(x)


@overload
def trunc(x: int, /) -> int: ...
@overload
def trunc(x: float, /) -> int: ...
def trunc(x: int | float, /) -> int:
    """Truncates the Real x to the nearest Integral toward 0.

    Uses the __trunc__ magic method.
    """
    if isinstance(x, int):
        return x
    return _trunc(x)


@cpp("snakehead::math::fabs", raises=False, pure=True, allocates=None)
def fabs(x: float, /) -> float:
    """Return the absolute value of the float x."""
    ...


@cpp("snakehead::math::copysign", raises=False, pure=True, allocates=None)
def copysign(x: float, y: float, /) -> float:
    """Return a float with the magnitude (absolute value) of x but the sign of y.

    On platforms that support signed zeros, copysign(1.0, -0.0)
    returns -1.0.
    """
    ...


@cpp("snakehead::math::fmod", pure=True, allocates=None)
def fmod(x: float, y: float, /) -> float:
    """Return fmod(x, y), according to platform C.

    x % y may differ.
    """
    ...


@cpp("snakehead::math::remainder", pure=True, allocates=None)
def remainder(x: float, y: float, /) -> float:
    """Difference between x and the closest integer multiple of y.

    Return x - n*y where n*y is the closest integer multiple of y.
    In the case where x is exactly halfway between two multiples of
    y, the nearest even value of n is used. The result is always exact.
    """
    ...


@cpp("snakehead::math::fma", pure=True, allocates=None)
def fma(x: float, y: float, z: float, /) -> float:
    """Fused multiply-add operation.

    Compute (x * y) + z with a single round.
    """
    ...


@cpp("snakehead::math::ldexp", pure=True, allocates=None)
def ldexp(x: float, i: int, /) -> float:
    """Return x * (2**i).

    This is essentially the inverse of frexp().
    """
    ...


@cpp("snakehead::math::frexp_mantissa", raises=False, pure=True, allocates=None)
def _frexp_mantissa(x: float, /) -> float: ...


@cpp("snakehead::math::frexp_exponent", raises=False, pure=True, allocates=None)
def _frexp_exponent(x: float, /) -> int: ...


def frexp(x: float, /) -> tuple[float, int]:
    """Return the mantissa and exponent of x, as pair (m, e).

    m is a float and e is an int, such that x = m * 2.**e.
    If x is 0, m and e are both 0.  Else 0.5 <= abs(m) < 1.0.
    """
    return (_frexp_mantissa(x), _frexp_exponent(x))


@cpp("snakehead::math::modf_fraction", raises=False, pure=True, allocates=None)
def _modf_fraction(x: float, /) -> float: ...


@cpp("snakehead::math::modf_integer", raises=False, pure=True, allocates=None)
def _modf_integer(x: float, /) -> float: ...


def modf(x: float, /) -> tuple[float, float]:
    """Return the fractional and integer parts of x.

    Both results carry the sign of x and are floats.
    """
    return (_modf_fraction(x), _modf_integer(x))


@cpp("snakehead::math::nextafter", raises=False, pure=True, allocates=None)
def _nextafter(x: float, y: float, /) -> float: ...


@cpp("snakehead::math::nextafter_steps", pure=True, allocates=None)
def _nextafter_steps(x: float, y: float, steps: int, /) -> float: ...


def nextafter(x: float, y: float, /, *, steps: int | None = None) -> float:
    """Return the floating-point value the given number of steps after x towards y.

    If steps is not specified or is None, it defaults to 1.

    Raises a TypeError, if x or y is not a double, or if steps is not an integer.
    Raises ValueError if steps is negative.
    """
    if steps is None:
        return _nextafter(x, y)
    return _nextafter_steps(x, y, steps)


@cpp("snakehead::math::ulp", raises=False, pure=True, allocates=None)
def ulp(x: float, /) -> float:
    """Return the value of the least significant bit of the float x."""
    ...


@cpp("snakehead::math::isnan", raises=False, pure=True, allocates=None)
def isnan(x: float, /) -> bool:
    """Return True if x is a NaN (not a number), and False otherwise."""
    ...


@cpp("snakehead::math::isinf", raises=False, pure=True, allocates=None)
def isinf(x: float, /) -> bool:
    """Return True if x is a positive or negative infinity, and False otherwise."""
    ...


@cpp("snakehead::math::isfinite", raises=False, pure=True, allocates=None)
def isfinite(x: float, /) -> bool:
    """Return True if x is neither an infinity nor a NaN, and False otherwise."""
    ...


def isclose(a: float, b: float, *, rel_tol: float = 1e-09, abs_tol: float = 0.0) -> bool:
    """Determine whether two floating-point numbers are close in value.

      rel_tol
        maximum difference for being considered "close", relative to the
        magnitude of the input values
      abs_tol
        maximum difference for being considered "close", regardless of the
        magnitude of the input values

    Return True if a is close in value to b, and False otherwise.

    For the values to be considered close, the difference between them
    must be smaller than at least one of the tolerances.

    -inf, inf and NaN behave similarly to the IEEE 754 Standard.  That
    is, NaN is not close to anything, even itself.  inf and -inf are
    only close to themselves.
    """
    if rel_tol < 0.0 or abs_tol < 0.0:
        raise ValueError("tolerances must be non-negative")
    if a == b:
        return True
    if isinf(a) or isinf(b):
        return False
    diff = fabs(b - a)
    return diff <= fabs(rel_tol * b) or diff <= fabs(rel_tol * a) or diff <= abs_tol


def prod[T: (int, float)](iterable: Iterable[T], /, *, start: T = 1) -> T:
    """Calculate the product of all the elements in the input iterable.

    The default start value for the product is 1.

    When the iterable is empty, return the start value.  This function is
    intended specifically for use with numeric values and may reject
    non-numeric types.
    """
    for x in iterable:
        start = start * x
    return start


def fsum(seq: Iterable[float], /) -> float:
    """Return an accurate floating-point sum of values in the iterable seq.

    Assumes IEEE-754 floating-point arithmetic.
    """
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
        if n < len(partials):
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
    """Find n!."""
    if n < 0:
        raise ValueError("factorial() not defined for negative values")
    if n > 9223372036854775807:
        raise OverflowError("factorial() argument should not exceed 9223372036854775807")
    r = 1
    for i in range(2, n + 1):
        r *= i
    return r


@cpp("snakehead::math::gcd2", raises=False, pure=True, allocates=None)
def _gcd2(a: int, b: int, /) -> int: ...


def gcd(*integers: int) -> int:
    """Greatest Common Divisor."""
    # the runtime's, pairwise: Lehmer's algorithm on big integers, as CPython's
    g = 0
    for a in integers:
        g = _gcd2(g, a)
    return g


def lcm(*integers: int) -> int:
    """Least Common Multiple."""
    # a zero anywhere gives 0 before any abs(): lcm(-2**63, 0) is 0, not a wrapped value
    for a in integers:
        if a == 0:
            return 0
    # |r| // g * |a|: the division first, on a value that has not wrapped, then the signs, then
    # the product. With an int of a fixed size that wraps as CPython's value would (SPEC.md 8.1 item
    # 11); a further argument then divides a wrapped value, and only two arguments are exact
    r = 1
    for a in integers:
        q = r // gcd(r, a)
        r = (-q if q < 0 else q) * abs(a)
    return r


def _bit_length(n: int) -> int:
    """n.bit_length() of an n >= 0."""
    return n.bit_length()


def isqrt(n: int, /) -> int:
    """Return the integer part of the square root of the input."""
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


# the last n whose comb(n, k) * n fits 63 bits for every k; 31 bits, where an int has 32
_COMB_SMALL: Final[int] = 60 if (1 << 20) * (1 << 20) > 1 else 28


def comb(n: int, k: int, /) -> int:
    """Number of ways to choose k items from n items without repetition and without order.

    Evaluates to n! / (k! * (n - k)!) when k <= n and evaluates
    to zero when k > n.

    Also called the binomial coefficient because it is equivalent
    to the coefficient of k-th term in polynomial expansion of the
    expression (1 + x)**n.

    Raises TypeError if either of the arguments are not integers.
    Raises ValueError if either of the arguments are negative.
    """
    if n < 0:
        raise ValueError("n must be a non-negative integer")
    if k < 0:
        raise ValueError("k must be a non-negative integer")
    if k > n:
        return 0
    k = min(k, n - k)
    if n <= _COMB_SMALL:   # (each product is a whole number of the row, and below an int's size)
        r = 1
        for i in range(k):
            r = r * (n - i) // (i + 1)
        return r
    # (n - k + 1) * ... * n / k!, with no division of a product: each prime p <= k is taken
    # out of the factors as often as k! holds it (Legendre's formula), then the factors are
    # multiplied, so that with an int of a fixed size a result past it is CPython's value wrapped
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
    """Number of ways to choose k items from n items without repetition and with order.

    Evaluates to n! / (n - k)! when k <= n and evaluates
    to zero when k > n.

    If k is not specified or is None, then k defaults to n
    and the function returns n!.

    Raises TypeError if either of the arguments are not integers.
    Raises ValueError if either of the arguments are negative.
    """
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
