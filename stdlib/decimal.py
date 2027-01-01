# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""decimal: fixed and floating point decimal arithmetic (the General Decimal Arithmetic spec).

The arithmetic of CPython 3.14's Lib/_pydecimal.py, with the results, flags and exceptions of
CPython's decimal (its C module): the conditions of one operation set their flags together, and the
first trapped signal in CPython's order is raised, its text naming the trapped conditions.

Snakehead: typed, for typed code. Not there yet: pow() of three arguments (Context.power has it)
and Decimal() of a list; from_float() of a subclass gives a Decimal. float does not mix into arithmetic (a compile
error, as CPython raises TypeError). In dynamic code a context's attributes and signals cannot be
set. An exception class has one base:
DivisionByZero is a ZeroDivisionError and no DecimalException, Overflow is an Inexact and no
Rounded, Underflow an Inexact and neither Rounded nor Subnormal, FloatOperation no TypeError, so an
`except` of the base left out lets them through. ctx.flags and ctx.traps take a signal class as a
key and are no dicts (no items(), no update()). The hash of a NaN is 0. It needs ints of any size
(not the build with int = "native"). sqrt, exp, ln and log10 are _pydecimal's; a power that is not
exact is computed as libmpdec does (to the same digits, then the context's rounding).

Lib/_pydecimal.py is Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used
under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in
this repository). Changes: written with types; no regular expressions (the string is read by hand);
the coefficient and the exponent of a special value held apart; conditions collected and raised
when the operation is done, as libmpdec does.
"""

import math
from collections.abc import Iterator
from typing import Final, NamedTuple, overload

from snakehead_rational import Rational

from snakehead.pragma import cpp

__all__ = ["BasicContext", "Clamped", "Context", "Decimal", "DecimalException", "DefaultContext",
           "DecimalTuple", "DivisionByZero", "ExtendedContext", "FloatOperation", "Inexact", "InvalidOperation",
           "MAX_EMAX", "MAX_PREC", "MIN_EMIN", "MIN_ETINY", "Overflow", "ROUND_05UP", "ROUND_CEILING",
           "ROUND_DOWN", "ROUND_FLOOR", "ROUND_HALF_DOWN", "ROUND_HALF_EVEN", "ROUND_HALF_UP",
           "ROUND_UP", "Rounded", "Subnormal", "Underflow", "getcontext", "localcontext", "setcontext",
           "_ContextManager", "_Signals"]  # what localcontext() and ctx.flags give: a program names them

# Rounding
ROUND_DOWN: str = "ROUND_DOWN"
ROUND_HALF_UP: str = "ROUND_HALF_UP"
ROUND_HALF_EVEN: str = "ROUND_HALF_EVEN"
ROUND_CEILING: str = "ROUND_CEILING"
ROUND_FLOOR: str = "ROUND_FLOOR"
ROUND_UP: str = "ROUND_UP"
ROUND_HALF_DOWN: str = "ROUND_HALF_DOWN"
ROUND_05UP: str = "ROUND_05UP"

MAX_PREC: int = 999999999999999999
MAX_EMAX: int = 999999999999999999
MIN_EMIN: int = -999999999999999999
MIN_ETINY: int = -1999999999999999997

# an int past 64 bits: the module needs ints of any size, and says so under int = "native"
_NEEDS_ANY_SIZE = 100000000000000000000

_PyHASH_MODULUS = 2305843009213693951
_PyHASH_INF = 314159


class DecimalTuple(NamedTuple):
    """What as_tuple() gives: the sign, the coefficient's digits and the exponent ('F', 'n' or 'N'
    for an infinity, a NaN and a signaling NaN)."""

    sign: int
    digits: tuple[int, ...]
    exponent: int | str


# -- the signals --------------------------------------------------------------------------------

class DecimalException(ArithmeticError):
    """Base exception class."""


class Clamped(DecimalException):
    """Exponent of a 0 changed to fit bounds."""


class InvalidOperation(DecimalException):
    """An invalid operation was performed."""


class DivisionByZero(ZeroDivisionError):
    """Division by 0."""


class Inexact(DecimalException):
    """Had to round, losing information."""


class Rounded(DecimalException):
    """Number got rounded (not necessarily changed during rounding)."""


class Subnormal(DecimalException):
    """Exponent < Emin before rounding."""


class Overflow(Inexact):
    """Numerical overflow."""


class Underflow(Inexact):
    """Numerical underflow with result rounded to 0."""


class FloatOperation(DecimalException):
    """Enable stricter semantics for mixing floats and Decimals."""


# The signals, in the order in which one of them is raised (CPython's signal_map).
_INVALID = 0
_FLOAT = 1
_BY_ZERO = 2
_OVERFLOW = 3
_UNDERFLOW = 4
_SUBNORMAL = 5
_INEXACT = 6
_ROUNDED = 7
_CLAMPED = 8

_NAMES = ["InvalidOperation", "FloatOperation", "DivisionByZero", "Overflow", "Underflow", "Subnormal",
          "Inexact", "Rounded", "Clamped"]
# The order repr(context) lists them in is that of libmpdec's bits: InvalidOperation stands where the
# first of its conditions that happened does, the other signals where these put them.
_PLACE = [8, 10, 2, 11, 14, 13, 6, 12, 0]


def _signal_index(cls: type[ArithmeticError]) -> int:
    if cls is InvalidOperation:
        return _INVALID
    if cls is FloatOperation:
        return _FLOAT
    if cls is DivisionByZero:
        return _BY_ZERO
    if cls is Overflow:
        return _OVERFLOW
    if cls is Underflow:
        return _UNDERFLOW
    if cls is Subnormal:
        return _SUBNORMAL
    if cls is Inexact:
        return _INEXACT
    if cls is Rounded:
        return _ROUNDED
    if cls is Clamped:
        return _CLAMPED
    raise KeyError("invalid signal")


def _signal_class(i: int) -> type[ArithmeticError]:
    if i == _INVALID:
        return InvalidOperation
    if i == _FLOAT:
        return FloatOperation
    if i == _BY_ZERO:
        return DivisionByZero
    if i == _OVERFLOW:
        return Overflow
    if i == _UNDERFLOW:
        return Underflow
    if i == _SUBNORMAL:
        return Subnormal
    if i == _INEXACT:
        return Inexact
    if i == _ROUNDED:
        return Rounded
    return Clamped


def _raise_signal(i: int, text: str) -> None:
    if i == _INVALID:
        raise InvalidOperation(text)
    if i == _FLOAT:
        raise FloatOperation(text)
    if i == _BY_ZERO:
        raise DivisionByZero(text)
    if i == _OVERFLOW:
        raise Overflow(text)
    if i == _UNDERFLOW:
        raise Underflow(text)
    if i == _SUBNORMAL:
        raise Subnormal(text)
    if i == _INEXACT:
        raise Inexact(text)
    if i == _ROUNDED:
        raise Rounded(text)
    raise Clamped(text)


class _Signals:
    """ctx.flags and ctx.traps: a bool a signal."""

    def __init__(self) -> None:
        self._on: list[bool] = [False, False, False, False, False, False, False, False, False]
        self._invalid = 16  # the bit of InvalidOperation's first condition

    def __getitem__(self, cls: type[ArithmeticError]) -> bool:
        return self._on[_signal_index(cls)]

    def __setitem__(self, cls: type[ArithmeticError], value: bool) -> None:
        i = _signal_index(cls)
        self._on[i] = value
        if i == _INVALID:
            self._invalid = 1 if value else 16  # (all of its conditions, as CPython sets them)

    def __contains__(self, cls: type[ArithmeticError]) -> bool:
        _signal_index(cls)
        return True

    def __len__(self) -> int:
        return 9

    def __iter__(self) -> Iterator[type[ArithmeticError]]:
        for i in range(9):
            yield _signal_class(i)

    def copy(self) -> "_Signals":
        made = _Signals()
        made._on = list(self._on)
        made._invalid = self._invalid
        return made

    def __repr__(self) -> str:
        parts = [f"<class 'decimal.{_NAMES[i]}'>:{self._on[i]}" for i in range(9)]
        return "{" + ", ".join(parts) + "}"


def _listed(signals: _Signals) -> str:
    names: list[str] = []
    for bit in range(17):
        for i in range(9):
            if signals._on[i] and bit == (signals._invalid if i == _INVALID else _PLACE[i]):
                names.append(_NAMES[i])
    return "[" + ", ".join(names) + "]"


def _condition_bit(condition: str) -> int:
    if condition == "ConversionSyntax":
        return 1
    if condition == "DivisionImpossible":
        return 3
    if condition == "DivisionUndefined":
        return 4
    return 8


# -- ints and strings of digits -------------------------------------------------------------------

def _to_int(digits: str) -> int:
    """int(digits), of any length (int() stops at CPython's 4300)."""
    if len(digits) <= 4000:
        return int(digits)
    half = len(digits) // 2
    return _to_int(digits[:-half]) * _pow10(half) + _to_int(digits[-half:])


def _to_str(n: int) -> str:
    """str(n) of an int that is not negative, of any length."""
    if n.bit_length() <= 13000:
        return str(n)
    half = n.bit_length() * 3 // 20
    high, low = divmod(n, _pow10(half))
    return _to_str(high) + _to_str(low).zfill(half)


@cpp("snakehead::decimal::product", raises=False, allocates="allocates a str")
def _product(a: str, b: str, /) -> str:
    """the digits of the product of two numbers given by theirs, none with zeros in front but "0" itself"""
    ...


_MOST_DIGITS: Final = 10000000000  # past this no machine has the memory for an int, nor the time


def _room(n: int, context: "Context") -> None:
    """MemoryError, with InvalidOperation's flag as CPython sets it, where an operation would make n digits: too many"""
    if n > _MOST_DIGITS:
        context.flags[InvalidOperation] = True
        raise MemoryError


def _pow10(n: int) -> int:
    if n > _MOST_DIGITS:  # (a precision near MAX_PREC that a result would have to fill)
        raise MemoryError
    result = 1
    base = 10
    while n > 0:
        if n & 1:
            result *= base
        n >>= 1
        if n:
            base *= base
    return result


def _all_zeros(digits: str, start: int) -> bool:
    for i in range(start, len(digits)):
        if digits[i] != "0":
            return False
    return True


def _exact_half(digits: str, start: int) -> bool:
    return start < len(digits) and digits[start] == "5" and _all_zeros(digits, start + 1)


def _digits(s: str) -> str | None:
    """the ASCII digits of a run of decimal digits of any script, None where there is another"""
    if s.isascii():
        return s if not s or s.isdigit() else None
    out: list[str] = []
    for c in s:
        if not c.isdecimal():
            return None
        out.append(str(int(c)))
    return "".join(out)


def _parse(value: str) -> "Decimal | None":
    """the Decimal a string writes, None where it writes none (CPython's _parser)"""
    s = value.strip().replace("_", "")
    sign = 0
    if s and (s[0] == "+" or s[0] == "-"):
        if s[0] == "-":
            sign = 1
        s = s[1:]
    if not s:
        return None
    low = s.lower()
    if low == "inf" or low == "infinity":
        return _make(sign, "0", 0, "F")
    if low.startswith("nan") or low.startswith("snan"):
        signaling = low[0] == "s"
        payload = _digits(s[4:] if signaling else s[3:])
        if payload is None:
            return None
        return _make(sign, payload.lstrip("0"), 0, "N" if signaling else "n")
    exp_text = ""
    e = low.find("e")
    if e >= 0:
        exp_text = s[e + 1:]
        s = s[:e]
        exp_sign = ""
        if exp_text and (exp_text[0] == "+" or exp_text[0] == "-"):
            exp_sign = exp_text[0]
            exp_text = exp_text[1:]
        exp_digits = _digits(exp_text)
        if exp_digits is None or not exp_digits:
            return None
        exp_digits = exp_digits.lstrip("0")
        if len(exp_digits) > 19:
            return None
        exp_text = exp_sign + (exp_digits or "0")
    whole, _, fraction = s.partition(".")
    head = _digits(whole)
    tail = _digits(fraction)
    if head is None or tail is None or not (head or tail):
        return None
    exp = int(exp_text) if exp_text else 0
    if exp > MAX_EMAX or exp < MIN_ETINY:
        return None
    return _make(sign, (head + tail).lstrip("0") or "0", exp - len(tail), "")


# A coefficient of up to 18 digits is kept as an int as well, whose sums and products are ints of the machine mostly
_SMALL: Final = 1000000000000000000
_TENS = [1, 10, 100, 1000, 10000, 100000, 1000000, 10000000, 100000000, 1000000000, 10000000000, 100000000000, 1000000000000,
         10000000000000, 100000000000000, 1000000000000000, 10000000000000000, 100000000000000000, 1000000000000000000]


def _make(sign: int, digits: str, exp: int, special: str) -> "Decimal":
    d = Decimal(0)
    d._sign = sign
    d._digits = digits
    d._n = -1
    d._exp = exp
    d._special = special
    return d


def _made(sign: int, n: int, exp: int) -> "Decimal":
    """The number of the coefficient n, less than _SMALL"""
    d = Decimal(0)
    d._sign = sign
    d._n = n
    d._exp = exp
    return d


def _take(d: "Decimal", value: "str | float | Decimal | DecimalTuple | tuple[int, tuple[int, ...], int | str]", context: "Context | None") -> None:
    """What Decimal() was given, other than an int, as d"""
    if isinstance(value, str):
        made = _parse(value)
        if made is None:
            if context is None:
                context = getcontext()
            context._signal(_INVALID, "ConversionSyntax")
            context._check()
            made = _nan()
        d._sign = made._sign
        d._digits = made._digits
        d._n = made._n
        d._exp = made._exp
        d._special = made._special
    elif isinstance(value, float):
        if context is None:
            context = getcontext()
        context._signal(_FLOAT, "FloatOperation")
        context._check()
        exact = _exact_float(value)
        d._sign = exact._sign
        d._digits = exact._digits
        d._n = exact._n
        d._exp = exact._exp
        d._special = exact._special
    elif isinstance(value, Decimal):
        d._sign = value._sign
        d._digits = value._digits
        d._n = value._n
        d._exp = value._exp
        d._special = value._special
    else:
        if isinstance(value, DecimalTuple):
            parts = _from_parts(value.sign, value.digits, value.exponent)
        else:
            parts = _from_parts(value[0], value[1], value[2])
        d._sign = parts._sign
        d._digits = parts._digits
        d._n = parts._n
        d._exp = parts._exp
        d._special = parts._special


def _nan() -> "Decimal":
    return _make(0, "", 0, "n")


def _infinity(sign: int) -> "Decimal":
    return _make(sign, "0", 0, "F")


def _from_int(n: int) -> "Decimal":
    if -_SMALL < n < _SMALL:
        return _made(1, -n, 0) if n < 0 else _made(0, n, 0)
    return _make(1 if n < 0 else 0, _to_str(-n if n < 0 else n), 0, "")


def _exact_float(x: float) -> "Decimal":
    """the Decimal of exactly the float's value (CPython's from_float)"""
    text = repr(x)
    if text == "nan":
        return _nan()
    if text == "inf":
        return _infinity(0)
    if text == "-inf":
        return _infinity(1)
    sign = 1 if text.startswith("-") else 0
    mantissa, exp = math.frexp(abs(x))
    n = int(mantissa * 9007199254740992.0)  # 2**53: abs(x) is n * 2**exp
    exp -= 53
    if not n:
        return _make(sign, "0", 0, "")
    while exp < 0 and not n & 1:
        n >>= 1
        exp += 1
    if exp >= 0:
        return _make(sign, _to_str(n << exp), 0, "")
    return _make(sign, _to_str(n * _five(-exp)), exp, "")


def _five(n: int) -> int:
    result = 1
    for _ in range(n):
        result *= 5
    return result


def _from_parts(sign: int, digits: tuple[int, ...], exponent: int | str) -> "Decimal":
    """Decimal((sign, digits, exponent))"""
    if sign != 0 and sign != 1:
        raise ValueError("sign must be an integer with the value 0 or 1")
    for digit in digits:
        if not 0 <= digit <= 9:
            raise ValueError("coefficient must be a tuple of digits")
    text = "".join([str(digit) for digit in digits]).lstrip("0")
    if isinstance(exponent, str):
        if exponent == "F":
            return _infinity(sign)
        if exponent != "n" and exponent != "N":
            raise ValueError("string argument in the third position must be 'F', 'n' or 'N'")
        return _make(sign, text, 0, exponent)
    return _make(sign, text or "0", exponent, "")


def _operand(other: "Decimal | int") -> "Decimal":
    if isinstance(other, int):
        return _from_int(other)
    return other


# -- integer approximations for sqrt, exp, ln and powers (_pydecimal's) -------------------------------

def _sqrt_nearest(n: int, a: int) -> int:
    """Closest integer to the square root of the positive integer n, from the approximation a."""
    if n <= 0 or a <= 0:
        raise ValueError("Both arguments to _sqrt_nearest should be positive.")
    b = 0
    while a != b:
        b, a = a, (a - (-n // a)) >> 1
    return a


def _rshift_nearest(x: int, shift: int) -> int:
    b, q = 1 << shift, x >> shift
    return q + (1 if 2 * (x & (b - 1)) + (q & 1) > b else 0)


def _div_nearest(a: int, b: int) -> int:
    """Closest integer to a/b, halves to even."""
    q, r = divmod(a, b)
    return q + (1 if 2 * r + (q & 1) > b else 0)


def _ilog(x: int, M: int, L: int = 8) -> int:
    """Integer approximation to M*log(x/M)."""
    y = x - M
    R = 0
    while (R <= L and abs(y) << (L - R) >= M) or (R > L and abs(y) >> (R - L) >= M):
        y = _div_nearest((M * y) << 1, M + _sqrt_nearest(M * (M + _rshift_nearest(y, R)), M))
        R += 1
    T = -(-10 * len(_to_str(M)) // (3 * L))
    yshift = _rshift_nearest(y, R)
    w = _div_nearest(M, T)
    for k in range(T - 1, 0, -1):
        w = _div_nearest(M, k) - _div_nearest(yshift * w, M)
    return _div_nearest(w * y, M)


_log10_known = ["23025850929940456840179914546843642076011014886"]  # the digits of log(10) found so far


def _log10_digits(p: int) -> int:
    """floor(10**p * log(10))"""
    if p < 0:
        raise ValueError("p should be nonnegative")
    digits = _log10_known[0]
    if p >= len(digits):
        extra = 3
        while True:
            M = _pow10(p + extra + 2)
            digits = _to_str(_div_nearest(_ilog(10 * M, M), 100))
            if digits[-extra:] != "0" * extra:
                break
            extra += 3
        digits = digits.rstrip("0")[:-1]
        _log10_known[0] = digits
    return _to_int(digits[:p + 1])


def _dlog10(c: int, e: int, p: int) -> int:
    """10**p * log10(c*10**e), within 1"""
    p += 2
    length = len(_to_str(c))
    f = e + length - (1 if e + length >= 1 else 0)
    if p > 0:
        M = _pow10(p)
        k = e + p - f
        if k >= 0:
            c *= _pow10(k)
        else:
            c = _div_nearest(c, _pow10(-k))
        log_d = _ilog(c, M)
        log_10 = _log10_digits(p)
        log_d = _div_nearest(log_d * M, log_10)
        log_tenpower = f * M
    else:
        log_d = 0
        log_tenpower = _div_nearest(f, _pow10(-p))
    return _div_nearest(log_tenpower + log_d, 100)


def _dlog(c: int, e: int, p: int) -> int:
    """10**p * log(c*10**e), within 1"""
    p += 2
    length = len(_to_str(c))
    f = e + length - (1 if e + length >= 1 else 0)
    if p > 0:
        k = e + p - f
        if k >= 0:
            c *= _pow10(k)
        else:
            c = _div_nearest(c, _pow10(-k))
        log_d = _ilog(c, _pow10(p))
    else:
        log_d = 0
    f_log_ten = 0
    if f:
        extra = len(_to_str(abs(f))) - 1
        if p + extra >= 0:
            f_log_ten = _div_nearest(f * _log10_digits(p + extra), _pow10(extra))
    return _div_nearest(f_log_ten + log_d, 100)


def _iexp(x: int, M: int, L: int = 8) -> int:
    """M*exp(x/M) for small x/M"""
    R = ((x << L) // M).bit_length()
    T = -(-10 * len(_to_str(M)) // (3 * L))
    y = _div_nearest(x, T)
    Mshift = M << R
    for i in range(T - 1, 0, -1):
        y = _div_nearest(x * (Mshift + y), Mshift * i)
    for k in range(R - 1, -1, -1):
        Mshift = M << (k + 2)
        y = _div_nearest(y * (y + Mshift), Mshift)
    return M + y


def _dexp(c: int, e: int, p: int) -> tuple[int, int]:
    """d, f with 10**(p-1) <= d <= 10**p and d*10**f close to exp(c*10**e)"""
    p += 2
    extra = max(0, e + len(_to_str(abs(c))) - (0 if c < 0 else 1))
    q = p + extra
    shift = e + q
    if shift >= 0:
        cshift = c * _pow10(shift)
    else:
        cshift = c // _pow10(-shift)
    quot, rem = divmod(cshift, _log10_digits(q))
    rem = _div_nearest(rem, _pow10(extra))
    return _div_nearest(_iexp(rem, _pow10(p)), 1000), quot - p + 3


def _dpower(xc: int, xe: int, yc: int, ye: int, p: int) -> tuple[int, int]:
    """c, e with c*10**e close to (xc*10**xe)**(yc*10**ye), c of p digits"""
    b = len(_to_str(abs(yc))) + ye
    lxc = _dlog(xc, xe, p + b + 1)
    shift = ye - b
    if shift >= 0:
        pc = lxc * yc * _pow10(shift)
    else:
        pc = _div_nearest(lxc * yc, _pow10(-shift))
    if pc == 0:
        if (len(_to_str(xc)) + xe >= 1) == (yc > 0):  # x**y > 1
            coeff, exp = _pow10(p - 1) + 1, 1 - p
        else:
            coeff, exp = _pow10(p) - 1, -p
    else:
        coeff, exp = _dexp(pc, -(p + 1), p + 1)
        coeff = _div_nearest(coeff, 10)
        exp += 1
    return coeff, exp


# -- format specifications ------------------------------------------------------------------------------

class _Spec:
    """A format specification, as _pydecimal's _parse_format_specifier gives it."""

    def __init__(self, text: str) -> None:
        self.fill = " "
        self.align = ">"
        self.sign = "-"
        self.no_neg_0 = False
        self.alt = False
        self.zeropad = False
        self.minimumwidth = 0
        self.thousands_sep = ""
        self.precision = -1  # none
        self.frac_separators = ""
        self.kind = ""
        i = 0
        n = len(text)
        fill_given = False
        align_given = False
        if n >= 2 and text[1] in "<>=^":
            self.fill = text[0]
            self.align = text[1]
            fill_given = align_given = True
            i = 2
        elif n >= 1 and text[0] in "<>=^":
            self.align = text[0]
            align_given = True
            i = 1
        if i < n and text[i] in "-+ ":
            self.sign = text[i]
            i += 1
        if i < n and text[i] == "z":
            self.no_neg_0 = True
            i += 1
        if i < n and text[i] == "#":
            self.alt = True
            i += 1
        if i < n and text[i] == "0":
            self.zeropad = True
            i += 1
        start = i
        while i < n and text[i].isdecimal():
            i += 1
        if i > start:
            self.minimumwidth = int(text[start:i])
        if i < n and text[i] in ",_":
            self.thousands_sep = text[i]
            i += 1
        if i + 1 < n and text[i] == "." and (text[i + 1].isdecimal() or text[i + 1] in ",_"):
            i += 1
            start = i
            while i < n and text[i].isdecimal():
                i += 1
            if i > start:
                self.precision = int(text[start:i])
            if i < n and text[i] in ",_":
                self.frac_separators = text[i]
                i += 1
        if i < n and text[i] in "eEfFgGn%":
            self.kind = text[i]
            i += 1
        if i != n:
            raise ValueError("invalid format string")
        if self.zeropad and (fill_given or align_given):
            raise ValueError("invalid format string")
        if self.precision == 0 and self.kind in ["", "g", "G", "n"]:
            self.precision = 1
        if self.kind == "n":  # in the "C" locale, which is the one a program has
            self.kind = "g"
            if self.thousands_sep:
                raise ValueError("invalid format string")

    def signed(self, negative: int) -> str:
        if negative:
            return "-"
        return "" if self.sign == "-" else self.sign

    def aligned(self, sign: str, body: str) -> str:
        padding = self.fill * (self.minimumwidth - len(sign) - len(body))
        if self.align == "<":
            return sign + body + padding
        if self.align == ">":
            return padding + sign + body
        if self.align == "=":
            return sign + padding + body
        half = len(padding) // 2
        return padding[:half] + sign + body + padding[half:]

    def grouped(self, digits: str, min_width: int) -> str:
        """digits with the thousands separators, padded with zeros to min_width"""
        sep = self.thousands_sep
        if not sep:
            return "0" * (min_width - len(digits)) + digits
        groups: list[str] = []
        while True:
            length = min(max(len(digits), min_width, 1), 3)
            groups.append("0" * (length - len(digits)) + digits[-length:])
            digits = digits[:-length]
            min_width -= length
            if not digits and min_width <= 0:
                break
            min_width -= len(sep)
        groups.reverse()
        return sep.join(groups)


class Decimal:
    """Floating point class for decimal arithmetic."""

    def __init__(self, value: "str | int | float | Decimal | DecimalTuple | tuple[int, tuple[int, ...], int | str]" = "0",
                 context: "Context | None" = None) -> None:
        """Create a decimal point instance.

        >>> Decimal('3.14')              # string input
        Decimal('3.14')
        """
        self._sign = 0
        self._n = 0        # the coefficient where it is less than _SMALL and that is known, else -1
        self._digits = ""  # its digits, "" where they are _n's (_int); a NaN's payload
        self._exp = 0
        self._special = ""  # "" finite, "F" infinity, "n" NaN, "N" signaling NaN
        if isinstance(value, int):
            if value:
                self._sign = 1 if value < 0 else 0
                n = -value if value < 0 else value
                if n < _SMALL:
                    self._n = n
                else:
                    self._n = -1
                    self._digits = _to_str(n)
        else:
            _take(self, value, context)

    @property
    def _int(self) -> str:
        """The coefficient's digits; a NaN's payload"""
        if self._n >= 0 and not self._digits:
            self._digits = str(self._n)
        return self._digits

    def _small(self) -> int:
        """The coefficient of a number where it is less than _SMALL, else -1"""
        if self._n < 0 and not self._special and len(self._digits) <= 18:
            self._n = int(self._digits)
        return self._n

    def _fit(self, context: "Context") -> "Decimal":
        """self._fix(context), of a number just made, which is the number itself mostly"""
        if self._n >= 0 and -1000 <= self._exp <= 1000 and context._takes_small():
            return self
        return self._fix(context)

    @classmethod
    def from_float(cls, f: "int | float") -> "Decimal":
        """The Decimal of exactly the value of a float or an int."""
        if isinstance(f, int):
            return _from_int(f)
        return _exact_float(f)

    @classmethod
    def from_number(cls, number: "int | float | Decimal") -> "Decimal":
        """Decimal(number)"""
        return Decimal(number)

    def as_tuple(self) -> DecimalTuple:
        """The sign, the digits and the exponent."""
        digits = tuple([int(c) for c in self._int])
        if self._special:
            return DecimalTuple(self._sign, digits, self._special)
        return DecimalTuple(self._sign, digits, self._exp)

    # -- what a value is -----------------------------------------------------------------------

    def _copy(self) -> "Decimal":
        return self._signed(self._sign)

    def _signed(self, sign: int) -> "Decimal":
        d = _make(sign, self._digits, self._exp, self._special)
        d._n = self._n
        return d

    def _isnan(self) -> int:
        """0 if a number, 1 if NaN, 2 if sNaN"""
        if self._special == "n":
            return 1
        if self._special == "N":
            return 2
        return 0

    def _isinfinity(self) -> int:
        """0 if finite or not a number, 1 if +INF, -1 if -INF"""
        if self._special == "F":
            return -1 if self._sign else 1
        return 0

    def is_finite(self) -> bool:
        return not self._special

    def is_infinite(self) -> bool:
        return self._special == "F"

    def is_nan(self) -> bool:
        return self._special == "n" or self._special == "N"

    def is_qnan(self) -> bool:
        return self._special == "n"

    def is_snan(self) -> bool:
        return self._special == "N"

    def is_signed(self) -> bool:
        return self._sign == 1

    def is_zero(self) -> bool:
        return self._n == 0 or (not self._special and self._digits == "0")

    def is_canonical(self) -> bool:
        return True

    def __bool__(self) -> bool:
        """Return True if self is nonzero; NaNs and infinities are considered nonzero."""
        return not self.is_zero()

    def adjusted(self) -> int:
        """Return the adjusted exponent of self"""
        if self._special:
            return 0
        return self._exp + len(self._int) - 1

    # -- NaNs, fitting to the context ------------------------------------------------------------

    def _fix_nan(self, context: "Context") -> "Decimal":
        """Decapitate the payload of a NaN to fit the context"""
        payload = self._int
        longest = context.prec - context.clamp
        if len(payload) > longest:
            payload = payload[len(payload) - longest:].lstrip("0")
            return _make(self._sign, payload, 0, self._special)
        return self._copy()

    def _nans(self, other: "Decimal | None", context: "Context") -> "Decimal | None":
        """the NaN that an operation on these gives, None where neither is one"""
        mine = self._isnan()
        theirs = 0 if other is None else other._isnan()
        if not mine and not theirs:
            return None
        if mine == 2:
            context._signal(_INVALID, "InvalidOperation")
            return _make(self._sign, self._int, 0, "n")._fix_nan(context)
        if theirs == 2 and other is not None:
            context._signal(_INVALID, "InvalidOperation")
            return _make(other._sign, other._int, 0, "n")._fix_nan(context)
        if mine or other is None:
            return self._fix_nan(context)
        return other._fix_nan(context)

    def _round_down(self, prec: int) -> int:
        return 0 if _all_zeros(self._int, prec) else -1

    def _round_half_up(self, prec: int) -> int:
        if prec < len(self._int) and self._int[prec] in "56789":
            return 1
        return self._round_down(prec)

    def _round_by(self, rounding: str, prec: int) -> int:
        """1 to round up (away from zero), 0 to truncate with only zeros lost, -1 to truncate
        with something lost"""
        if rounding == ROUND_HALF_EVEN:
            if _exact_half(self._int, prec) and (prec == 0 or self._int[prec - 1] in "02468"):
                return -1
            return self._round_half_up(prec)
        if rounding == ROUND_HALF_UP:
            return self._round_half_up(prec)
        if rounding == ROUND_DOWN:
            return self._round_down(prec)
        if rounding == ROUND_UP:
            return -self._round_down(prec)
        if rounding == ROUND_HALF_DOWN:
            if _exact_half(self._int, prec):
                return -1
            return self._round_half_up(prec)
        if rounding == ROUND_CEILING:
            return self._round_down(prec) if self._sign else -self._round_down(prec)
        if rounding == ROUND_FLOOR:
            return -self._round_down(prec) if self._sign else self._round_down(prec)
        if rounding == ROUND_05UP:
            if prec and self._int[prec - 1] not in "05":
                return self._round_down(prec)
            return -self._round_down(prec)
        raise TypeError(rounding + ": invalid rounding mode")

    def _overflow(self, context: "Context") -> "Decimal":
        context._signal(_OVERFLOW, "Overflow")
        r = context.rounding
        away = (r == ROUND_HALF_UP or r == ROUND_HALF_EVEN or r == ROUND_HALF_DOWN or r == ROUND_UP
                or (r == ROUND_CEILING and not self._sign) or (r == ROUND_FLOOR and self._sign == 1))
        if away:
            return _infinity(self._sign)
        return _make(self._sign, "9" * context.prec, context.Emax - context.prec + 1, "")

    def _fix(self, context: "Context") -> "Decimal":
        """Round if it is necessary to keep self within prec precision, and fix the exponent."""
        if self._special:
            if self._isnan():
                return self._fix_nan(context)
            return self._copy()
        etiny = context.Etiny()
        etop = context.Etop()
        zero = self._int == "0"
        if zero:
            exp_max = etop if context.clamp else context.Emax
            new_exp = min(max(self._exp, etiny), exp_max)
            if new_exp != self._exp:
                context._signal(_CLAMPED, "Clamped")
                return _make(self._sign, "0", new_exp, "")
            return self._copy()
        exp_min = len(self._int) + self._exp - context.prec
        if exp_min > etop:
            over = self._overflow(context)
            context._signal(_INEXACT, "Inexact")
            context._signal(_ROUNDED, "Rounded")
            return over
        subnormal = exp_min < etiny
        if subnormal:
            exp_min = etiny
        if self._exp < exp_min:
            x = self
            digits = len(x._int) + x._exp - exp_min
            if digits < 0:
                x = _make(self._sign, "1", exp_min - 1, "")
                digits = 0
            changed = x._round_by(context.rounding, digits)
            coeff = x._int[:digits] or "0"
            if changed > 0:
                coeff = _to_str(_to_int(coeff) + 1)
                if len(coeff) > context.prec:
                    coeff = coeff[:-1]
                    exp_min += 1
            if exp_min > etop:
                ans = self._overflow(context)
            else:
                ans = _make(self._sign, coeff, exp_min, "")
            if changed and subnormal:
                context._signal(_UNDERFLOW, "Underflow")
            if subnormal:
                context._signal(_SUBNORMAL, "Subnormal")
            if changed:
                context._signal(_INEXACT, "Inexact")
            context._signal(_ROUNDED, "Rounded")
            if ans.is_zero():
                context._signal(_CLAMPED, "Clamped")
            return ans
        if subnormal:
            context._signal(_SUBNORMAL, "Subnormal")
        if context.clamp == 1 and self._exp > etop:
            context._signal(_CLAMPED, "Clamped")
            return _make(self._sign, self._int + "0" * (self._exp - etop), etop, "")
        return self._copy()

    def _rescale(self, exp: int, rounding: str) -> "Decimal":
        """self with the exponent exp, padded with zeros or rounded; no flags"""
        if self._special:
            return self._copy()
        if self._int == "0":
            return _make(self._sign, "0", exp, "")
        if self._exp >= exp:
            return _make(self._sign, self._int + "0" * (self._exp - exp), exp, "")
        x = self
        digits = len(x._int) + x._exp - exp
        if digits < 0:
            x = _make(self._sign, "1", exp - 1, "")
            digits = 0
        changed = x._round_by(rounding, digits)
        coeff = x._int[:digits] or "0"
        if changed == 1:
            coeff = _to_str(_to_int(coeff) + 1)
        return _make(self._sign, coeff, exp, "")

    # -- comparisons ------------------------------------------------------------------------------

    def _cmp(self, other: "Decimal") -> int:
        """-1, 0 or 1 of two that are not NaNs"""
        a = self._small()
        b = other._small()
        apart = self._exp - other._exp
        if a >= 0 and b >= 0 and -18 <= apart <= 18:
            if apart > 0:
                a *= _TENS[apart]
            elif apart < 0:
                b *= _TENS[-apart]
            if self._sign:
                a = -a
            if other._sign:
                b = -b
            return 0 if a == b else -1 if a < b else 1
        if self._special or other._special:
            mine = self._isinfinity()
            theirs = other._isinfinity()
            if mine == theirs:
                return 0
            return -1 if mine < theirs else 1
        if self._int == "0":
            if other._int == "0":
                return 0
            return 1 if other._sign else -1
        sign = -1 if self._sign else 1
        if other._int == "0":
            return sign
        if other._sign < self._sign:
            return -1
        if self._sign < other._sign:
            return 1
        mine = self.adjusted()
        theirs = other.adjusted()
        if mine == theirs:
            left = self._int + "0" * (self._exp - other._exp)
            right = other._int + "0" * (other._exp - self._exp)
            if left == right:
                return 0
            return -sign if left < right else sign
        return sign if mine > theirs else -sign

    def _ordered(self, other: "Decimal | int | float | Rational") -> "int | None":
        """_cmp for < <= > >=, None where a NaN answers them all False"""
        if isinstance(other, Rational):
            return self._cmp_rational(other)
        context = getcontext()
        if isinstance(other, int):
            right = _from_int(other)
        elif isinstance(other, float):
            context.flags[FloatOperation] = True
            right = _exact_float(other)
        else:
            right = other
        if self.is_nan() or right.is_nan():
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return None
        return self._cmp(right)

    def _ordered_float(self, other: "Decimal | int | float | Rational") -> None:
        """< of a float raises where FloatOperation is trapped"""
        if isinstance(other, float):
            context = getcontext()
            context._signal(_FLOAT, "FloatOperation")
            context._check()

    def __eq__(self, other: object) -> bool:
        if isinstance(other, Decimal):
            right = other
        elif isinstance(other, int):
            right = _from_int(other)
        elif isinstance(other, float):
            getcontext().flags[FloatOperation] = True
            right = _exact_float(other)
        elif isinstance(other, Rational):
            # self == n / d is self * d == n
            n, d = other._snakehead_ratio()
            right = _from_int(n)
            if not self._special:
                left = _make(self._sign, _to_str(_to_int(self._int) * d), self._exp, "")
                return left._cmp(right) == 0
        else:
            return NotImplemented
        if self.is_snan() or right.is_snan():
            context = getcontext()
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return False
        if self.is_nan() or right.is_nan():
            return False
        return self._cmp(right) == 0

    def _cmp_rational(self, other: Rational) -> "int | None":
        """-1, 0 or 1 of self and n / d, None of a NaN"""
        if self.is_nan():
            context = getcontext()
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return None
        if self.is_infinite():
            return -1 if self._sign else 1
        # self < n / d is self * d < n
        n, d = other._snakehead_ratio()
        left = _make(self._sign, _to_str(_to_int(self._int) * d), self._exp, "")
        return left._cmp(_from_int(n))

    def __lt__(self, other: "Decimal | int | float | Rational") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c < 0

    def __le__(self, other: "Decimal | int | float | Rational") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c <= 0

    def __gt__(self, other: "Decimal | int | float | Rational") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c > 0

    def __ge__(self, other: "Decimal | int | float | Rational") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c >= 0

    def __hash__(self) -> int:
        if self._special:
            if self.is_snan():
                raise TypeError("Cannot hash a signaling NaN value")
            if self.is_nan():
                return 0
            return -_PyHASH_INF if self._sign else _PyHASH_INF
        if self._exp >= 0:
            exp_hash = pow(10, self._exp, _PyHASH_MODULUS)
        else:
            inverse = pow(10, _PyHASH_MODULUS - 2, _PyHASH_MODULUS)
            exp_hash = pow(inverse, -self._exp, _PyHASH_MODULUS)
        h = _to_int(self._int) * exp_hash % _PyHASH_MODULUS
        answer = -h if self._sign and self._int != "0" else h
        return -2 if answer == -1 else answer

    def compare(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """-1, 0 or 1 as self is below, equal to or above other; NaN where one is a NaN"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        nan = self._nans(right, context)
        if nan is not None:
            context._check()
            return nan
        return _from_int(self._cmp(right))

    def _total(self, other: "Decimal") -> int:
        if self._sign != other._sign:
            return -1 if self._sign else 1
        sign = -1 if self._sign else 1
        mine = self._isnan()
        theirs = other._isnan()
        if mine or theirs:
            if mine == theirs:
                a = len(self._int)
                b = len(other._int)
                if a < b or (a == b and self._int < other._int):
                    return -sign
                if a > b or (a == b and self._int > other._int):
                    return sign
                return 0
            if mine == 1:
                return sign
            if theirs == 1:
                return -sign
            return sign if mine == 2 else -sign
        c = self._cmp(other)
        if c:
            return c
        if self._exp < other._exp:
            return -sign
        if self._exp > other._exp:
            return sign
        return 0

    def compare_total(self, other: "Decimal | int") -> "Decimal":
        """Compares self to other using the abstract representations."""
        return _from_int(self._total(_operand(other)))

    def max(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        return self._extreme(_operand(other), 1, context)

    def min(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        return self._extreme(_operand(other), -1, context)

    def _extreme(self, other: "Decimal", which: int, context: "Context | None") -> "Decimal":
        if context is None:
            context = getcontext()
        mine = self._isnan()
        theirs = other._isnan()
        answer = self
        if mine or theirs:
            if theirs == 1 and not mine:
                answer = self._fix(context)
            elif mine == 1 and not theirs:
                answer = other._fix(context)
            else:
                nan = self._nans(other, context)
                answer = nan if nan is not None else self._copy()
        else:
            c = self._cmp(other)
            if c == 0:
                c = self._total(other)
            answer = self._fix(context) if (c >= 0) == (which > 0) else other._fix(context)
        context._check()
        return answer

    def compare_signal(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """compare(), where a NaN of either kind is an invalid operation"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        nan = self._nans(right, context)
        if nan is not None:
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return nan
        return _from_int(self._cmp(right))

    def compare_total_mag(self, other: "Decimal | int") -> "Decimal":
        """compare_total() of the two without their signs"""
        return _from_int(self.copy_abs()._total(_operand(other).copy_abs()))

    def max_mag(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        return self._extreme_mag(_operand(other), 1, context)

    def min_mag(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        return self._extreme_mag(_operand(other), -1, context)

    def _extreme_mag(self, other: "Decimal", which: int, context: "Context | None") -> "Decimal":
        if context is None:
            context = getcontext()
        mine = self._isnan()
        theirs = other._isnan()
        if mine or theirs:
            answer = self
            if theirs == 1 and not mine:
                answer = self._fix(context)
            elif mine == 1 and not theirs:
                answer = other._fix(context)
            else:
                nan = self._nans(other, context)
                answer = nan if nan is not None else self._copy()
        else:
            c = self.copy_abs()._cmp(other.copy_abs())
            if c == 0:
                c = self._total(other)
            answer = self._fix(context) if (c >= 0) == (which > 0) else other._fix(context)
        context._check()
        return answer

    def fma(self, other: "Decimal | int", third: "Decimal | int",
            context: "Context | None" = None) -> "Decimal":
        """self * other + third, the product not rounded"""
        right = _operand(other)
        last = _operand(third)
        if context is None:
            context = getcontext()
        # where the product is an invalid operation, the third is not looked at
        invalid = (self.is_snan() or right.is_snan()
                   or (self.is_infinite() and right.is_zero()) or (right.is_infinite() and self.is_zero()))
        ans = self._exact_product(right, context)
        if not invalid:
            ans = ans._add(last, context)
        context._check()
        return ans

    def _exact_product(self, other: "Decimal", context: "Context") -> "Decimal":
        sign = self._sign ^ other._sign
        if self._special or other._special:
            nan = self._nans(other, context)
            if nan is not None:
                return nan
            if (self._isinfinity() and not other) or (other._isinfinity() and not self):
                context._signal(_INVALID, "InvalidOperation")
                return _nan()
            return _infinity(sign)
        return _make(sign, _product(self._int, other._int), self._exp + other._exp, "")

    # -- the neighbours, classes and logical operations --------------------------------------------

    def is_normal(self, context: "Context | None" = None) -> bool:
        if self._special or self.is_zero():
            return False
        if context is None:
            context = getcontext()
        return context.Emin <= self.adjusted()

    def is_subnormal(self, context: "Context | None" = None) -> bool:
        if self._special or self.is_zero():
            return False
        if context is None:
            context = getcontext()
        return self.adjusted() < context.Emin

    def number_class(self, context: "Context | None" = None) -> str:
        if self.is_snan():
            return "sNaN"
        if self.is_qnan():
            return "NaN"
        sign = "-" if self._sign else "+"
        if self.is_infinite():
            return sign + "Infinity"
        if self.is_zero():
            return sign + "Zero"
        if self.is_subnormal(context):
            return sign + "Subnormal"
        return sign + "Normal"

    def radix(self) -> "Decimal":
        return Decimal(10)

    def logb(self, context: "Context | None" = None) -> "Decimal":
        """the adjusted exponent, as a Decimal"""
        if context is None:
            context = getcontext()
        nan = self._nans(None, context)
        if nan is not None:
            ans = nan
        elif self.is_infinite():
            ans = _infinity(0)
        elif self.is_zero():
            context._signal(_BY_ZERO, "DivisionByZero")
            ans = _infinity(1)
        else:
            ans = _from_int(self.adjusted())._fix(context)
        context._check()
        return ans

    def _islogical(self) -> bool:
        if self._special or self._sign or self._exp:
            return False
        for c in self._int:
            if c != "0" and c != "1":
                return False
        return True

    def _logical(self, other: "Decimal", op: str, context: "Context") -> "Decimal":
        if not self._islogical() or not other._islogical():
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return _nan()
        a = self._int[-context.prec:]
        b = other._int[-context.prec:]
        width = max(len(a), len(b))
        a = "0" * (width - len(a)) + a
        b = "0" * (width - len(b)) + b
        out: list[str] = []
        for i in range(width):
            x = a[i] == "1"
            y = b[i] == "1"
            bit = x and y if op == "&" else x or y if op == "|" else x != y
            out.append("1" if bit else "0")
        return _make(0, "".join(out).lstrip("0") or "0", 0, "")

    def logical_and(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        if context is None:
            context = getcontext()
        return self._logical(_operand(other), "&", context)

    def logical_or(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        if context is None:
            context = getcontext()
        return self._logical(_operand(other), "|", context)

    def logical_xor(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        if context is None:
            context = getcontext()
        return self._logical(_operand(other), "^", context)

    def logical_invert(self, context: "Context | None" = None) -> "Decimal":
        if context is None:
            context = getcontext()
        _room(context.prec, context)
        return self._logical(_make(0, "1" * context.prec, 0, ""), "^", context)

    def _next(self, rounding: str, context: "Context") -> "Decimal":
        """next_plus (ROUND_CEILING) or next_minus (ROUND_FLOOR) of a number"""
        away = 1 if rounding == ROUND_FLOOR else 0  # the sign of the direction
        if self.is_infinite():
            if self._sign == away:
                return self._copy()
            _room(context.prec, context)
            return _make(self._sign, "9" * context.prec, context.Etop(), "")
        work = context.copy()
        work._rounding = rounding
        work.clear_traps()
        fixed = self._fix(work)
        if fixed._cmp(self) != 0:
            return fixed
        _room(context.prec, context)
        return self._add(_make(away, "1", work.Etiny() - 1, ""), work)

    def next_plus(self, context: "Context | None" = None) -> "Decimal":
        """the smallest number of the context above self"""
        if context is None:
            context = getcontext()
        nan = self._nans(None, context)
        if nan is not None:
            context._check()
            return nan
        return self._next(ROUND_CEILING, context)

    def next_minus(self, context: "Context | None" = None) -> "Decimal":
        """the largest number of the context below self"""
        if context is None:
            context = getcontext()
        nan = self._nans(None, context)
        if nan is not None:
            context._check()
            return nan
        return self._next(ROUND_FLOOR, context)

    def next_toward(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """the number next to self in the direction of other"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        nan = self._nans(right, context)
        if nan is not None:
            context._check()
            return nan
        comparison = self._cmp(right)
        if comparison == 0:
            return self.copy_sign(right)
        ans = self._next(ROUND_CEILING if comparison < 0 else ROUND_FLOOR, context)
        if ans.is_infinite():
            context._signal(_OVERFLOW, "Overflow")
            context._signal(_INEXACT, "Inexact")
            context._signal(_ROUNDED, "Rounded")
        elif ans.adjusted() < context.Emin:
            context._signal(_UNDERFLOW, "Underflow")
            context._signal(_SUBNORMAL, "Subnormal")
            context._signal(_INEXACT, "Inexact")
            context._signal(_ROUNDED, "Rounded")
            if ans.is_zero():
                context._signal(_CLAMPED, "Clamped")
        context._check()
        return ans

    def remainder_near(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """self - other * n, n the integer nearest to self / other"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        ans = self._remainder_near(right, context)
        context._check()
        return ans

    def _remainder_near(self, other: "Decimal", context: "Context") -> "Decimal":
        nan = self._nans(other, context)
        if nan is not None:
            return nan
        if self.is_infinite():
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        if other.is_zero():
            context._signal(_INVALID, "DivisionUndefined" if self.is_zero() else "InvalidOperation")
            return _nan()
        if other.is_infinite():
            return self._fix(context)
        ideal = min(self._exp, other._exp)
        if self.is_zero():
            return _make(self._sign, "0", ideal, "")._fix(context)
        expdiff = self.adjusted() - other.adjusted()
        if expdiff >= context.prec + 1:
            context._signal(_INVALID, "DivisionImpossible")
            return _nan()
        if expdiff <= -2:
            return self._rescale(ideal, context.rounding)._fix(context)
        _room(abs(self._exp - other._exp), context)
        a = _to_int(self._int)
        b = _to_int(other._int)
        if self._exp >= other._exp:
            a *= _pow10(self._exp - other._exp)
        else:
            b *= _pow10(other._exp - self._exp)
        q, r = divmod(a, b)
        if 2 * r + (q & 1) > b:
            r -= b
            q += 1
        if len(_to_str(q)) > context.prec:
            context._signal(_INVALID, "DivisionImpossible")
            return _nan()
        sign = self._sign
        if r < 0:
            sign = 1 - sign
            r = -r
        return _make(sign, _to_str(r), ideal, "")._fix(context)

    def _shift_count(self, other: "Decimal", context: "Context") -> "int | None":
        """the places of rotate() and shift(): an integer of at most the precision, None where it is not"""
        if other._special or other._exp != 0 or other.adjusted() > 18:
            return None
        n = int(other)
        if not -context.prec <= n <= context.prec:
            return None
        return n

    def rotate(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """the digits of the coefficient, as wide as the precision, rotated (to the left if positive)"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        nan = self._nans(right, context)
        if nan is not None:
            context._check()
            return nan
        n = self._shift_count(right, context)
        if n is None:
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return _nan()
        if self.is_infinite():
            return self._copy()
        digits = self._int[-context.prec:]
        if n:
            _room(context.prec, context)
            digits = "0" * (context.prec - len(digits)) + digits
            digits = (digits[n:] + digits[:n]).lstrip("0") or "0"
        else:
            digits = digits.lstrip("0") or "0"
        return _make(self._sign, digits, self._exp, "")

    def shift(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """the digits of the coefficient shifted (to the left if positive), within the precision"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        nan = self._nans(right, context)
        if nan is not None:
            context._check()
            return nan
        n = self._shift_count(right, context)
        if n is None:
            context._signal(_INVALID, "InvalidOperation")
            context._check()
            return _nan()
        if self.is_infinite():
            return self._copy()
        digits = self._int[-context.prec:]
        if n < 0:
            digits = digits[:len(digits) + n] if -n < len(digits) else ""
        elif digits.lstrip("0"):
            digits = (digits + "0" * n)[-context.prec:]
        return _make(self._sign, digits.lstrip("0") or "0", self._exp, "")

    def scaleb(self, other: "Decimal | int", context: "Context | None" = None) -> "Decimal":
        """self * 10**other"""
        right = _operand(other)
        if context is None:
            context = getcontext()
        nan = self._nans(right, context)
        if nan is not None:
            context._check()
            return nan
        ans = self._copy()
        limit = 2 * (context.Emax + context.prec)
        if right._special or right._exp != 0 or right.adjusted() > 20 or not -limit <= int(right) <= limit:
            context._signal(_INVALID, "InvalidOperation")
            ans = _nan()
        elif not self.is_infinite():
            ans = _make(self._sign, self._int, self._exp + int(right), "")._fix(context)
        context._check()
        return ans

    # -- text -------------------------------------------------------------------------------------

    def _text(self, eng: bool, capitals: int) -> str:
        sign = "-" if self._sign else ""
        if self._special:
            if self._special == "F":
                return sign + "Infinity"
            if self._special == "n":
                return sign + "NaN" + self._int
            return sign + "sNaN" + self._int
        leftdigits = self._exp + len(self._int)
        if self._exp <= 0 and leftdigits > -6:
            dotplace = leftdigits
        elif not eng:
            dotplace = 1
        elif self._int == "0":
            dotplace = (leftdigits + 1) % 3 - 1
        else:
            dotplace = (leftdigits - 1) % 3 + 1
        if dotplace <= 0:
            intpart = "0"
            fracpart = "." + "0" * (-dotplace) + self._int
        elif dotplace >= len(self._int):
            intpart = self._int + "0" * (dotplace - len(self._int))
            fracpart = ""
        else:
            intpart = self._int[:dotplace]
            fracpart = "." + self._int[dotplace:]
        exp = ""
        if leftdigits != dotplace:
            e = leftdigits - dotplace
            exp = ("E" if capitals else "e") + ("+" if e >= 0 else "") + str(e)
        return sign + intpart + fracpart + exp

    def __str__(self) -> str:
        return self._text(False, getcontext().capitals)

    def __repr__(self) -> str:
        return "Decimal('" + self._text(False, getcontext().capitals) + "')"

    def to_eng_string(self, context: "Context | None" = None) -> str:
        """Convert to a string, using engineering notation if an exponent is needed."""
        if context is None:
            context = getcontext()
        return self._text(True, context.capitals)

    # -- arithmetic --------------------------------------------------------------------------------

    def _neg(self, context: "Context") -> "Decimal":
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                return nan
        if self.is_zero() and context.rounding != ROUND_FLOOR:
            ans = self.copy_abs()
        else:
            ans = self.copy_negate()
        return ans._fix(context)

    def _pos(self, context: "Context") -> "Decimal":
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                return nan
        if self.is_zero() and context.rounding != ROUND_FLOOR:
            return self.copy_abs()._fix(context)
        return self._fix(context)

    def _abs(self, context: "Context") -> "Decimal":
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                return nan
        if self._sign:
            return self._neg(context)
        return self._pos(context)

    def _add(self, other: "Decimal", context: "Context") -> "Decimal":
        a = self._small()
        b = other._small()
        apart = self._exp - other._exp
        if a >= 0 and b >= 0 and -18 <= apart <= 18 and context._prec >= 18:
            exp = self._exp
            if apart > 0:
                a *= _TENS[apart]
                exp = other._exp
            elif apart < 0:
                b *= _TENS[-apart]
            total = (-a if self._sign else a) + (-b if other._sign else b)
            if 0 < total < _SMALL:
                return _made(0, total, exp)._fit(context)
            if -_SMALL < total < 0:
                return _made(1, -total, exp)._fit(context)
        if self._special or other._special:
            nan = self._nans(other, context)
            if nan is not None:
                return nan
            if self._isinfinity():
                if self._sign != other._sign and other._isinfinity():
                    context._signal(_INVALID, "InvalidOperation")
                    return _nan()
                return self._copy()
            return other._copy()
        exp = min(self._exp, other._exp)
        negativezero = 1 if context.rounding == ROUND_FLOOR and self._sign != other._sign else 0
        mine_zero = self._int == "0"
        other_zero = other._int == "0"
        if mine_zero and other_zero:
            sign = min(self._sign, other._sign)
            if negativezero:
                sign = 1
            return _make(sign, "0", exp, "")._fix(context)
        if mine_zero:
            exp = max(exp, other._exp - context.prec - 1)
            _room(other._exp - exp, context)
            return other._rescale(exp, context.rounding)._fix(context)
        if other_zero:
            exp = max(exp, self._exp - context.prec - 1)
            _room(self._exp - exp, context)
            return self._rescale(exp, context.rounding)._fix(context)
        # align: the operand with the larger exponent is shifted to the other's, which is first
        # cut to a sticky 1 where it lies below what the precision can see
        high = self
        low = other
        if high._exp < low._exp:
            high = other
            low = self
        low_digits = low._int
        low_exp = low._exp
        reach = high._exp + min(-1, len(high._int) - context.prec - 2)
        if len(low_digits) + low_exp - 1 < reach:
            low_digits = "1"
            low_exp = reach
        shift = high._exp - low_exp
        if shift > 1000 and shift >= len(low_digits):
            # the digits of the one below those of the other: no arithmetic on the zeros between them
            _room(shift, context)
            if high._sign == low._sign:
                return _make(high._sign, high._int + low_digits.zfill(shift), low_exp, "")._fix(context)
            rest = _to_str(_pow10(len(low_digits)) - _to_int(low_digits)).zfill(len(low_digits))
            above = _to_int(high._int)
            top = "" if above == 1 else _to_str(above - 1)
            digits = (top + "9" * (shift - len(rest)) + rest).lstrip("0")
            return _make(high._sign, digits, low_exp, "")._fix(context)
        high_int = _to_int(high._int) * _pow10(shift)
        low_int = _to_int(low_digits)
        a = -high_int if high._sign else high_int
        b = -low_int if low._sign else low_int
        total = a + b
        if total == 0:
            return _make(negativezero, "0", exp, "")._fix(context)
        sign = 1 if total < 0 else 0
        if total < 0:
            total = -total
        return _make(sign, _to_str(total), low_exp, "")._fix(context)

    def _sub(self, other: "Decimal", context: "Context") -> "Decimal":
        if self._special or other._special:
            nan = self._nans(other, context)
            if nan is not None:
                return nan
        return self._add(other.copy_negate(), context)

    def _mul(self, other: "Decimal", context: "Context") -> "Decimal":
        sign = self._sign ^ other._sign
        if self._special or other._special:
            nan = self._nans(other, context)
            if nan is not None:
                return nan
            if (self._isinfinity() and not other) or (other._isinfinity() and not self):
                context._signal(_INVALID, "InvalidOperation")
                return _nan()
            return _infinity(sign)
        exp = self._exp + other._exp
        a = self._small()
        b = other._small()
        if a >= 0 and b >= 0:
            product = a * b
            if product < _SMALL:
                return _made(sign, product, exp)._fit(context)
        if self._int == "0" or other._int == "0":
            return _make(sign, "0", exp, "")._fix(context)
        if self._int == "1":
            return _make(sign, other._int, exp, "")._fix(context)
        if other._int == "1":
            return _make(sign, self._int, exp, "")._fix(context)
        return _make(sign, _product(self._int, other._int), exp, "")._fix(context)

    def _by_zero(self, sign: int, context: "Context") -> "Decimal":
        """x / 0"""
        context._signal(_BY_ZERO, "DivisionByZero")
        return _infinity(sign)

    def _truediv(self, other: "Decimal", context: "Context") -> "Decimal":
        sign = self._sign ^ other._sign
        if self._special or other._special:
            nan = self._nans(other, context)
            if nan is not None:
                return nan
            if self._isinfinity() and other._isinfinity():
                context._signal(_INVALID, "InvalidOperation")
                return _nan()
            if self._isinfinity():
                return _infinity(sign)
            context._signal(_CLAMPED, "Clamped")
            return _make(sign, "0", context.Etiny(), "")
        if other._int == "0":
            if self._int == "0":
                context._signal(_INVALID, "DivisionUndefined")
                return _nan()
            return self._by_zero(sign, context)
        if self._int == "0":
            exp = self._exp - other._exp
            coeff = 0
        else:
            # an exact quotient has at most so many digits (1 / b ends where b divides a power of 10, by which four
            # digits for each of b's are enough): it is looked for first where the precision is far above that, which
            # only an inexact one fills
            prec = context.prec
            enough = len(self._int) + 4 * len(other._int)
            exp, coeff, exact = self._quotient(other, enough if prec > 4 * enough + 1000 else prec)
            if not exact and prec > 4 * enough + 1000:
                _room(prec, context)
                exp, coeff, exact = self._quotient(other, prec)
        return _make(sign, _to_str(coeff), exp, "")._fix(context)

    def _quotient(self, other: "Decimal", prec: int) -> tuple[int, int, bool]:
        """the exponent and the coefficient of self / other (neither 0) to more than prec digits, the last one not
        0 or 5 where digits are lost, and whether none are"""
        shift = len(other._int) - len(self._int) + prec + 1
        exp = self._exp - other._exp - shift
        a = _to_int(self._int)
        b = _to_int(other._int)
        if shift >= 0:
            coeff, remainder = divmod(a * _pow10(shift), b)
        else:
            coeff, remainder = divmod(a, b * _pow10(-shift))
        if remainder:
            return (exp, coeff + 1 if coeff % 5 == 0 else coeff, False)
        ideal = self._exp - other._exp
        while exp < ideal and coeff % 10 == 0:
            coeff //= 10
            exp += 1
        return (exp, coeff, True)

    def _divide(self, other: "Decimal", context: "Context") -> "tuple[Decimal, Decimal]":
        """(self // other, self % other); neither is a NaN, self is finite and other not zero"""
        sign = self._sign ^ other._sign
        ideal_exp = self._exp if other._isinfinity() else min(self._exp, other._exp)
        expdiff = self.adjusted() - other.adjusted()
        if self.is_zero() or other._isinfinity() or expdiff <= -2:
            return (_make(sign, "0", 0, ""), self._rescale(ideal_exp, context.rounding))
        if expdiff <= context.prec:
            _room(abs(self._exp - other._exp), context)
            a = _to_int(self._int)
            b = _to_int(other._int)
            if self._exp >= other._exp:
                a *= _pow10(self._exp - other._exp)
            else:
                b *= _pow10(other._exp - self._exp)
            q, r = divmod(a, b)
            quotient = _to_str(q)
            if len(quotient) <= context.prec:
                return (_make(sign, quotient, 0, ""), _make(self._sign, _to_str(r), ideal_exp, ""))
        context._signal(_INVALID, "DivisionImpossible")
        return (_nan(), _nan())

    def _divmod(self, other: "Decimal", context: "Context") -> "tuple[Decimal, Decimal]":
        nan = self._nans(other, context)
        if nan is not None:
            return (nan, nan)
        sign = self._sign ^ other._sign
        if self._isinfinity():
            context._signal(_INVALID, "InvalidOperation")
            if other._isinfinity():
                return (_nan(), _nan())
            return (_infinity(sign), _nan())
        if other.is_zero():
            if self.is_zero():
                context._signal(_INVALID, "DivisionUndefined")
                return (_nan(), _nan())
            context._signal(_INVALID, "InvalidOperation")
            return (self._by_zero(sign, context), _nan())
        quotient, remainder = self._divide(other, context)
        if not other._isinfinity():  # (libmpdec leaves the zero of x // Infinity as it is)
            quotient = quotient._fix(context)
        return (quotient, remainder._fix(context))

    def _mod(self, other: "Decimal", context: "Context") -> "Decimal":
        nan = self._nans(other, context)
        if nan is not None:
            return nan
        if self._isinfinity():
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        if other.is_zero():
            context._signal(_INVALID, "DivisionUndefined" if self.is_zero() else "InvalidOperation")
            return _nan()
        return self._divide(other, context)[1]._fix(context)

    def _floordiv(self, other: "Decimal", context: "Context") -> "Decimal":
        nan = self._nans(other, context)
        if nan is not None:
            return nan
        if self._isinfinity():
            if other._isinfinity():
                context._signal(_INVALID, "InvalidOperation")
                return _nan()
            return _infinity(self._sign ^ other._sign)
        if other.is_zero():
            if self.is_zero():
                context._signal(_INVALID, "DivisionUndefined")
                return _nan()
            return self._by_zero(self._sign ^ other._sign, context)
        quotient = self._divide(other, context)[0]
        return quotient if other._isinfinity() else quotient._fix(context)

    def __neg__(self) -> "Decimal":
        context = getcontext()
        ans = self._neg(context)
        context._check()
        return ans

    def __pos__(self) -> "Decimal":
        context = getcontext()
        ans = self._pos(context)
        context._check()
        return ans

    def __abs__(self) -> "Decimal":
        context = getcontext()
        ans = self._abs(context)
        context._check()
        return ans

    def __add__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._add(_operand(other), context)
        context._check()
        return ans

    def __radd__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = self._add(_from_int(other), context)
        context._check()
        return ans

    def __sub__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._sub(_operand(other), context)
        context._check()
        return ans

    def __rsub__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = _from_int(other)._sub(self, context)
        context._check()
        return ans

    def __mul__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._mul(_operand(other), context)
        context._check()
        return ans

    def __rmul__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = self._mul(_from_int(other), context)
        context._check()
        return ans

    def __truediv__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._truediv(_operand(other), context)
        context._check()
        return ans

    def __rtruediv__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = _from_int(other)._truediv(self, context)
        context._check()
        return ans

    def __divmod__(self, other: "Decimal | int") -> "tuple[Decimal, Decimal]":
        context = getcontext()
        ans = self._divmod(_operand(other), context)
        context._check()
        return ans

    def __rdivmod__(self, other: int) -> "tuple[Decimal, Decimal]":
        context = getcontext()
        ans = _from_int(other)._divmod(self, context)
        context._check()
        return ans

    def __floordiv__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._floordiv(_operand(other), context)
        context._check()
        return ans

    def __rfloordiv__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = _from_int(other)._floordiv(self, context)
        context._check()
        return ans

    def __mod__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._mod(_operand(other), context)
        context._check()
        return ans

    def __rmod__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = _from_int(other)._mod(self, context)
        context._check()
        return ans

    # -- sqrt, exp, logarithms, powers -------------------------------------------------------------

    def _half_even(self, context: "Context") -> "Decimal":
        """self fitted to the context with ROUND_HALF_EVEN, whatever its rounding"""
        rounding = context._rounding
        context._rounding = ROUND_HALF_EVEN
        ans = self._fix(context)
        context._rounding = rounding
        return ans

    def _root(self, prec: int) -> tuple[int, int, bool]:
        """the exponent and the coefficient of the square root of self (above 0) to prec digits, the last one not 0
        or 5 where digits are lost, and whether none are"""
        e = self._exp >> 1
        c = _to_int(self._int)
        if self._exp & 1:
            c *= 10
            length = (len(self._int) >> 1) + 1
        else:
            length = (len(self._int) + 1) >> 1
        shift = prec - length
        exact = True
        if shift >= 0:
            c *= _pow10(2 * shift)
        else:
            c, remainder = divmod(c, _pow10(-2 * shift))
            exact = not remainder
        e -= shift
        n = _pow10(prec)
        while True:
            q = c // n
            if n <= q:
                break
            n = (n + q) >> 1
        exact = exact and n * n == c
        if exact:
            if shift >= 0:
                n //= _pow10(shift)
            else:
                n *= _pow10(-shift)
            e += shift
        elif n % 5 == 0:
            n += 1
        return (e, n, exact)

    def _sqrt(self, context: "Context") -> "Decimal":
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                return nan
            if self._isinfinity() and self._sign == 0:
                return self._copy()
        if self.is_zero():
            return _make(self._sign, "0", self._exp // 2, "")._fix(context)
        if self._sign == 1:
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        # an exact root has half the digits: looked for first where the precision is far above that
        prec = context.prec
        enough = len(self._int) + 1
        far = prec > 4 * enough + 1000
        e, n, exact = self._root(enough if far else prec + 1)
        if far and not exact:
            _room(prec, context)
            e, n, exact = self._root(prec + 1)
        return _make(0, _to_str(n), e, "")._half_even(context)

    def _expe(self, context: "Context") -> "Decimal":
        nan = self._nans(None, context)
        if nan is not None:
            return nan
        if self._isinfinity() == -1:
            return Decimal(0)
        if self.is_zero():
            return Decimal(1)
        if self._isinfinity() == 1:
            return self._copy()
        p = context.prec
        adj = self.adjusted()
        ans = self
        if self._sign == 0 and adj > len(str((context.Emax + 1) * 3)):
            ans = _make(0, "1", context.Emax + 1, "")
        elif self._sign == 1 and adj > len(str((-context.Etiny() + 1) * 3)):
            ans = _make(0, "1", context.Etiny() - 1, "")
        elif self._sign == 0 and adj < -p:
            ans = _make(0, "1" + "0" * (p - 1) + "1", -p, "")
        elif self._sign == 1 and adj < -p - 1:
            ans = _make(0, "9" * (p + 1), -p - 1, "")
        else:
            c = _to_int(self._int)
            if self._sign:
                c = -c
            extra = 3
            while True:
                coeff, exp = _dexp(c, self._exp, p + extra)
                if coeff % (5 * _pow10(len(_to_str(coeff)) - p - 1)):
                    break
                extra += 3
            ans = _make(0, _to_str(coeff), exp, "")
        return ans._half_even(context)

    def _ln_exp_bound(self) -> int:
        adj = self._exp + len(self._int) - 1
        if adj >= 1:
            return len(str(adj * 23 // 10)) - 1
        if adj <= -2:
            return len(str((-1 - adj) * 23 // 10)) - 1
        c = _to_int(self._int)
        if adj == 0:
            num = _to_str(c - _pow10(-self._exp))
            den = self._int
            return len(num) - len(den) - (1 if num < den else 0)
        return self._exp + len(_to_str(_pow10(-self._exp) - c)) - 1

    def _is_one(self) -> bool:
        return not self._special and self._sign == 0 and self._cmp(Decimal(1)) == 0

    def _ln(self, context: "Context") -> "Decimal":
        nan = self._nans(None, context)
        if nan is not None:
            return nan
        if self.is_zero():
            return _infinity(1)
        if self._isinfinity() == 1:
            return _infinity(0)
        if self._is_one():
            return Decimal(0)
        if self._sign == 1:
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        c = _to_int(self._int)
        p = context.prec
        places = p - self._ln_exp_bound() + 2
        while True:
            coeff = _dlog(c, self._exp, places)
            if coeff % (5 * _pow10(len(_to_str(abs(coeff))) - p - 1)):
                break
            places += 3
        return _make(1 if coeff < 0 else 0, _to_str(abs(coeff)), -places, "")._half_even(context)

    def _log10_exp_bound(self) -> int:
        adj = self._exp + len(self._int) - 1
        if adj >= 1:
            return len(str(adj)) - 1
        if adj <= -2:
            return len(str(-1 - adj)) - 1
        c = _to_int(self._int)
        if adj == 0:
            num = _to_str(c - _pow10(-self._exp))
            den = _to_str(231 * c)
            return len(num) - len(den) - (1 if num < den else 0) + 2
        num = _to_str(_pow10(-self._exp) - c)
        return len(num) + self._exp - (1 if num < "231" else 0) - 1

    def _log10(self, context: "Context") -> "Decimal":
        nan = self._nans(None, context)
        if nan is not None:
            return nan
        if self.is_zero():
            return _infinity(1)
        if self._isinfinity() == 1:
            return _infinity(0)
        if self._sign == 1:
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        if self._int.rstrip("0") == "1":
            ans = _from_int(self._exp + len(self._int) - 1)
        else:
            c = _to_int(self._int)
            p = context.prec
            places = p - self._log10_exp_bound() + 2
            while True:
                coeff = _dlog10(c, self._exp, places)
                if coeff % (5 * _pow10(len(_to_str(abs(coeff))) - p - 1)):
                    break
                places += 3
            ans = _make(1 if coeff < 0 else 0, _to_str(abs(coeff)), -places, "")
        return ans._half_even(context)

    def sqrt(self, context: "Context | None" = None) -> "Decimal":
        """Return the square root of self."""
        if context is None:
            context = getcontext()
        ans = self._sqrt(context)
        context._check()
        return ans

    def exp(self, context: "Context | None" = None) -> "Decimal":
        """Returns e ** self."""
        if context is None:
            context = getcontext()
        ans = self._expe(context)
        context._check()
        return ans

    def ln(self, context: "Context | None" = None) -> "Decimal":
        """Returns the natural (base e) logarithm of self."""
        if context is None:
            context = getcontext()
        ans = self._ln(context)
        context._check()
        return ans

    def log10(self, context: "Context | None" = None) -> "Decimal":
        """Returns the base 10 logarithm of self."""
        if context is None:
            context = getcontext()
        ans = self._log10(context)
        context._check()
        return ans

    def _isinteger(self) -> bool:
        if self._special:
            return False
        if self._exp >= 0:
            return True
        return _all_zeros(self._int, max(len(self._int) + self._exp, 0))

    def _iseven(self) -> bool:
        if self._int == "0" or self._exp > 0:
            return True
        k = len(self._int) - 1 + self._exp
        return k < 0 or self._int[k] in "02468"

    def _power_modulo(self, other: "Decimal", modulo: "Decimal", context: "Context") -> "Decimal":
        mine = self._isnan()
        theirs = other._isnan()
        third = modulo._isnan()
        if mine or theirs or third:
            for x in [self, other, modulo]:
                if x._isnan() == 2:
                    context._signal(_INVALID, "InvalidOperation")
                    return _make(x._sign, x._int, 0, "n")._fix_nan(context)
            if mine:
                return self._fix_nan(context)
            if theirs:
                return other._fix_nan(context)
            return modulo._fix_nan(context)
        if (not (self._isinteger() and other._isinteger() and modulo._isinteger())
                or (other._sign and not other.is_zero()) or modulo.is_zero() or modulo.adjusted() >= context.prec
                or (other.is_zero() and self.is_zero())):
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        sign = 0 if other._iseven() else self._sign
        m = abs(int(modulo))
        base = self.to_integral_value()
        exponent = other.to_integral_value()
        b = (_to_int(base._int) % m * pow(10, base._exp, m)) % m
        for _ in range(exponent._exp):
            b = pow(b, 10, m)
        b = pow(b, _to_int(exponent._int), m)
        return _make(sign, _to_str(b), 0, "")

    def _pow(self, other: "Decimal", context: "Context") -> "Decimal":
        nan = self._nans(other, context)
        if nan is not None:
            return nan
        if other.is_zero():
            if self.is_zero():
                context._signal(_INVALID, "InvalidOperation")
                return _nan()
            return Decimal(1)
        x = self
        sign = 0
        if x._sign == 1:
            if other._isinteger():
                if not other._iseven():
                    sign = 1
            elif not x.is_zero():
                context._signal(_INVALID, "InvalidOperation")
                return _nan()
            x = x.copy_negate()
        if x.is_zero():
            return _make(sign, "0", 0, "") if other._sign == 0 else _infinity(sign)
        if x._isinfinity():
            return _infinity(sign) if other._sign == 0 else _make(sign, "0", 0, "")
        if x._is_one():
            if other._isinteger():
                if other._sign == 1:
                    multiplier = 0
                elif other._cmp(_from_int(context.prec)) > 0:
                    multiplier = context.prec
                else:
                    multiplier = int(other)
                exp = x._exp * multiplier
                if exp < 1 - context.prec:
                    exp = 1 - context.prec
                    context._signal(_ROUNDED, "Rounded")
            else:
                context._signal(_INEXACT, "Inexact")
                context._signal(_ROUNDED, "Rounded")
                exp = 1 - context.prec
            return _make(sign, "1" + "0" * -exp, exp, "")
        adj = x.adjusted()
        if other._isinfinity():
            if (other._sign == 0) == (adj < 0):
                return _make(sign, "0", 0, "")
            return _infinity(sign)
        # past Emax for sure: the context says what an overflow gives
        if (adj >= 0) == (other._sign == 0):
            if x._log10_exp_bound() + other.adjusted() >= len(str(context.Emax)):
                return _make(sign, "1", context.Emax + 1, "")._fix(context)
        elif x._underflow_bound() + other.adjusted() > len(str(-context.Etiny())):
            return _make(sign, "1", context.Etiny() - 1, "")._fix(context)  # and so far below Etiny
        if other._isinteger() and other.adjusted() < 19:  # (libmpdec: an exponent that fits a word)
            return x._power_int(other, sign, context)
        return x._power_real(other, sign, context)

    def _work(self, context: "Context", prec: int) -> "Context":
        """a context to compute in, of the given precision, that traps nothing"""
        work = context.copy()
        work._prec = prec
        work._rounding = ROUND_HALF_EVEN
        work._clamp = 0
        work.clear_flags()
        work.clear_traps()
        return work

    def _finished(self, work: "Context", sign: int, context: "Context") -> "Decimal":
        """what was computed in work, fitted to the context, with what happened on the way"""
        if work.flags._on[_OVERFLOW]:
            return _make(sign, "1", context.Emax + 1, "")._fix(context)
        ans = self._fix(context)
        for signal in [_UNDERFLOW, _SUBNORMAL, _INEXACT, _ROUNDED, _CLAMPED]:
            if work.flags._on[signal]:
                context._signal(signal, _NAMES[signal])
        return ans

    def _underflow_bound(self) -> int:
        """libmpdec's lower bound of the adjusted exponent of log10(self), coarser than
        _log10_exp_bound() between 0.1 and 10: by how far self is from 1."""
        adj = self.adjusted()
        if adj != 0 and adj != -1:
            return self._log10_exp_bound()
        c = _to_int(self._int)
        one = _pow10(-self._exp)
        distance = len(_to_str(abs(c - one))) + self._exp - 1  # the adjusted exponent of |self - 1|
        return distance - 2 if adj == 0 else distance - 1

    def _power_int(self, other: "Decimal", sign: int, context: "Context") -> "Decimal":
        """self (not negative) to an integer, by squaring, as libmpdec does"""
        work = self._work(context, context.prec + len(other._int) + other._exp + 2)
        base = self
        if other._sign:
            work._prec += 1
            try:
                base = Decimal(1)._truediv(self, work)
            except MemoryError:
                context.flags[InvalidOperation] = True
                raise
        n = abs(int(other))
        ans = base
        for bit in range(n.bit_length() - 2, -1, -1):
            ans = ans._mul(ans, work)
            if ans._special or (ans.is_zero() and work.flags._on[_CLAMPED]):
                break
            if (n >> bit) & 1:
                ans = ans._mul(base, work)
        if sign:
            ans = ans.copy_negate()
        return ans._finished(work, sign, context)

    def _power_real(self, other: "Decimal", sign: int, context: "Context") -> "Decimal":
        """self (positive) to a power that is no integer and not exact: exp(other * ln(self))"""
        work = self._work(context, max(len(self._int), context.prec) + 23)
        work._Emin = MIN_EMIN  # (only the result has the context's range)
        work._Emax = MAX_EMAX
        ans = self._ln(work)._mul(other, work)._expe(work)
        if ans.is_zero():  # below every range, yet not zero: the context's rounding says what it is
            ans = _make(0, "1", context.Etiny() - 2, "")
            work.clear_flags()
        work._signal(_INEXACT, "Inexact")
        work._signal(_ROUNDED, "Rounded")
        if sign:
            ans = ans.copy_negate()
        return ans._finished(work, sign, context)

    def __pow__(self, other: "Decimal | int") -> "Decimal":
        context = getcontext()
        ans = self._pow(_operand(other), context)
        context._check()
        return ans

    def __rpow__(self, other: int) -> "Decimal":
        context = getcontext()
        ans = _from_int(other)._pow(self, context)
        context._check()
        return ans

    # -- format ------------------------------------------------------------------------------------

    def _round_figures(self, places: int, rounding: str) -> "Decimal":
        """rounded to places significant digits; no flags"""
        if places <= 0:
            raise ValueError("argument should be at least 1 in _round")
        if self._special or self.is_zero():
            return self._copy()
        ans = self._rescale(self.adjusted() + 1 - places, rounding)
        if ans.adjusted() != self.adjusted():
            ans = ans._rescale(ans.adjusted() + 1 - places, rounding)
        return ans

    def __format__(self, specifier: str) -> str:
        """Format a Decimal instance by a format specifier: f"{d:.2f}"."""
        context = getcontext()
        spec = _Spec(specifier)
        kind = spec.kind
        if self._special:
            sign = spec.signed(self._sign)
            body = self.copy_abs()._text(False, context.capitals)
            if kind == "%":
                body += "%"
            return spec.aligned(sign, body)
        if not kind:
            kind = "G" if context.capitals else "g"
        x = self
        if kind == "%":
            x = _make(x._sign, x._int, x._exp + 2, "")
        rounding = context.rounding
        precision = spec.precision
        if precision >= 0:
            if kind in "eE":
                x = x._round_figures(precision + 1, rounding)
            elif kind in "fF%":
                x = x._rescale(-precision, rounding)
            elif len(x._int) > precision:
                x = x._round_figures(precision, rounding)
        if x.is_zero() and x._exp > 0 and kind in "fF%":
            x = x._rescale(0, rounding)
        negative = 0 if x.is_zero() and spec.no_neg_0 and x._sign else x._sign
        leftdigits = x._exp + len(x._int)
        if kind in "eE":
            dotplace = 1 - precision if x.is_zero() and precision >= 0 else 1
        elif kind in "fF%":
            dotplace = leftdigits
        else:
            dotplace = leftdigits if x._exp <= 0 and leftdigits > -6 else 1
        if dotplace < 0:
            intpart = "0"
            fracpart = "0" * (-dotplace) + x._int
        elif dotplace > len(x._int):
            intpart = x._int + "0" * (dotplace - len(x._int))
            fracpart = ""
        else:
            intpart = x._int[:dotplace] or "0"
            fracpart = x._int[dotplace:]
        exp = leftdigits - dotplace
        sign = spec.signed(negative)
        if fracpart and spec.frac_separators:
            fracpart = spec.frac_separators.join([fracpart[pos:pos + 3] for pos in range(0, len(fracpart), 3)])
        if fracpart or spec.alt:
            fracpart = "." + fracpart
        if exp != 0 or kind in "eE":
            fracpart += ("E" if kind in "EG" else "e") + ("+" if exp >= 0 else "") + str(exp)
        if kind == "%":
            fracpart += "%"
        min_width = spec.minimumwidth - len(fracpart) - len(sign) if spec.zeropad else 0
        return spec.aligned(sign, spec.grouped(intpart, min_width) + fracpart)

    # -- conversions -------------------------------------------------------------------------------

    def __float__(self) -> float:
        if self._isnan():
            if self.is_snan():
                raise ValueError("cannot convert signaling NaN to float")
            return -float("nan") if self._sign else float("nan")
        return float(self._text(False, 1))

    def __int__(self) -> int:
        """Converts self to an int, truncating if necessary."""
        if self._special:
            if self._isnan():
                raise ValueError("cannot convert NaN to integer")
            raise OverflowError("cannot convert Infinity to integer")
        if self._exp >= 0:
            n = _to_int(self._int) * _pow10(self._exp)
        else:
            n = _to_int(self._int[:self._exp] or "0")
        return -n if self._sign else n

    def __trunc__(self) -> int:
        """Converts self to an int, truncating if necessary."""
        return int(self)

    def as_integer_ratio(self) -> tuple[int, int]:
        """Express a finite Decimal instance in the form n / d."""
        if self._special:
            if self.is_nan():
                raise ValueError("cannot convert NaN to integer ratio")
            raise OverflowError("cannot convert Infinity to integer ratio")
        if self._int == "0":
            return (0, 1)
        n = _to_int(self._int)
        if self._exp >= 0:
            n *= _pow10(self._exp)
            d = 1
        else:
            fives = -self._exp
            while fives > 0 and n % 5 == 0:
                n //= 5
                fives -= 1
            twos = -self._exp
            shift = min((n & -n).bit_length() - 1, twos)
            if shift:
                n >>= shift
                twos -= shift
            d = _five(fives) << twos
        if self._sign:
            n = -n
        return (n, d)

    @overload
    def __round__(self) -> int: ...
    @overload
    def __round__(self, n: int) -> "Decimal": ...
    def __round__(self, n: "int | None" = None) -> "int | Decimal":
        """round(d): the nearest int, halves to even; round(d, n): to n places, as the context rounds."""
        if n is not None:
            return self.quantize(_make(0, "1", -n, ""))
        if self._special:
            return int(self)  # CPython's errors of int()
        return int(self._rescale(0, ROUND_HALF_EVEN))

    def copy_abs(self) -> "Decimal":
        return self._signed(0)

    def copy_negate(self) -> "Decimal":
        return self._signed(0 if self._sign else 1)

    def copy_sign(self, other: "Decimal | int") -> "Decimal":
        return self._signed(_operand(other)._sign)

    def canonical(self) -> "Decimal":
        return self

    def conjugate(self) -> "Decimal":
        return self

    @property
    def real(self) -> "Decimal":
        return self

    @property
    def imag(self) -> "Decimal":
        return Decimal(0)

    # -- rounding to a place -------------------------------------------------------------------

    def _normalize(self, context: "Context") -> "Decimal":
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                return nan
        dup = self._fix(context)
        if dup._isinfinity():
            return dup
        if dup.is_zero():
            return _make(dup._sign, "0", 0, "")
        exp_max = context.Etop() if context.clamp else context.Emax
        end = len(dup._int)
        exp = dup._exp
        while dup._int[end - 1] == "0" and exp < exp_max:
            exp += 1
            end -= 1
        return _make(dup._sign, dup._int[:end], exp, "")

    def normalize(self, context: "Context | None" = None) -> "Decimal":
        """Strips trailing 0s, changes anything equal to 0 to 0e0."""
        if context is None:
            context = getcontext()
        ans = self._normalize(context)
        context._check()
        return ans

    def _quantize_small(self, to: int, rounding: str, context: "Context") -> "Decimal | None":
        """... to the exponent to, where the coefficients are small ints and the context as large as most are; None: not here"""
        n = self._small()
        lost = to - self._exp
        if n < 0 or not -18 <= lost <= 18 or not -1000 <= to <= 1000 or not context._takes_small():
            return None
        if lost <= 0:
            n *= _TENS[-lost]
            return _made(self._sign, n, to) if n < _SMALL else None
        if rounding != ROUND_DOWN and rounding != ROUND_HALF_EVEN and rounding != ROUND_HALF_UP:
            return None
        ten = _TENS[lost]
        kept = n // ten
        rest = n - kept * ten
        if n:
            if rest:
                if rounding != ROUND_DOWN and (rest * 2 > ten or (rest * 2 == ten and (rounding == ROUND_HALF_UP or kept & 1))):
                    kept += 1
                context._signal(_INEXACT, "Inexact")
            context._signal(_ROUNDED, "Rounded")
        return _made(self._sign, kept, to)

    def _quantize(self, exp: "Decimal", rounding: str, context: "Context") -> "Decimal":
        if not exp._special:
            ans = self._quantize_small(exp._exp, rounding, context)
            if ans is not None:
                return ans
        if self._special or exp._special:
            nan = self._nans(exp, context)
            if nan is not None:
                return nan
            if exp._isinfinity() and self._isinfinity():
                return self._copy()
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        if not context.Etiny() <= exp._exp <= context.Emax:
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        if self._int == "0":
            return _make(self._sign, "0", exp._exp, "")._fix(context)
        adjusted = self.adjusted()
        if adjusted > context.Emax or adjusted - exp._exp + 1 > context.prec:
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        _room(self._exp - exp._exp, context)
        ans = self._rescale(exp._exp, rounding)
        if ans.adjusted() > context.Emax or len(ans._int) > context.prec:
            context._signal(_INVALID, "InvalidOperation")
            return _nan()
        if not ans.is_zero() and ans.adjusted() < context.Emin:
            context._signal(_SUBNORMAL, "Subnormal")
        if ans._exp > self._exp:
            if ans._cmp(self) != 0:
                context._signal(_INEXACT, "Inexact")
            context._signal(_ROUNDED, "Rounded")
        return ans._fix(context)

    def quantize(self, exp: "Decimal | int", rounding: str | None = None,
                 context: "Context | None" = None) -> "Decimal":
        """Quantize self so its exponent is the same as that of exp."""
        if context is None:
            context = getcontext()
        if rounding is None:
            rounding = context.rounding
        ans = self._quantize(_operand(exp), rounding, context)
        context._check()
        return ans

    def same_quantum(self, other: "Decimal | int") -> bool:
        """Return True if self and other have the same exponent."""
        right = _operand(other)
        if self._special or right._special:
            return (self.is_nan() and right.is_nan()) or (self.is_infinite() and right.is_infinite())
        return self._exp == right._exp

    def to_integral_exact(self, rounding: str | None = None, context: "Context | None" = None) -> "Decimal":
        """Rounds to a nearby integer, signaling Inexact and Rounded."""
        if context is None:
            context = getcontext()
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                context._check()
                return nan
            return self._copy()
        if self._exp >= 0:
            return self._copy()
        if self._int == "0":
            return _make(self._sign, "0", 0, "")
        if rounding is None:
            rounding = context.rounding
        ans = self._rescale(0, rounding)
        if ans._cmp(self) != 0:
            context._signal(_INEXACT, "Inexact")
        context._signal(_ROUNDED, "Rounded")
        context._check()
        return ans

    def to_integral_value(self, rounding: str | None = None, context: "Context | None" = None) -> "Decimal":
        """Rounds to the nearest integer, without raising inexact, rounded."""
        if context is None:
            context = getcontext()
        if rounding is None:
            rounding = context.rounding
        if self._special:
            nan = self._nans(None, context)
            if nan is not None:
                context._check()
                return nan
            return self._copy()
        if self._exp >= 0:
            return self._copy()
        return self._rescale(0, rounding)

    def to_integral(self, rounding: str | None = None, context: "Context | None" = None) -> "Decimal":
        return self.to_integral_value(rounding, context)

    def __copy__(self) -> "Decimal":
        return self


# -- the context -------------------------------------------------------------------------------------

class Context:
    """The context for a Decimal instance: prec, rounding, Emin, Emax, capitals, clamp, flags and
    traps."""

    def __init__(self, prec: int | None = None, rounding: str | None = None, Emin: int | None = None,
                 Emax: int | None = None, capitals: int | None = None, clamp: int | None = None,
                 flags: list[type[ArithmeticError]] | None = None,
                 traps: list[type[ArithmeticError]] | None = None) -> None:
        self._prec = 28
        self._rounding: str = ROUND_HALF_EVEN
        self._Emin = -999999
        self._Emax = 999999
        self._capitals = 1
        self._clamp = 0
        self.flags = _Signals()
        self.traps = _Signals()
        self._trapped: list[str] = []  # the trapped conditions of the operation under way
        self._first = 9                # and the signal of them raised
        if _default:  # DefaultContext, but while it is made itself
            made = _default[0]
            self._prec = made._prec
            self._rounding = made._rounding
            self._Emin = made._Emin
            self._Emax = made._Emax
            self._capitals = made._capitals
            self._clamp = made._clamp
        if traps is None:
            if _default:
                self.traps = _default[0].traps.copy()
        else:
            for signal in traps:
                self.traps[signal] = True
        if flags is not None:
            for signal in flags:
                self.flags[signal] = True
        if prec is not None:
            self.prec = prec
        if rounding is not None:
            self.rounding = rounding
        if Emin is not None:
            self.Emin = Emin
        if Emax is not None:
            self.Emax = Emax
        if capitals is not None:
            self.capitals = capitals
        if clamp is not None:
            self.clamp = clamp

    @property
    def prec(self) -> int:
        return self._prec

    @prec.setter
    def prec(self, value: int) -> None:
        if not 1 <= value <= MAX_PREC:
            raise ValueError("valid range for prec is [1, MAX_PREC]")
        self._prec = value

    @property
    def rounding(self) -> str:
        return self._rounding

    @rounding.setter
    def rounding(self, value: str) -> None:
        if value not in [ROUND_CEILING, ROUND_FLOOR, ROUND_UP, ROUND_DOWN, ROUND_HALF_UP, ROUND_HALF_DOWN,
                         ROUND_HALF_EVEN, ROUND_05UP]:
            raise TypeError("valid values for rounding are:\n  [ROUND_CEILING, ROUND_FLOOR, ROUND_UP, ROUND_DOWN,\n"
                            "   ROUND_HALF_UP, ROUND_HALF_DOWN, ROUND_HALF_EVEN,\n   ROUND_05UP]")
        self._rounding = value

    @property
    def Emin(self) -> int:
        return self._Emin

    @Emin.setter
    def Emin(self, value: int) -> None:
        if not MIN_EMIN <= value <= 0:
            raise ValueError("valid range for Emin is [MIN_EMIN, 0]")
        self._Emin = value

    @property
    def Emax(self) -> int:
        return self._Emax

    @Emax.setter
    def Emax(self, value: int) -> None:
        if not 0 <= value <= MAX_EMAX:
            raise ValueError("valid range for Emax is [0, MAX_EMAX]")
        self._Emax = value

    @property
    def capitals(self) -> int:
        return self._capitals

    @capitals.setter
    def capitals(self, value: int) -> None:
        if value != 0 and value != 1:
            raise ValueError("valid values for capitals are 0 or 1")
        self._capitals = value

    @property
    def clamp(self) -> int:
        return self._clamp

    @clamp.setter
    def clamp(self, value: int) -> None:
        if value != 0 and value != 1:
            raise ValueError("valid values for clamp are 0 or 1")
        self._clamp = value

    def _signal(self, signal: int, condition: str) -> None:
        """Sets the signal's flag; where it is trapped, notes it for _check()."""
        self.flags._on[signal] = True
        if signal == _INVALID:
            self.flags._invalid = min(self.flags._invalid, _condition_bit(condition))
        if self.traps._on[signal] and condition not in self._trapped:
            self._trapped.append(condition)
            self._first = min(self._first, signal)

    def _check(self) -> None:
        """Raises what the operation that is done trapped."""
        if not self._trapped:
            return
        # InvalidOperation's conditions first, then the other signals in their order
        order = ["ConversionSyntax", "DivisionImpossible", "DivisionUndefined", "InvalidOperation", "FloatOperation",
                 "DivisionByZero", "Overflow", "Underflow", "Subnormal", "Inexact", "Rounded", "Clamped"]
        text = "[" + ", ".join([f"<class 'decimal.{name}'>" for name in order if name in self._trapped]) + "]"
        first = self._first
        self._trapped = []
        self._first = 9
        _raise_signal(first, text)

    def _takes_small(self) -> bool:
        """Whether a number of up to 18 digits with an exponent of -1000 to 1000 is one of the context's as it is"""
        return self._prec >= 18 and not self._clamp and self._Emax >= 3000 and self._Emin <= -3000

    def Etiny(self) -> int:
        return self._Emin - self._prec + 1

    def Etop(self) -> int:
        return self._Emax - self._prec + 1

    def clear_flags(self) -> None:
        self.flags._invalid = 16
        for i in range(9):
            self.flags._on[i] = False

    def clear_traps(self) -> None:
        for i in range(9):
            self.traps._on[i] = False

    def copy(self) -> "Context":
        made = Context(self._prec, self._rounding, self._Emin, self._Emax, self._capitals, self._clamp, traps=[])
        made.flags = self.flags.copy()
        made.traps = self.traps.copy()
        return made

    def __copy__(self) -> "Context":
        return self.copy()

    def __repr__(self) -> str:
        return (f"Context(prec={self._prec}, rounding={self._rounding}, Emin={self._Emin}, Emax={self._Emax}, "
                f"capitals={self._capitals}, clamp={self._clamp}, flags={_listed(self.flags)}, "
                f"traps={_listed(self.traps)})")

    def create_decimal(self, num: "str | int | float | Decimal | DecimalTuple | tuple[int, tuple[int, ...], int | str]" = "0") -> "Decimal":
        """Creates a new Decimal instance but using self as context."""
        if isinstance(num, str) and (num != num.strip() or "_" in num):
            self._signal(_INVALID, "ConversionSyntax")
            self._check()
            return _nan()
        d = Decimal(num, self)
        if d._isnan() and len(d._int) > self._prec - self._clamp:
            self._signal(_INVALID, "ConversionSyntax")
            self._check()
            return _nan()
        ans = d._fix(self)
        self._check()
        return ans

    def plus(self, a: "Decimal | int") -> "Decimal":
        ans = _operand(a)._pos(self)
        self._check()
        return ans

    def minus(self, a: "Decimal | int") -> "Decimal":
        ans = _operand(a)._neg(self)
        self._check()
        return ans

    def abs(self, a: "Decimal | int") -> "Decimal":
        ans = _operand(a)._abs(self)
        self._check()
        return ans

    def add(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        ans = _operand(a)._add(_operand(b), self)
        self._check()
        return ans

    def subtract(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        ans = _operand(a)._sub(_operand(b), self)
        self._check()
        return ans

    def multiply(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        ans = _operand(a)._mul(_operand(b), self)
        self._check()
        return ans

    def divide(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        ans = _operand(a)._truediv(_operand(b), self)
        self._check()
        return ans

    def divide_int(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        ans = _operand(a)._floordiv(_operand(b), self)
        self._check()
        return ans

    def remainder(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        ans = _operand(a)._mod(_operand(b), self)
        self._check()
        return ans

    def divmod(self, a: "Decimal | int", b: "Decimal | int") -> "tuple[Decimal, Decimal]":
        ans = _operand(a)._divmod(_operand(b), self)
        self._check()
        return ans

    def power(self, a: "Decimal | int", b: "Decimal | int", modulo: "Decimal | int | None" = None) -> "Decimal":
        if modulo is None:
            ans = _operand(a)._pow(_operand(b), self)
        else:
            ans = _operand(a)._power_modulo(_operand(b), _operand(modulo), self)
        self._check()
        return ans

    def sqrt(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).sqrt(self)

    def exp(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).exp(self)

    def ln(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).ln(self)

    def log10(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).log10(self)

    def quantize(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).quantize(b, context=self)

    def normalize(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).normalize(self)

    def compare(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).compare(b, self)

    def max(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).max(b, self)

    def min(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).min(b, self)

    def to_integral_value(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).to_integral_value(context=self)

    def to_integral_exact(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).to_integral_exact(context=self)

    def create_decimal_from_float(self, f: "int | float") -> "Decimal":
        ans = Decimal.from_float(f)._fix(self)
        self._check()
        return ans

    def canonical(self, a: "Decimal") -> "Decimal":
        return a

    def copy_abs(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).copy_abs()

    def copy_decimal(self, a: "Decimal | int") -> "Decimal":
        return _operand(a)._copy()

    def copy_negate(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).copy_negate()

    def copy_sign(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).copy_sign(b)

    def is_canonical(self, a: "Decimal") -> bool:
        return True

    def is_finite(self, a: "Decimal | int") -> bool:
        return _operand(a).is_finite()

    def is_infinite(self, a: "Decimal | int") -> bool:
        return _operand(a).is_infinite()

    def is_nan(self, a: "Decimal | int") -> bool:
        return _operand(a).is_nan()

    def is_qnan(self, a: "Decimal | int") -> bool:
        return _operand(a).is_qnan()

    def is_snan(self, a: "Decimal | int") -> bool:
        return _operand(a).is_snan()

    def is_signed(self, a: "Decimal | int") -> bool:
        return _operand(a).is_signed()

    def is_zero(self, a: "Decimal | int") -> bool:
        return _operand(a).is_zero()

    def is_normal(self, a: "Decimal | int") -> bool:
        return _operand(a).is_normal(self)

    def is_subnormal(self, a: "Decimal | int") -> bool:
        return _operand(a).is_subnormal(self)

    def number_class(self, a: "Decimal | int") -> str:
        return _operand(a).number_class(self)

    def radix(self) -> "Decimal":
        return Decimal(10)

    def same_quantum(self, a: "Decimal | int", b: "Decimal | int") -> bool:
        return _operand(a).same_quantum(b)

    def compare_signal(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).compare_signal(b, self)

    def compare_total(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).compare_total(b)

    def compare_total_mag(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).compare_total_mag(b)

    def max_mag(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).max_mag(b, self)

    def min_mag(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).min_mag(b, self)

    def fma(self, a: "Decimal | int", b: "Decimal | int", c: "Decimal | int") -> "Decimal":
        return _operand(a).fma(b, c, self)

    def logb(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).logb(self)

    def logical_and(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).logical_and(b, self)

    def logical_or(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).logical_or(b, self)

    def logical_xor(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).logical_xor(b, self)

    def logical_invert(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).logical_invert(self)

    def next_minus(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).next_minus(self)

    def next_plus(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).next_plus(self)

    def next_toward(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).next_toward(b, self)

    def remainder_near(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).remainder_near(b, self)

    def rotate(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).rotate(b, self)

    def scaleb(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).scaleb(b, self)

    def shift(self, a: "Decimal | int", b: "Decimal | int") -> "Decimal":
        return _operand(a).shift(b, self)

    def to_integral(self, a: "Decimal | int") -> "Decimal":
        return _operand(a).to_integral_value(context=self)

    def to_sci_string(self, a: "Decimal | int") -> str:
        return _operand(a)._text(False, self._capitals)

    def to_eng_string(self, a: "Decimal | int") -> str:
        return _operand(a)._text(True, self._capitals)


_default: list[Context] = []  # DefaultContext, once it is there to be copied

DefaultContext: Context = Context(prec=28, rounding=ROUND_HALF_EVEN, Emin=-999999, Emax=999999, capitals=1, clamp=0,
                         traps=[DivisionByZero, Overflow, InvalidOperation])
_default.append(DefaultContext)

BasicContext: Context = Context(prec=9, rounding=ROUND_HALF_UP,
                       traps=[DivisionByZero, Overflow, InvalidOperation, Clamped, Underflow])

ExtendedContext: Context = Context(prec=9, rounding=ROUND_HALF_EVEN, traps=[])


# -- the context of each thread ------------------------------------------------------------------------

# A number of the calling thread's own that no other thread is given again.
@cpp("snakehead::decimal::thread_number", raises=False, allocates=None)
def _thread_number() -> int: ...


_contexts: dict[int, Context] = {}


def getcontext() -> Context:
    """Returns this thread's context, made from DefaultContext where it has none yet."""
    me = _thread_number()
    found = _contexts.get(me)
    if found is None:
        found = DefaultContext.copy()
        _contexts[me] = found
    return found


def setcontext(context: Context) -> None:
    """Set this thread's context to context."""
    if context is DefaultContext or context is BasicContext or context is ExtendedContext:
        context = context.copy()
        context.clear_flags()
    _contexts[_thread_number()] = context


class _ContextManager:
    """Context manager class to support localcontext()."""

    def __init__(self, new_context: Context) -> None:
        self._new = new_context.copy()
        self._saved: Context | None = None

    def __enter__(self) -> Context:
        self._saved = getcontext()
        setcontext(self._new)
        return self._new

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: object) -> None:
        saved = self._saved
        if saved is not None:
            setcontext(saved)


def localcontext(ctx: Context | None = None, *, prec: int | None = None, rounding: str | None = None,
                 Emin: int | None = None, Emax: int | None = None, capitals: int | None = None,
                 clamp: int | None = None) -> _ContextManager:
    """Return a context manager for a copy of ctx, or of this thread's context, with the given
    attributes."""
    if ctx is None:
        ctx = getcontext()
    manager = _ContextManager(ctx)
    new = manager._new
    if prec is not None:
        new.prec = prec
    if rounding is not None:
        new.rounding = rounding
    if Emin is not None:
        new.Emin = Emin
    if Emax is not None:
        new.Emax = Emax
    if capitals is not None:
        new.capitals = capitals
    if clamp is not None:
        new.clamp = clamp
    return manager
