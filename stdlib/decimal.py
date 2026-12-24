# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""decimal: fixed and floating point decimal arithmetic (the General Decimal Arithmetic spec).

The arithmetic of CPython 3.14's Lib/_pydecimal.py, with the results, flags and exceptions of
CPython's decimal (its C module): the conditions of one operation set their flags together, and the
first trapped signal in CPython's order is raised, its text naming the trapped conditions.

Snakehead: typed, for typed code. Not there yet: ** and pow(), sqrt, exp, ln, log10,
__format__ (f"{d:.2f}"), as_tuple, the tuple form of Decimal(), from_float, the logical and next_*
operations, and most of Context's operation methods. float does not mix into arithmetic (a compile
error, as CPython raises TypeError). In dynamic code a context's attributes and signals cannot be
set. An exception class has one base:
DivisionByZero is a ZeroDivisionError and no DecimalException, Overflow is an Inexact and no
Rounded, Underflow an Inexact and neither Rounded nor Subnormal, FloatOperation no TypeError, so an
`except` of the base left out lets them through. ctx.flags and ctx.traps take a signal class as a
key and are no dicts (no items(), no update()). The hash of a NaN is 0. It needs ints of any size
(not the build with --no-bigint).

Lib/_pydecimal.py is Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used
under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in
this repository). Changes: written with types; no regular expressions (the string is read by hand);
the coefficient and the exponent of a special value held apart; conditions collected and raised
when the operation is done, as libmpdec does.
"""

import math
from collections.abc import Iterator
from typing import overload

from _snakehead_rational import Rational

from snakehead.pragma import cpp

__all__ = ["BasicContext", "Clamped", "Context", "Decimal", "DecimalException", "DefaultContext",
           "DivisionByZero", "ExtendedContext", "FloatOperation", "Inexact", "InvalidOperation",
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

# an int past 64 bits: the module needs ints of any size, and says so under --no-bigint
_NEEDS_ANY_SIZE = 100000000000000000000

_PyHASH_MODULUS = 2305843009213693951
_PyHASH_INF = 314159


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


def _pow10(n: int) -> int:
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


def _make(sign: int, digits: str, exp: int, special: str) -> "Decimal":
    d = Decimal(0)
    d._sign = sign
    d._int = digits
    d._exp = exp
    d._special = special
    return d


def _nan() -> "Decimal":
    return _make(0, "", 0, "n")


def _infinity(sign: int) -> "Decimal":
    return _make(sign, "0", 0, "F")


def _from_int(n: int) -> "Decimal":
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


def _operand(other: "Decimal | int") -> "Decimal":
    if isinstance(other, int):
        return _from_int(other)
    return other


class Decimal:
    """Floating point class for decimal arithmetic."""

    def __init__(self, value: "str | int | float | Decimal" = "0", context: "Context | None" = None) -> None:
        """Create a decimal point instance.

        >>> Decimal('3.14')              # string input
        Decimal('3.14')
        """
        self._sign = 0
        self._int = "0"   # the coefficient's digits; a NaN's payload
        self._exp = 0
        self._special = ""  # "" finite, "F" infinity, "n" NaN, "N" signaling NaN
        if isinstance(value, int):
            if value:
                self._sign = 1 if value < 0 else 0
                self._int = _to_str(-value if value < 0 else value)
        elif isinstance(value, str):
            made = _parse(value)
            if made is None:
                if context is None:
                    context = getcontext()
                context._signal(_INVALID, "ConversionSyntax")
                context._check()
                made = _nan()
            self._sign = made._sign
            self._int = made._int
            self._exp = made._exp
            self._special = made._special
        elif isinstance(value, float):
            if context is None:
                context = getcontext()
            context._signal(_FLOAT, "FloatOperation")
            context._check()
            exact = _exact_float(value)
            self._sign = exact._sign
            self._int = exact._int
            self._exp = exact._exp
            self._special = exact._special
        else:
            self._sign = value._sign
            self._int = value._int
            self._exp = value._exp
            self._special = value._special

    # -- what a value is -----------------------------------------------------------------------

    def _copy(self) -> "Decimal":
        return _make(self._sign, self._int, self._exp, self._special)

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
        return not self._special and self._int == "0"

    def is_canonical(self) -> bool:
        return True

    def __bool__(self) -> bool:
        """Return True if self is nonzero; NaNs and infinities are considered nonzero."""
        return self._special != "" or self._int != "0"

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

    def _ordered(self, other: "Decimal | int | float") -> "int | None":
        """_cmp for < <= > >=, None where a NaN answers them all False"""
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

    def _ordered_float(self, other: "Decimal | int | float") -> None:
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

    def __lt__(self, other: "Decimal | int | float") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c < 0

    def __le__(self, other: "Decimal | int | float") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c <= 0

    def __gt__(self, other: "Decimal | int | float") -> bool:
        self._ordered_float(other)
        c = self._ordered(other)
        return c is not None and c > 0

    def __ge__(self, other: "Decimal | int | float") -> bool:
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
            return other._rescale(exp, context.rounding)._fix(context)
        if other_zero:
            exp = max(exp, self._exp - context.prec - 1)
            return self._rescale(exp, context.rounding)._fix(context)
        # align: the operand with the larger exponent is shifted to the other's, which is first
        # cut to a sticky 1 where it lies below what the precision can see
        high = self
        low = other
        if high._exp < low._exp:
            high = other
            low = self
        high_int = _to_int(high._int)
        low_int = _to_int(low._int)
        low_exp = low._exp
        reach = high._exp + min(-1, len(high._int) - context.prec - 2)
        if len(low._int) + low_exp - 1 < reach:
            low_int = 1
            low_exp = reach
        high_int *= _pow10(high._exp - low_exp)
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
        if self._int == "0" or other._int == "0":
            return _make(sign, "0", exp, "")._fix(context)
        if self._int == "1":
            return _make(sign, other._int, exp, "")._fix(context)
        if other._int == "1":
            return _make(sign, self._int, exp, "")._fix(context)
        return _make(sign, _to_str(_to_int(self._int) * _to_int(other._int)), exp, "")._fix(context)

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
            shift = len(other._int) - len(self._int) + context.prec + 1
            exp = self._exp - other._exp - shift
            a = _to_int(self._int)
            b = _to_int(other._int)
            if shift >= 0:
                coeff, remainder = divmod(a * _pow10(shift), b)
            else:
                coeff, remainder = divmod(a, b * _pow10(-shift))
            if remainder:
                if coeff % 5 == 0:
                    coeff += 1
            else:
                ideal = self._exp - other._exp
                while exp < ideal and coeff % 10 == 0:
                    coeff //= 10
                    exp += 1
        return _make(sign, _to_str(coeff), exp, "")._fix(context)

    def _divide(self, other: "Decimal", context: "Context") -> "tuple[Decimal, Decimal]":
        """(self // other, self % other); neither is a NaN, self is finite and other not zero"""
        sign = self._sign ^ other._sign
        ideal_exp = self._exp if other._isinfinity() else min(self._exp, other._exp)
        expdiff = self.adjusted() - other.adjusted()
        if self.is_zero() or other._isinfinity() or expdiff <= -2:
            return (_make(sign, "0", 0, ""), self._rescale(ideal_exp, context.rounding))
        if expdiff <= context.prec:
            a = _to_int(self._int)
            b = _to_int(other._int)
            if self._exp >= other._exp:
                a *= _pow10(self._exp - other._exp)
            else:
                b *= _pow10(other._exp - self._exp)
            q, r = divmod(a, b)
            if q < _pow10(context.prec):
                return (_make(sign, _to_str(q), 0, ""), _make(self._sign, _to_str(r), ideal_exp, ""))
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
        return _make(0, self._int, self._exp, self._special)

    def copy_negate(self) -> "Decimal":
        return _make(0 if self._sign else 1, self._int, self._exp, self._special)

    def copy_sign(self, other: "Decimal | int") -> "Decimal":
        return _make(_operand(other)._sign, self._int, self._exp, self._special)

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

    def _quantize(self, exp: "Decimal", rounding: str, context: "Context") -> "Decimal":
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

    def create_decimal(self, num: "str | int | float | Decimal" = "0") -> "Decimal":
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
