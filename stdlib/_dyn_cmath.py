# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""cmath for dynamic code: its functions take any number, as CPython's (compiler/ocaml/src/syntax/twins.ml).

The docstrings are CPython 3.14's Modules/cmathmodule.c's. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used
under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

import cmath
from _dyn_snakehead_complex import number as _number


def acos(z, /):
    """Return the arc cosine of z."""
    return cmath.acos(_number(z))


def acosh(z, /):
    """Return the inverse hyperbolic cosine of z."""
    return cmath.acosh(_number(z))


def asin(z, /):
    """Return the arc sine of z."""
    return cmath.asin(_number(z))


def asinh(z, /):
    """Return the inverse hyperbolic sine of z."""
    return cmath.asinh(_number(z))


def atan(z, /):
    """Return the arc tangent of z."""
    return cmath.atan(_number(z))


def atanh(z, /):
    """Return the inverse hyperbolic tangent of z."""
    return cmath.atanh(_number(z))


def cos(z, /):
    """Return the cosine of z."""
    return cmath.cos(_number(z))


def cosh(z, /):
    """Return the hyperbolic cosine of z."""
    return cmath.cosh(_number(z))


def exp(z, /):
    """Return the exponential value e**z."""
    return cmath.exp(_number(z))


def log10(z, /):
    """Return the base-10 logarithm of z."""
    return cmath.log10(_number(z))


def sin(z, /):
    """Return the sine of z."""
    return cmath.sin(_number(z))


def sinh(z, /):
    """Return the hyperbolic sine of z."""
    return cmath.sinh(_number(z))


def sqrt(z, /):
    """Return the square root of z."""
    return cmath.sqrt(_number(z))


def tan(z, /):
    """Return the tangent of z."""
    return cmath.tan(_number(z))


def tanh(z, /):
    """Return the hyperbolic tangent of z."""
    return cmath.tanh(_number(z))


def phase(z, /):
    """Return argument, also known as the phase angle, of a complex."""
    return cmath.phase(_number(z))


def polar(z, /):
    """Convert a complex from rectangular coordinates to polar coordinates.

    r is the distance from 0 and phi the phase angle.
    """
    return cmath.polar(_number(z))


def isfinite(z, /):
    """Return True if both the real and imaginary parts of z are finite, else False."""
    return cmath.isfinite(_number(z))


def isnan(z, /):
    """Checks if the real or imaginary part of z not a number (NaN)."""
    return cmath.isnan(_number(z))


def isinf(z, /):
    """Checks if the real or imaginary part of z is infinite."""
    return cmath.isinf(_number(z))


def log(z, *base):
    """log(z[, base]) -> the logarithm of z to the given base.

    If the base is not specified, returns the natural logarithm (base e) of z.
    """
    if len(base) > 1:
        raise TypeError(f"log expected at most 2 arguments, got {len(base) + 1}")
    return cmath.log(_number(z), _number(base[0])) if base else cmath.log(_number(z))


def rect(r, phi, /):
    """Convert from polar coordinates to rectangular coordinates."""
    return cmath.rect(float(r), float(phi))


def isclose(a, b, *, rel_tol=1e-09, abs_tol=0.0):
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
    return cmath.isclose(_number(a), _number(b), rel_tol=float(rel_tol), abs_tol=float(abs_tol))
