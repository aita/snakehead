# SPDX-License-Identifier: MIT AND PSF-2.0
"""This module provides access to mathematical functions for complex
numbers.

Snakehead: CPython 3.14's Modules/cmathmodule.c in Python, over the C library's functions of floats.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""
import math
from typing import Final

from snakehead_complex import c_hypot, complex, quot

__all__ = [
    "acos", "acosh", "asin", "asinh", "atan", "atanh", "cos", "cosh", "e", "exp", "inf", "infj", "isclose", "isfinite",
    "isinf", "isnan", "log", "log10", "nan", "nanj", "phase", "pi", "polar", "rect", "sin", "sinh", "sqrt", "tan", "tanh", "tau",
]

pi: Final = 3.141592653589793
e: Final = 2.718281828459045
tau: Final = 6.283185307179586
inf: Final = float("inf")
nan: Final = float("nan")
infj: Final = complex(0.0, inf)
nanj: Final = complex(0.0, nan)

_PI: Final = 3.141592653589793
_P14: Final = 0.25 * _PI
_P12: Final = 0.5 * _PI
_P34: Final = 0.75 * _PI
_INF: Final = float("inf")
_NAN: Final = float("nan")
_LN2: Final = 0.6931471805599453
_LN10: Final = 2.302585092994046
_LARGE: Final = 4.4942328371557893e307  # DBL_MAX / 4: no overflow in sqrt, log and the inverse functions
_SQRT_LARGE: Final = 6.703903964971298e153
_LOG_LARGE: Final = 708.3964185322641
_DBL_MIN: Final = 2.2250738585072014e-308
_SQRT_DBL_MIN: Final = 1.4916681462400413e-154

# What each function gives of an infinity or a nan (C99's Annex G): by the kind of the real part, then of the imaginary one: -inf,
# negative, -0.0, 0.0, positive, inf, nan; (nan, nan) too where both are finite and it is not asked.
_ACOS: Final = [
    (_P34, _INF), (_PI, _INF), (_PI, _INF), (_PI, -_INF), (_PI, -_INF), (_P34, -_INF), (_NAN, _INF),
    (_P12, _INF), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_P12, -_INF), (_NAN, _NAN),
    (_P12, _INF), (_NAN, _NAN), (_P12, 0.0), (_P12, -0.0), (_NAN, _NAN), (_P12, -_INF), (_P12, _NAN),
    (_P12, _INF), (_NAN, _NAN), (_P12, 0.0), (_P12, -0.0), (_NAN, _NAN), (_P12, -_INF), (_P12, _NAN),
    (_P12, _INF), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_P12, -_INF), (_NAN, _NAN),
    (_P14, _INF), (0.0, _INF), (0.0, _INF), (0.0, -_INF), (0.0, -_INF), (_P14, -_INF), (_NAN, _INF),
    (_NAN, _INF), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, -_INF), (_NAN, _NAN),
]
_ACOSH: Final = [
    (_INF, -_P34), (_INF, -_PI), (_INF, -_PI), (_INF, _PI), (_INF, _PI), (_INF, _P34), (_INF, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (0.0, -_P12), (0.0, _P12), (_NAN, _NAN), (_INF, _P12), (_NAN, _P12),
    (_INF, -_P12), (_NAN, _NAN), (0.0, -_P12), (0.0, _P12), (_NAN, _NAN), (_INF, _P12), (_NAN, _P12),
    (_INF, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P14), (_INF, -0.0), (_INF, -0.0), (_INF, 0.0), (_INF, 0.0), (_INF, _P14), (_INF, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _NAN), (_NAN, _NAN),
]
_ASINH: Final = [
    (-_INF, -_P14), (-_INF, -0.0), (-_INF, -0.0), (-_INF, 0.0), (-_INF, 0.0), (-_INF, _P14), (-_INF, _NAN),
    (-_INF, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (-_INF, _P12), (_NAN, _NAN),
    (-_INF, -_P12), (_NAN, _NAN), (-0.0, -0.0), (-0.0, 0.0), (_NAN, _NAN), (-_INF, _P12), (_NAN, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P14), (_INF, -0.0), (_INF, -0.0), (_INF, 0.0), (_INF, 0.0), (_INF, _P14), (_INF, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_NAN, -0.0), (_NAN, 0.0), (_NAN, _NAN), (_INF, _NAN), (_NAN, _NAN),
]
_ATANH: Final = [
    (-0.0, -_P12), (-0.0, -_P12), (-0.0, -_P12), (-0.0, _P12), (-0.0, _P12), (-0.0, _P12), (-0.0, _NAN),
    (-0.0, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (-0.0, _P12), (_NAN, _NAN),
    (-0.0, -_P12), (_NAN, _NAN), (-0.0, -0.0), (-0.0, 0.0), (_NAN, _NAN), (-0.0, _P12), (-0.0, _NAN),
    (0.0, -_P12), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (0.0, _P12), (0.0, _NAN),
    (0.0, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (0.0, _P12), (_NAN, _NAN),
    (0.0, -_P12), (0.0, -_P12), (0.0, -_P12), (0.0, _P12), (0.0, _P12), (0.0, _P12), (0.0, _NAN),
    (0.0, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (0.0, _P12), (_NAN, _NAN),
]
_COSH: Final = [
    (_INF, _NAN), (_NAN, _NAN), (_INF, 0.0), (_INF, -0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_NAN, 0.0), (_NAN, _NAN), (1.0, 0.0), (1.0, -0.0), (_NAN, _NAN), (_NAN, 0.0), (_NAN, 0.0),
    (_NAN, 0.0), (_NAN, _NAN), (1.0, -0.0), (1.0, 0.0), (_NAN, _NAN), (_NAN, 0.0), (_NAN, 0.0),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_INF, -0.0), (_INF, 0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, 0.0), (_NAN, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
]
_EXP: Final = [
    (0.0, 0.0), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (0.0, 0.0), (0.0, 0.0),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (1.0, -0.0), (1.0, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (1.0, -0.0), (1.0, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_INF, -0.0), (_INF, 0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, -0.0), (_NAN, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
]
_LOG: Final = [
    (_INF, -_P34), (_INF, -_PI), (_INF, -_PI), (_INF, _PI), (_INF, _PI), (_INF, _P34), (_INF, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (-_INF, -_PI), (-_INF, _PI), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (-_INF, -0.0), (-_INF, 0.0), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P12), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _P12), (_NAN, _NAN),
    (_INF, -_P14), (_INF, -0.0), (_INF, -0.0), (_INF, 0.0), (_INF, 0.0), (_INF, _P14), (_INF, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _NAN), (_NAN, _NAN),
]
_SINH: Final = [
    (_INF, _NAN), (_NAN, _NAN), (-_INF, -0.0), (-_INF, 0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (0.0, _NAN), (_NAN, _NAN), (-0.0, -0.0), (-0.0, 0.0), (_NAN, _NAN), (0.0, _NAN), (0.0, _NAN),
    (0.0, _NAN), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (0.0, _NAN), (0.0, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_INF, -0.0), (_INF, 0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, -0.0), (_NAN, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
]
_SQRT: Final = [
    (_INF, -_INF), (0.0, -_INF), (0.0, -_INF), (0.0, _INF), (0.0, _INF), (_INF, _INF), (_NAN, _INF),
    (_INF, -_INF), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _INF), (_NAN, _NAN),
    (_INF, -_INF), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (_INF, _INF), (_NAN, _NAN),
    (_INF, -_INF), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (_INF, _INF), (_NAN, _NAN),
    (_INF, -_INF), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _INF), (_NAN, _NAN),
    (_INF, -_INF), (_INF, -0.0), (_INF, -0.0), (_INF, 0.0), (_INF, 0.0), (_INF, _INF), (_INF, _NAN),
    (_INF, -_INF), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_INF, _INF), (_NAN, _NAN),
]
_TANH: Final = [
    (-1.0, 0.0), (_NAN, _NAN), (-1.0, -0.0), (-1.0, 0.0), (_NAN, _NAN), (-1.0, 0.0), (-1.0, 0.0),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (-0.0, _NAN), (_NAN, _NAN), (-0.0, -0.0), (-0.0, 0.0), (_NAN, _NAN), (-0.0, _NAN), (-0.0, _NAN),
    (0.0, _NAN), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (0.0, _NAN), (0.0, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (1.0, 0.0), (_NAN, _NAN), (1.0, -0.0), (1.0, 0.0), (_NAN, _NAN), (1.0, 0.0), (1.0, 0.0),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, -0.0), (_NAN, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
]
_RECT: Final = [
    (_INF, _NAN), (_NAN, _NAN), (-_INF, 0.0), (-_INF, -0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (0.0, 0.0), (_NAN, _NAN), (-0.0, 0.0), (-0.0, -0.0), (_NAN, _NAN), (0.0, 0.0), (0.0, 0.0),
    (0.0, 0.0), (_NAN, _NAN), (0.0, -0.0), (0.0, 0.0), (_NAN, _NAN), (0.0, 0.0), (0.0, 0.0),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
    (_INF, _NAN), (_NAN, _NAN), (_INF, -0.0), (_INF, 0.0), (_NAN, _NAN), (_INF, _NAN), (_INF, _NAN),
    (_NAN, _NAN), (_NAN, _NAN), (_NAN, 0.0), (_NAN, 0.0), (_NAN, _NAN), (_NAN, _NAN), (_NAN, _NAN),
]


def _kind(x: float) -> int:
    if x != x:
        return 6
    if math.isinf(x):
        return 5 if x > 0.0 else 0
    if x != 0.0:
        return 4 if x > 0.0 else 1
    return 3 if math.copysign(1.0, x) == 1.0 else 2


def _special(z: complex, table: list[tuple[float, float]]) -> complex:
    real, imag = table[_kind(z.real) * 7 + _kind(z.imag)]
    return complex(real, imag)


def _finite(z: complex) -> bool:
    return math.isfinite(z.real) and math.isfinite(z.imag)


def _domain() -> ValueError:
    return ValueError("math domain error")


def _in_range(z: complex) -> complex:
    if math.isinf(z.real) or math.isinf(z.imag):
        raise OverflowError("math range error")
    return z


def acos(z: complex, /) -> complex:
    """Return the arc cosine of z."""
    if not _finite(z):
        return _special(z, _ACOS)
    if abs(z.real) > _LARGE or abs(z.imag) > _LARGE:
        # avoid unnecessary overflow for large arguments
        return complex(math.atan2(abs(z.imag), z.real), -math.copysign(math.log(c_hypot(z.real / 2.0, z.imag / 2.0)) + _LN2 * 2.0, z.imag))
    s1 = sqrt(complex(1.0 - z.real, -z.imag))
    s2 = sqrt(complex(1.0 + z.real, z.imag))
    return complex(2.0 * math.atan2(s1.real, s2.real), math.asinh(s2.real * s1.imag - s2.imag * s1.real))


def acosh(z: complex, /) -> complex:
    """Return the inverse hyperbolic cosine of z."""
    if not _finite(z):
        return _special(z, _ACOSH)
    if abs(z.real) > _LARGE or abs(z.imag) > _LARGE:
        return complex(math.log(c_hypot(z.real / 2.0, z.imag / 2.0)) + _LN2 * 2.0, math.atan2(z.imag, z.real))
    s1 = sqrt(complex(z.real - 1.0, z.imag))
    s2 = sqrt(complex(z.real + 1.0, z.imag))
    return complex(math.asinh(s1.real * s2.real + s1.imag * s2.imag), 2.0 * math.atan2(s1.imag, s2.real))


def asin(z: complex, /) -> complex:
    """Return the arc sine of z."""
    s = asinh(complex(-z.imag, z.real))
    return complex(s.imag, -s.real)


def asinh(z: complex, /) -> complex:
    """Return the inverse hyperbolic sine of z."""
    if not _finite(z):
        return _special(z, _ASINH)
    if abs(z.real) > _LARGE or abs(z.imag) > _LARGE:
        size = math.log(c_hypot(z.real / 2.0, z.imag / 2.0)) + _LN2 * 2.0
        real = math.copysign(size, z.real) if z.imag >= 0.0 else -math.copysign(size, -z.real)
        return complex(real, math.atan2(z.imag, abs(z.real)))
    s1 = sqrt(complex(1.0 + z.imag, -z.real))
    s2 = sqrt(complex(1.0 - z.imag, z.real))
    return complex(math.asinh(s1.real * s2.imag - s2.real * s1.imag), math.atan2(z.imag, s1.real * s2.real - s1.imag * s2.imag))


def atan(z: complex, /) -> complex:
    """Return the arc tangent of z."""
    s = atanh(complex(-z.imag, z.real))
    return complex(s.imag, -s.real)


def atanh(z: complex, /) -> complex:
    """Return the inverse hyperbolic tangent of z."""
    if not _finite(z):
        return _special(z, _ATANH)
    # Reduce to case where z.real >= 0., using atanh(z) = -atanh(-z).
    if z.real < 0.0:
        return -atanh(-z)
    ay = abs(z.imag)
    if z.real > _SQRT_LARGE or ay > _SQRT_LARGE:
        # if abs(z) is large then we use the approximation
        # atanh(z) ~ 1/z +/- i*pi/2 (+/- depending on the sign of z.imag)
        h = c_hypot(z.real / 2.0, z.imag / 2.0)
        return complex(z.real / 4.0 / h / h, math.copysign(_PI / 2.0, z.imag))
    if z.real == 1.0 and ay < _SQRT_DBL_MIN:
        if ay == 0.0:
            raise _domain()
        return complex(-math.log(math.sqrt(ay) / math.sqrt(c_hypot(ay, 2.0))), math.copysign(math.atan2(2.0, -ay) / 2, z.imag))
    return complex(math.log1p(4.0 * z.real / ((1 - z.real) * (1 - z.real) + ay * ay)) / 4.0,
                   -math.atan2(-2.0 * z.imag, (1 - z.real) * (1 + z.real) - ay * ay) / 2.0)


def cos(z: complex, /) -> complex:
    """Return the cosine of z."""
    return cosh(complex(-z.imag, z.real))


def cosh(z: complex, /) -> complex:
    """Return the hyperbolic cosine of z."""
    if not _finite(z):
        if math.isinf(z.imag) and z.real == z.real:
            raise _domain()
        if math.isinf(z.real) and math.isfinite(z.imag) and z.imag != 0.0:
            real, imag = math.copysign(_INF, math.cos(z.imag)), math.copysign(_INF, math.sin(z.imag))
            return complex(real, imag if z.real > 0 else -imag)
        return _special(z, _COSH)
    if abs(z.real) > _LOG_LARGE:
        # deal correctly with cases where cosh(z.real) overflows but
        # cosh(z) does not.
        x = z.real - math.copysign(1.0, z.real)
        return _in_range(complex(math.cos(z.imag) * math.cosh(x) * e, math.sin(z.imag) * math.sinh(x) * e))
    return _in_range(complex(math.cos(z.imag) * math.cosh(z.real), math.sin(z.imag) * math.sinh(z.real)))


def exp(z: complex, /) -> complex:
    """Return the exponential value e**z."""
    if not _finite(z):
        if math.isinf(z.imag) and (math.isfinite(z.real) or z.real > 0):
            raise _domain()
        if math.isinf(z.real) and math.isfinite(z.imag) and z.imag != 0.0:
            size = _INF if z.real > 0 else 0.0
            return complex(math.copysign(size, math.cos(z.imag)), math.copysign(size, math.sin(z.imag)))
        return _special(z, _EXP)
    if z.real > _LOG_LARGE:
        size = math.exp(z.real - 1.0)
        return _in_range(complex(size * math.cos(z.imag) * e, size * math.sin(z.imag) * e))
    size = math.exp(z.real)
    return _in_range(complex(size * math.cos(z.imag), size * math.sin(z.imag)))


def _log(z: complex) -> complex:
    if not _finite(z):
        return _special(z, _LOG)
    ax, ay = abs(z.real), abs(z.imag)
    if ax > _LARGE or ay > _LARGE:
        real = math.log(c_hypot(ax / 2.0, ay / 2.0)) + _LN2
    elif ax < _DBL_MIN and ay < _DBL_MIN:
        if ax == 0.0 and ay == 0.0:
            return complex(-_INF, math.atan2(z.imag, z.real))
        # catch cases where hypot(ax, ay) is subnormal
        real = math.log(c_hypot(math.ldexp(ax, 53), math.ldexp(ay, 53))) - 53 * _LN2
    else:
        h = c_hypot(ax, ay)
        if 0.71 <= h <= 1.73:
            am, an = (ax, ay) if ax > ay else (ay, ax)
            real = math.log1p((am - 1) * (am + 1) + an * an) / 2.0
        else:
            real = math.log(h)
    return complex(real, math.atan2(z.imag, z.real))


def _of_nonzero(z: complex) -> complex:
    if z.real == 0.0 and z.imag == 0.0:
        raise _domain()
    return _log(z)


def log(z: complex, base: complex | None = None, /) -> complex:
    """log(z[, base]) -> the logarithm of z to the given base.

    If the base is not specified, returns the natural logarithm (base e) of z.
    """
    if base is None:
        return _of_nonzero(z)
    x, y = _log(z), _of_nonzero(base)   # (log(0, base) is no error, as in CPython)
    if y.real == 0.0 and y.imag == 0.0:
        raise _domain()
    return quot(x, y)


def log10(z: complex, /) -> complex:
    """Return the base-10 logarithm of z."""
    r = _of_nonzero(z)
    return complex(r.real / _LN10, r.imag / _LN10)


def sin(z: complex, /) -> complex:
    """Return the sine of z."""
    s = sinh(complex(-z.imag, z.real))
    return complex(s.imag, -s.real)


def sinh(z: complex, /) -> complex:
    """Return the hyperbolic sine of z."""
    if not _finite(z):
        if math.isinf(z.imag) and z.real == z.real:
            raise _domain()
        if math.isinf(z.real) and math.isfinite(z.imag) and z.imag != 0.0:
            real, imag = math.copysign(_INF, math.cos(z.imag)), math.copysign(_INF, math.sin(z.imag))
            return complex(real if z.real > 0 else -real, imag)
        return _special(z, _SINH)
    if abs(z.real) > _LOG_LARGE:
        x = z.real - math.copysign(1.0, z.real)
        return _in_range(complex(math.cos(z.imag) * math.sinh(x) * e, math.sin(z.imag) * math.cosh(x) * e))
    return _in_range(complex(math.cos(z.imag) * math.sinh(z.real), math.sin(z.imag) * math.cosh(z.real)))


def sqrt(z: complex, /) -> complex:
    """Return the square root of z."""
    if not _finite(z):
        return _special(z, _SQRT)
    if z.real == 0.0 and z.imag == 0.0:
        return complex(0.0, z.imag)
    ax, ay = abs(z.real), abs(z.imag)
    if ax < _DBL_MIN and ay < _DBL_MIN:
        # here we catch cases where hypot(ax, ay) is subnormal
        ax = math.ldexp(ax, 53)
        s = math.ldexp(math.sqrt(ax + c_hypot(ax, math.ldexp(ay, 53))), -27)
    else:
        ax /= 8.0
        s = 2.0 * math.sqrt(ax + c_hypot(ax, ay / 8.0))
    d = ay / (2.0 * s)
    if z.real >= 0.0:
        return complex(s, math.copysign(d, z.imag))
    return complex(d, math.copysign(s, z.imag))


def tan(z: complex, /) -> complex:
    """Return the tangent of z."""
    s = tanh(complex(-z.imag, z.real))
    return complex(s.imag, -s.real)


def tanh(z: complex, /) -> complex:
    """Return the hyperbolic tangent of z."""
    if not _finite(z):
        if math.isinf(z.imag) and math.isfinite(z.real):
            raise _domain()
        if math.isinf(z.real) and math.isfinite(z.imag) and z.imag != 0.0:
            return complex(1.0 if z.real > 0 else -1.0, math.copysign(0.0, 2.0 * math.sin(z.imag) * math.cos(z.imag)))
        return _special(z, _TANH)
    if abs(z.real) > _LOG_LARGE:
        return complex(math.copysign(1.0, z.real), 4.0 * math.sin(z.imag) * math.cos(z.imag) * math.exp(-2.0 * abs(z.real)))
    tx = math.tanh(z.real)
    ty = math.tan(z.imag)
    cx = 1.0 / math.cosh(z.real)
    txty = tx * ty
    denom = 1.0 + txty * txty
    return complex(tx * (1.0 + ty * ty) / denom, ((ty / denom) * cx) * cx)


def phase(z: complex, /) -> float:
    """Return argument, also known as the phase angle, of a complex."""
    return math.atan2(z.imag, z.real)


def polar(z: complex, /) -> tuple[float, float]:
    """Convert a complex from rectangular coordinates to polar coordinates.

    r is the distance from 0 and phi the phase angle.
    """
    if math.isfinite(z.real) and math.isfinite(z.imag) and math.isinf(c_hypot(z.real, z.imag)):
        raise OverflowError("math range error")
    return abs(z), math.atan2(z.imag, z.real)


def rect(r: float, phi: float, /) -> complex:
    """Convert from polar coordinates to rectangular coordinates."""
    if not math.isfinite(r) or not math.isfinite(phi):
        if r != 0.0 and r == r and math.isinf(phi):
            raise _domain()
        if math.isinf(r) and math.isfinite(phi) and phi != 0.0:
            real, imag = math.copysign(_INF, math.cos(phi)), math.copysign(_INF, math.sin(phi))
            return complex(real, imag) if r > 0 else complex(-real, -imag)
        return _special(complex(r, phi), _RECT)
    if phi == 0.0:
        return complex(r, r * phi)
    return complex(r * math.cos(phi), r * math.sin(phi))


def isfinite(z: complex, /) -> bool:
    """Return True if both the real and imaginary parts of z are finite, else False."""
    return _finite(z)


def isnan(z: complex, /) -> bool:
    """Checks if the real or imaginary part of z not a number (NaN)."""
    return z.real != z.real or z.imag != z.imag


def isinf(z: complex, /) -> bool:
    """Checks if the real or imaginary part of z is infinite."""
    return math.isinf(z.real) or math.isinf(z.imag)


def isclose(a: complex, b: complex, *, rel_tol: float = 1e-09, abs_tol: float = 0.0) -> bool:
    """Determine whether two complex numbers are close in value.

      rel_tol
        maximum difference for being considered "close", relative to the
        magnitude of the input values
      abs_tol
        maximum difference for being considered "close", regardless of the
        magnitude of the input values

    Return True if a is close in value to b, and False otherwise.

    For the values to be considered close, the difference between them must be
    smaller than at least one of the tolerances.

    -inf, inf and NaN behave similarly to the IEEE 754 Standard. That is, NaN is
    not close to anything, even itself. inf and -inf are only close to themselves.
    """
    if rel_tol < 0.0 or abs_tol < 0.0:
        raise ValueError("tolerances must be non-negative")
    if a.real == b.real and a.imag == b.imag:
        return True
    if isinf(a) or isinf(b):
        return False
    diff = c_hypot(a.real - b.real, a.imag - b.imag)
    return diff <= rel_tol * c_hypot(b.real, b.imag) or diff <= rel_tol * c_hypot(a.real, a.imag) or diff <= abs_tol
