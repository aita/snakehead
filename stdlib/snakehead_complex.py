# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""The built-in complex: a module that has a complex literal or names it imports it from here (compiler/ocaml/src/syntax/complex_forms.ml).
A value of two floats in typed code, an object in an Any and on the VM.

CPython 3.14's Objects/complexobject.c in Python, with C11's Annex G for infinities and nans as there. Copyright (c) 2001 Python
Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
"""
from __future__ import annotations

import math
import sys
from dataclasses import dataclass
from typing import Final

from snakehead.pragma import cpp
from snakehead.types import i64, u64

_INF: Final = float("inf")
_NAN: Final = float("nan")


@cpp("snakehead::math::c_hypot", raises=False, pure=True, allocates=None)
def c_hypot(x: float, y: float, /) -> float:
    """C's hypot(), which is not math.hypot()'s sum"""
    ...


def snk_real_complex(x: float) -> complex:
    """What cmath's functions are given for a real number (Check.std_float)"""
    return complex(x, 0.0)


def not_real(x: float) -> float:
    """Where a loop of floats comes to a negative number's power, which may be a complex number (Complex_forms.real_loop)"""
    raise ValueError("a negative number")


def imaginary(x: float) -> complex:
    """What a literal is: 2j"""
    return complex(0.0, x)


def _boxed(x: float) -> float:
    return math.copysign(1.0 if math.isinf(x) else 0.0, x)


def _no_nan(x: float) -> float:
    return math.copysign(0.0, x) if x != x else x


def _float(x: float | int) -> float:
    return x if isinstance(x, float) else float(x)


def _shown(x: float, sign: bool) -> str:
    s = repr(x)
    if s.endswith(".0"):
        s = s[:-2]
    return "+" + s if sign and s[0] != "-" else s


@dataclass(frozen=True)
class complex:
    real: float
    imag: float

    def __repr__(self) -> str:
        if self.real == 0.0 and math.copysign(1.0, self.real) == 1.0:
            return _shown(self.imag, False) + "j"
        return "(" + _shown(self.real, False) + _shown(self.imag, True) + "j)"

    def __eq__(self, other: object) -> bool:
        if isinstance(other, complex):
            return self.real == other.real and self.imag == other.imag
        if isinstance(other, float):
            return self.real == other and self.imag == 0.0
        if isinstance(other, int):
            return self.imag == 0.0 and self.real == other
        return NotImplemented

    def __hash__(self) -> int:
        real, imag = hash(self.real), hash(self.imag)
        if imag == 0:
            return real
        h = i64(u64(i64(real)) + u64(1000003) * u64(i64(imag)))   # (CPython's, which wraps; an int may be of 64 bits)
        return -2 if h == -1 else int(h)

    def __bool__(self) -> bool:
        return self.real != 0.0 or self.imag != 0.0

    def __neg__(self) -> complex:
        return complex(-self.real, -self.imag)

    def __pos__(self) -> complex:
        return self

    def __abs__(self) -> float:
        if math.isinf(self.real) or math.isinf(self.imag):
            return _INF
        r = c_hypot(self.real, self.imag)
        if math.isinf(r):
            raise OverflowError("absolute value too large")
        return r

    def __format__(self, spec: str) -> str:
        return _formatted(self, spec)

    def __complex__(self) -> complex:
        return self

    def conjugate(self) -> complex:
        return complex(self.real, -self.imag)

    def __add__(self, other: complex | float | int) -> complex:
        if isinstance(other, complex):
            return complex(self.real + other.real, self.imag + other.imag)
        return complex(self.real + _float(other), self.imag)

    def __radd__(self, other: float | int) -> complex:
        return complex(self.real + _float(other), self.imag)

    def __sub__(self, other: complex | float | int) -> complex:
        if isinstance(other, complex):
            return complex(self.real - other.real, self.imag - other.imag)
        return complex(self.real - _float(other), self.imag)

    def __rsub__(self, other: float | int) -> complex:
        return complex(_float(other) - self.real, -self.imag)

    def __mul__(self, other: complex | float | int) -> complex:
        if isinstance(other, complex):
            return _prod(self, other)
        return complex(self.real * _float(other), self.imag * _float(other))

    def __rmul__(self, other: float | int) -> complex:
        return complex(self.real * _float(other), self.imag * _float(other))

    def __truediv__(self, other: complex | float | int) -> complex:
        if isinstance(other, complex):
            return quot(self, other)
        return complex(self.real / _float(other), self.imag / _float(other))

    def __rtruediv__(self, other: float | int) -> complex:
        return _real_quot(_float(other), self)

    def __pow__(self, other: complex | float | int) -> complex:
        return _pow(self, other if isinstance(other, complex) else complex(_float(other), 0.0))

    def __rpow__(self, other: float | int) -> complex:
        return _pow(complex(_float(other), 0.0), self)


def _prod(z: complex, w: complex) -> complex:
    a, b, c, d = z.real, z.imag, w.real, w.imag
    ac, bd, ad, bc = a * c, b * d, a * d, b * c
    real, imag = ac - bd, ad + bc
    if real != real and imag != imag:
        again = False
        if math.isinf(a) or math.isinf(b):
            a, b, c, d = _boxed(a), _boxed(b), _no_nan(c), _no_nan(d)
            again = True
        if math.isinf(c) or math.isinf(d):
            c, d, a, b = _boxed(c), _boxed(d), _no_nan(a), _no_nan(b)
            again = True
        if not again and (math.isinf(ac) or math.isinf(bd) or math.isinf(ad) or math.isinf(bc)):
            a, b, c, d = _no_nan(a), _no_nan(b), _no_nan(c), _no_nan(d)
            again = True
        if again:
            real, imag = _INF * (a * c - b * d), _INF * (a * d + b * c)
    return complex(real, imag)


def quot(a: complex, b: complex) -> complex:
    abs_real, abs_imag = abs(b.real), abs(b.imag)
    if abs_real >= abs_imag:
        if abs_real == 0.0:
            raise ZeroDivisionError("division by zero")
        ratio = b.imag / b.real
        denom = b.real + b.imag * ratio
        real, imag = (a.real + a.imag * ratio) / denom, (a.imag - a.real * ratio) / denom
    elif abs_imag >= abs_real:
        ratio = b.real / b.imag
        denom = b.real * ratio + b.imag
        real, imag = (a.real * ratio + a.imag) / denom, (a.imag * ratio - a.real) / denom
    else:
        real = imag = _NAN
    if real != real and imag != imag:
        if (math.isinf(a.real) or math.isinf(a.imag)) and math.isfinite(b.real) and math.isfinite(b.imag):
            x, y = _boxed(a.real), _boxed(a.imag)
            real, imag = _INF * (x * b.real + y * b.imag), _INF * (y * b.real - x * b.imag)
        elif (math.isinf(abs_real) or math.isinf(abs_imag)) and math.isfinite(a.real) and math.isfinite(a.imag):
            x, y = _boxed(b.real), _boxed(b.imag)
            real, imag = 0.0 * (a.real * x + a.imag * y), 0.0 * (a.imag * x - a.real * y)
    return complex(real, imag)


def _real_quot(a: float, b: complex) -> complex:
    abs_real, abs_imag = abs(b.real), abs(b.imag)
    if abs_real >= abs_imag:
        if abs_real == 0.0:
            raise ZeroDivisionError("division by zero")
        ratio = b.imag / b.real
        denom = b.real + b.imag * ratio
        real, imag = a / denom, (-a * ratio) / denom
    elif abs_imag >= abs_real:
        ratio = b.real / b.imag
        denom = b.real * ratio + b.imag
        real, imag = (a * ratio) / denom, -a / denom
    else:
        real = imag = _NAN
    if real != real and imag != imag and math.isfinite(a) and (math.isinf(abs_real) or math.isinf(abs_imag)):
        real, imag = 0.0 * (a * _boxed(b.real)), 0.0 * (-a * _boxed(b.imag))
    return complex(real, imag)


def _raised(x: float, y: float) -> float:
    """C's pow() of a number that is not negative."""
    try:
        return math.pow(x, y)
    except OverflowError:
        return _INF


def _pow(a: complex, b: complex) -> complex:
    if b.imag == 0.0 and b.real == math.floor(b.real) and abs(b.real) <= 100.0 if math.isfinite(b.real) else False:
        n = int(b.real)
        r = _whole_pow(a, abs(n))
        if n <= 0:
            if r.real == 0.0 and r.imag == 0.0:
                raise ZeroDivisionError("zero to a negative or complex power")
            r = quot(complex(1.0, 0.0), r)
    elif b.real == 0.0 and b.imag == 0.0:
        return complex(1.0, 0.0)
    elif a.real == 0.0 and a.imag == 0.0:
        if b.imag != 0.0 or b.real < 0.0:
            raise ZeroDivisionError("zero to a negative or complex power")
        return complex(0.0, 0.0)
    else:
        size = c_hypot(a.real, a.imag)
        length = _raised(size, b.real)
        at = math.atan2(a.imag, a.real)
        phase = at * b.real
        if b.imag != 0.0:
            try:
                length *= math.exp(-at * b.imag)
            except OverflowError:
                length *= _INF
            phase += b.imag * math.log(size)
        if math.isinf(phase):
            # (what C's cos() says of it by errno, as CPython reads it: macOS's sets none)
            if sys.platform != "darwin":
                raise ZeroDivisionError("zero to a negative or complex power")
            r = complex(_NAN, _NAN)
        else:
            r = complex(length * math.cos(phase), length * math.sin(phase))
    if math.isinf(r.real) or math.isinf(r.imag):
        raise OverflowError("complex exponentiation")
    return r


def _whole_pow(x: complex, n: int) -> complex:
    r, p, mask = complex(1.0, 0.0), x, 1
    while n >= mask:
        if n & mask:
            r = _prod(r, p)
        mask <<= 1
        p = _prod(p, p)
    return r


# -- complex(...) and format() --------------------------------------------------------------------------


_SPACE: Final = " \t\n\r\x0b\x0c\x1c\x1d\x1e\x1f\x85\xa0"


def _number_end(s: str, i: int) -> int:
    """Where the longest float that starts at s[i] ends (i: there is none): C's strtod, with nan, inf and infinity."""
    n = len(s)
    j = i + 1 if i < n and s[i] in "+-" else i
    word = s[j:j + 8].lower()
    if word == "infinity":
        return j + 8
    if word[:3] == "inf" or word[:3] == "nan":
        return j + 3
    digits = 0
    while j < n and "0" <= s[j] <= "9":
        j += 1
        digits += 1
    if j < n and s[j] == ".":
        j += 1
        while j < n and "0" <= s[j] <= "9":
            j += 1
            digits += 1
    if digits == 0:
        return i
    if j < n and s[j] in "eE":
        k = j + 1
        if k < n and s[k] in "+-":
            k += 1
        if k < n and "0" <= s[k] <= "9":
            while k < n and "0" <= s[k] <= "9":
                k += 1
            return k
    return j


def _grouped(s: str) -> bool:
    """Whether each _ of s stands between two digits."""
    for i in range(len(s)):
        if s[i] == "_" and not (0 < i < len(s) - 1 and "0" <= s[i - 1] <= "9" and "0" <= s[i + 1] <= "9"):
            return False
    return True


def _of_text(text: str) -> complex:
    """complex(text)"""
    s = text.strip()
    if "_" in s:
        if not _grouped(s):
            raise ValueError(f"could not convert string to complex: {text!r}")
        s = s.replace("_", "")
    if s[:1] == "(" and s[-1:] == ")" and len(s) > 1:
        s = s[1:-1].strip()
    i = _number_end(s, 0)
    x, y = 0.0, 0.0
    tail = s[i:]
    if i > 0:
        first = float(s[:i])
        if tail == "":
            return complex(first, 0.0)
        if tail.lower() == "j":
            return complex(0.0, first)
        if tail[0] not in "+-":
            raise ValueError("complex() arg is a malformed string")
        x = first
        j = _number_end(s, i)
        if j > i:
            y = float(s[i:j])
        else:
            y = 1.0 if tail[0] == "+" else -1.0
            j = i + 1
    else:
        j = 0
        y = 1.0
        if tail[:1] == "+" or tail[:1] == "-":
            y = 1.0 if tail[0] == "+" else -1.0
            j = 1
    if s[j:].lower() != "j":
        raise ValueError("complex() arg is a malformed string")
    return complex(x, y)


def _formatted(z: complex, spec: str) -> str:
    """format(z, spec): each part as a float's, but that the alignment is of the two together"""
    if spec == "":
        return repr(z)
    i, fill, align = 0, " ", ">"
    filled = len(spec) > 1 and spec[1] in "<>=^"
    if filled:
        fill, align, i = spec[0], spec[1], 2
    elif spec[0] in "<>=^":
        align, i = spec[0], 1
    n = len(spec)
    sign = ""
    if i < n and spec[i] in "+- ":
        sign = spec[i]
        i += 1
    flags = ""
    if i < n and spec[i] == "z":
        flags = "z"
        i += 1
    if i < n and spec[i] == "#":
        flags += "#"
        i += 1
    if i < n and spec[i] == "0" and not filled:
        fill = "0"
        i += 1
    j = i
    while j < n and "0" <= spec[j] <= "9":
        j += 1
    width = int(spec[i:j]) if j > i else 0
    rest = spec[j:]
    kind = rest[-1] if rest and (rest[-1].isalpha() or rest[-1] == "%") else ""
    plain = rest[:-1] if kind else rest
    if kind and kind not in "eEfFgGn" or kind == "n" and plain[:1] != "" and plain[0] in ",_":
        format(1.0, plain + "f")   # (what is wrong before the type)
        for sep in ",_":
            if plain[:1] == sep and kind not in "d%" and not (sep == "_" and kind in "boxX"):
                raise ValueError(f"Cannot specify '{sep}' with '{kind}'.")
        raise ValueError(f"Unknown format code '{kind}' for object of type 'complex'")
    format(1.0, plain + "f")
    if fill == "0":
        raise ValueError("Zero padding is not allowed in complex format specifier")
    if align == "=":
        raise ValueError("'=' alignment flag is not allowed in complex format specifier")
    skip = kind == "" and z.real == 0.0 and math.copysign(1.0, z.real) == 1.0
    parens = kind == "" and not skip
    body = rest
    if kind == "" and "." in rest:
        body = rest + "g"
    imag = format(z.imag, (sign if skip else "+") + flags + body)
    real = "" if skip else format(z.real, sign + flags + body)
    if kind == "" and "." not in rest:
        real, imag = _no_zero(real, "#" in flags), _no_zero(imag, "#" in flags)
    text = real + imag + "j"
    if parens:
        text = "(" + text + ")"
    space = width - len(text)
    if space <= 0:
        return text
    left = 0 if align == "<" else space if align == ">" else space // 2
    return fill * left + text + fill * (space - left)


def _no_zero(s: str, point: bool) -> str:
    return s[:-1 if point else -2] if s.endswith(".0") else s


def make(real: complex | float | int | str = 0.0, imag: complex | float | int | None = None) -> complex:
    """complex(real, imag)"""
    if isinstance(real, str):
        if imag is None:
            return _of_text(real)
        raise TypeError("complex() argument 'real' must be a real number, not str")
    x = real if isinstance(real, complex) else complex(_float(real), 0.0)
    if imag is None:
        return x
    if isinstance(imag, complex):
        return complex(x.real - imag.imag, imag.real + x.imag)
    return complex(x.real, _float(imag) + x.imag) if isinstance(real, complex) else complex(x.real, _float(imag))
