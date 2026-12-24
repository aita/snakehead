# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""Fraction, infinite-precision, rational numbers.

Snakehead: a rational number is an int or a Fraction (there is no numbers module), and an operator's
other operand one of them or a float; a result to typed code is an Any (narrow it to a Fraction or a
float). from_number() and from_float() are for dynamic code (typed code calls Fraction(x)), and there
is no from_decimal().

Adapted from CPython 3.14's Lib/fractions.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code with typeshed's types on the public signatures; strings and
format specifications read by hand, with no regular expressions; the operators written out; no
complex numbers and no pickling.
"""

import math
import sys
from typing import Any

from _snakehead_rational import Rational

__all__ = ['Fraction']


# With an int of a fixed size (--int 64, 32) a product that may pass it is an OverflowError, not what wraps
_FIXED = sys.maxsize + 1 < 0
_INT_BITS = sys.maxsize.bit_length()
_INT_DIGITS = len(str(sys.maxsize)) - 1


def _room(a, b):
    "Raises unless a * b, and the sum of two products as large, is an int"
    if a.bit_length() + b.bit_length() >= _INT_BITS:
        raise OverflowError('a Fraction past the %d bits of an int' % (_INT_BITS + 1))


def _power_of_10(n):
    if _FIXED and n > _INT_DIGITS:
        raise OverflowError('a Fraction past the %d bits of an int' % (_INT_BITS + 1))
    return 10**n


def _power(base, n):
    if _FIXED and not -1 <= base <= 1 and base.bit_length() * n >= _INT_BITS:
        raise OverflowError('a Fraction past the %d bits of an int' % (_INT_BITS + 1))
    return base ** n


# Constants related to the hash implementation;  hash(x) is based
# on the reduction of x modulo the prime _PyHASH_MODULUS: 2**61 - 1, or 2**31 - 1 where an int has 32 bits.
_PyHASH_MODULUS = sys.maxsize >> 2 if sys.maxsize > 2147483647 else sys.maxsize
# Value to be used for rationals that reduce to infinity modulo
# _PyHASH_MODULUS.
_PyHASH_INF = 314159


def _product(a, b):
    "a * b modulo _PyHASH_MODULUS, of two ints below it, by sums that an int of its size holds"
    result = 0
    while b:
        if b & 1:
            result = result - (_PyHASH_MODULUS - a) if result >= _PyHASH_MODULUS - a else result + a
        a = a - (_PyHASH_MODULUS - a) if a >= _PyHASH_MODULUS - a else a + a
        b >>= 1
    return result


def _hash_algorithm(numerator, denominator):

    # To make sure that the hash of a Fraction agrees with the hash
    # of a numerically equal integer, float or Decimal instance, we
    # follow the rules for numeric hashes outlined in the
    # documentation.  (See library docs, 'Built-in Types').

    try:
        dinv = pow(denominator, -1, _PyHASH_MODULUS)
    except ValueError:
        # ValueError means there is no modular inverse.
        hash_ = _PyHASH_INF
    else:
        # The general algorithm now specifies that the absolute value of
        # the hash is
        #    (|N| * dinv) % P
        # where N is self._numerator and P is _PyHASH_MODULUS.
        h = hash(abs(numerator))
        hash_ = hash(h * dinv) if not _FIXED else _product(h, dinv)
    result = hash_ if numerator >= 0 else -hash_
    return -2 if result == -1 else result


# Reading strings

def _digits(s, i):
    "Where the digits at s[i:] end, an underscore between two of them allowed; i where there are none"
    end = i
    while end < len(s) and (s[end].isdecimal() or (s[end] == '_' and end > i and s[end - 1] != '_'
                                                   and s[end + 1:end + 2].isdecimal())):
        end += 1
    return end


def _parse(text):
    """The numerator and the denominator, not reduced, that text writes, or None: a sign, then
    num[/denom] or [num][.decimal][E exp], with whitespace around"""
    s = text.strip()
    i = 1 if s[:1] in ('-', '+') else 0
    end = _digits(s, i)
    num = s[i:end]
    if not num and not (s[i:i + 1] == '.' and s[i + 1:i + 2].isdecimal()):
        return None
    numerator = int(num or '0')
    denominator = 1
    i = end
    slash = i
    while s[slash:slash + 1].isspace():
        slash += 1
    if s[slash:slash + 1] == '/':
        i = slash + 1
        while s[i:i + 1].isspace():
            i += 1
        end = _digits(s, i)
        if end == i:
            return None
        denominator = int(s[i:end])
        i = end
    else:
        if s[i:i + 1] == '.':
            i += 1
            end = _digits(s, i)
            decimal = s[i:end].replace('_', '')
            if decimal:
                scale = _power_of_10(len(decimal))
                if _FIXED:
                    _room(numerator, scale)
                numerator = numerator * scale + int(decimal)
                denominator *= scale
            i = end
        if s[i:i + 1] in ('e', 'E'):
            i += 1
            minus = s[i:i + 1] == '-'
            if s[i:i + 1] in ('-', '+'):
                i += 1
            end = _digits(s, i)
            if end == i or end != len(s):   # (before a large power is made)
                return None
            exp = int(s[i:end])
            if minus:
                scale = _power_of_10(exp)
                if _FIXED:
                    _room(denominator, scale)
                denominator *= scale
            else:
                scale = _power_of_10(exp)
                if _FIXED:
                    _room(numerator, scale)
                numerator *= scale
            i = end
    if i != len(s):
        return None
    return (-numerator if s[:1] == '-' else numerator), denominator


# Helpers for formatting

def _round_to_exponent(n, d, exponent, no_neg_zero=False):
    """Round a rational number to the nearest multiple of a given power of 10.

    Rounds the rational number n/d to the nearest integer multiple of
    10**exponent, rounding to the nearest even integer multiple in the case of
    a tie. Returns a pair (sign: bool, significand: int) representing the
    rounded value (-1)**sign * significand * 10**exponent.

    If no_neg_zero is true, then the returned sign will always be False when
    the significand is zero. Otherwise, the sign reflects the sign of the
    input.

    d must be positive, but n and d need not be relatively prime.
    """
    if exponent >= 0:
        scale = _power_of_10(exponent)
        if _FIXED:
            _room(d, scale)
        d *= scale
    else:
        scale = _power_of_10(-exponent)
        if _FIXED:
            _room(n, scale)
        n *= scale

    # The divmod quotient is correct for round-ties-towards-positive-infinity;
    # In the case of a tie, we zero out the least significant bit of q.
    q, r = divmod(n + (d >> 1), d)
    if r == 0 and d & 1 == 0:
        q &= -2

    sign = q < 0 if no_neg_zero else n < 0
    return sign, abs(q)


def _round_to_figures(n, d, figures):
    """Round a rational number to a given number of significant figures.

    Rounds the rational number n/d to the given number of significant figures
    using the round-ties-to-even rule, and returns a triple
    (sign: bool, significand: int, exponent: int) representing the rounded
    value (-1)**sign * significand * 10**exponent.

    In the special case where n = 0, returns a significand of zero and
    an exponent of 1 - figures, for compatibility with formatting.
    Otherwise, the returned significand satisfies
    10**(figures - 1) <= significand < 10**figures.

    d must be positive, but n and d need not be relatively prime.
    figures must be positive.
    """
    # Special case for n == 0.
    if n == 0:
        return False, 0, 1 - figures

    # Find integer m satisfying 10**(m - 1) <= abs(n)/d <= 10**m. (If abs(n)/d
    # is a power of 10, either of the two possible values for m is fine.)
    str_n, str_d = str(abs(n)), str(d)
    m = len(str_n) - len(str_d) + (str_d <= str_n)

    # Round to a multiple of 10**(m - figures). The significand we get
    # satisfies 10**(figures - 1) <= significand <= 10**figures.
    exponent = m - figures
    sign, significand = _round_to_exponent(n, d, exponent)

    # Adjust in the case where significand == 10**figures, to ensure that
    # 10**(figures - 1) <= significand < 10**figures.
    if len(str(significand)) == figures + 1:
        significand //= 10
        exponent += 1

    return sign, significand, exponent


def _number(s, i):
    "Where the ASCII digits at s[i:] end"
    while i < len(s) and s[i] in '0123456789':
        i += 1
    return i


def _parse_spec(spec, of_float):
    """The parts of a format specification, of the float-style ones (e, E, f, F, g, G and %) or of
    those with no presentation type; None where it is not one"""
    match = dict(fill=None, align=None, no_neg_zero=None, zeropad=None, precision=None, frac_separators=None)
    i = 0
    if len(spec) > 1 and spec[1] in '<>=^':
        match['fill'] = spec[0]
        match['align'] = spec[1]
        i = 2
    elif spec[:1] and spec[0] in '<>=^':
        match['align'] = spec[0]
        i = 1

    def flag(name, chars):
        nonlocal i
        c = spec[i:i + 1]
        if c and c in chars:
            match[name] = c
            i += 1
        else:
            match[name] = None

    flag('sign', '-+ ')
    match['sign'] = match['sign'] or ''
    if of_float:
        flag('no_neg_zero', 'z')
    # Alt flag forces a slash and denominator in the output, even for
    # integer-valued Fraction objects.
    flag('alt', '#')
    if of_float and spec[i:i + 1] == '0' and _number(spec, i) > i + 1:
        # A '0' that's *not* followed by another digit is parsed as a minimum width
        # rather than a zeropad flag.
        match['zeropad'] = '0'
        i += 1
    end = _number(spec, i)
    if not of_float and spec[i:i + 1] == '0':
        # We don't implement the zeropad flag since there's no single obvious way
        # to interpret it.
        end = i + 1
    match['minimumwidth'] = spec[i:end]
    i = end
    flag('thousands_sep', ',_')
    if of_float:
        if spec[i:i + 1] == '.':
            i += 1
            end = _number(spec, i)
            match['precision'] = spec[i:end]
            i = end
            flag('frac_separators', ',_')
            if not match['precision'] and not match['frac_separators']:
                return None
        flag('presentation_type', 'eEfFgG%')
        if match['presentation_type'] is None:
            return None
    return match if i == len(spec) else None


def _coprime(numerator, denominator):
    """Convert a pair of ints to a rational number, for internal use.

    The ratio of integers should be in lowest terms and the denominator
    should be positive.
    """
    f = Fraction()
    f._numerator = numerator
    f._denominator = denominator
    return f


# Rational arithmetic algorithms: Knuth, TAOCP, Volume 2, 4.5.1.
#
# Assume input fractions a and b are normalized.
#
# 1) Consider addition/subtraction.
#
# Let g = gcd(da, db). Then
#
#              na   nb    na*db ± nb*da
#     a ± b == -- ± -- == ------------- ==
#              da   db        da*db
#
#              na*(db//g) ± nb*(da//g)    t
#           == ----------------------- == -
#                      (da*db)//g         d
#
# Now, if g > 1, we're working with smaller integers.
#
# Note, that t, (da//g) and (db//g) are pairwise coprime.
#
# Indeed, (da//g) and (db//g) share no common factors (they were
# removed) and da is coprime with na (since input fractions are
# normalized), hence (da//g) and na are coprime.  By symmetry,
# (db//g) and nb are coprime too.  Then,
#
#     gcd(t, da//g) == gcd(na*(db//g), da//g) == 1
#     gcd(t, db//g) == gcd(nb*(da//g), db//g) == 1
#
# Above allows us optimize reduction of the result to lowest
# terms.  Indeed,
#
#     g2 = gcd(t, d) == gcd(t, (da//g)*(db//g)*g) == gcd(t, g)
#
#                       t//g2                   t//g2
#     a ± b == ----------------------- == ----------------
#              (da//g)*(db//g)*(g//g2)    (da//g)*(db//g2)
#
# is a normalized fraction.  This is useful because the unnormalized
# denominator d could be much larger than g.
#
# We should special-case g == 1 (and g2 == 1), since 60.8% of
# randomly-chosen integers are coprime:
# https://en.wikipedia.org/wiki/Coprime_integers#Probability_of_coprimality
# Note, that g2 == 1 always for fractions, obtained from floats: here
# g is a power of 2 and the unnormalized numerator t is an odd integer.
#
# 2) Consider multiplication
#
# Let g1 = gcd(na, db) and g2 = gcd(nb, da), then
#
#            na*nb    na*nb    (na//g1)*(nb//g2)
#     a*b == ----- == ----- == -----------------
#            da*db    db*da    (db//g1)*(da//g2)
#
# Note, that after divisions we're multiplying smaller integers.
#
# Also, the resulting fraction is normalized, because each of
# two factors in the numerator is coprime to each of the two factors
# in the denominator.
#
# Indeed, pick (na//g1).  It's coprime with (da//g2), because input
# fractions are normalized.  It's also coprime with (db//g1), because
# common factors are removed by g1 == gcd(na, db).
#
# As for addition/subtraction, we should special-case g1 == 1
# and g2 == 1 for same reason.  That happens also for multiplying
# rationals, obtained from floats.

def _add(a, b):
    """a + b"""
    na, da = a._numerator, a._denominator
    nb, db = b._numerator, b._denominator
    g = math.gcd(da, db)
    if _FIXED:
        _room(na, db // g)
        _room(nb, da // g)
        _room(da // g, db)
    if g == 1:
        return _coprime(na * db + da * nb, da * db)
    s = da // g
    t = na * (db // g) + nb * s
    g2 = math.gcd(t, g)
    if g2 == 1:
        return _coprime(t, s * db)
    return _coprime(t // g2, s * (db // g2))


def _sub(a, b):
    """a - b"""
    na, da = a._numerator, a._denominator
    nb, db = b._numerator, b._denominator
    g = math.gcd(da, db)
    if _FIXED:
        _room(na, db // g)
        _room(nb, da // g)
        _room(da // g, db)
    if g == 1:
        return _coprime(na * db - da * nb, da * db)
    s = da // g
    t = na * (db // g) - nb * s
    g2 = math.gcd(t, g)
    if g2 == 1:
        return _coprime(t, s * db)
    return _coprime(t // g2, s * (db // g2))


def _mul(a, b):
    """a * b"""
    na, da = a._numerator, a._denominator
    nb, db = b._numerator, b._denominator
    g1 = math.gcd(na, db)
    if g1 > 1:
        na //= g1
        db //= g1
    g2 = math.gcd(nb, da)
    if g2 > 1:
        nb //= g2
        da //= g2
    if _FIXED:
        _room(na, nb)
        _room(db, da)
    return _coprime(na * nb, db * da)


def _div(a, b):
    """a / b"""
    # Same as _mul(), with inversed b.
    nb, db = b._numerator, b._denominator
    if nb == 0:
        raise ZeroDivisionError('Fraction(%s, 0)' % db)
    na, da = a._numerator, a._denominator
    g1 = math.gcd(na, nb)
    if g1 > 1:
        na //= g1
        nb //= g1
    g2 = math.gcd(db, da)
    if g2 > 1:
        da //= g2
        db //= g2
    if _FIXED:
        _room(na, db)
        _room(nb, da)
    n, d = na * db, nb * da
    if d < 0:
        n, d = -n, -d
    return _coprime(n, d)


def _floordiv(a, b):
    """a // b"""
    if _FIXED:
        _room(a.numerator, b.denominator)
        _room(a.denominator, b.numerator)
    return (a.numerator * b.denominator) // (a.denominator * b.numerator)


def _divmod(a, b):
    """(a // b, a % b)"""
    if _FIXED:
        _room(a.numerator, b.denominator)
        _room(a.denominator, b.numerator)
        _room(a.denominator, b.denominator)
    da, db = a.denominator, b.denominator
    div, n_mod = divmod(a.numerator * db, da * b.numerator)
    return div, Fraction(n_mod, da * db)


def _mod(a, b):
    """a % b"""
    if _FIXED:
        _room(a.numerator, b.denominator)
        _room(a.denominator, b.numerator)
        _room(a.denominator, b.denominator)
    da, db = a.denominator, b.denominator
    return Fraction((a.numerator * db) % (b.numerator * da), da * db)


def _from_number(number):
    """Converts a finite real number to a rational number, exactly.

    Beware that Fraction.from_number(0.3) != Fraction(3, 10).

    """
    if type(number) is int:
        return _coprime(number, 1)

    elif isinstance(number, (int, Fraction)):
        return _coprime(number.numerator, number.denominator)

    elif (isinstance(number, float) or
          (not isinstance(number, type) and
           hasattr(number, 'as_integer_ratio'))):
        return _coprime(*number.as_integer_ratio())

    else:
        raise TypeError("argument should be a Rational instance or "
                        "have the as_integer_ratio() method")


def _from_float(f):
    """Converts a finite float to a rational number, exactly.

    Beware that Fraction.from_float(0.3) != Fraction(3, 10).

    """
    if isinstance(f, int):
        return Fraction(f)
    elif not isinstance(f, float):
        raise TypeError("%s.from_float() only takes floats, not %r (%s)" %
                        ("Fraction", f, type(f).__name__))
    return _coprime(*f.as_integer_ratio())


class Fraction(Rational):
    """This class implements rational numbers.

    In the two-argument form of the constructor, Fraction(8, 6) will
    produce a rational number equivalent to 4/3. Both arguments must
    be Rational. The numerator defaults to 0 and the denominator
    defaults to 1 so that Fraction(3) == 3 and Fraction() == 0.

    Fractions can also be constructed from:

      - numeric strings similar to those accepted by the
        float constructor (for example, '-2.3' or '1e10')

      - strings of the form '123/456'

      - float and Decimal instances

      - other Rational instances (including integers)

    """

    def __init__(self, numerator: Any = 0, denominator: Any = None) -> None:
        """Constructs a Rational.

        Takes a string like '3/2' or '1.5', another Rational instance, a
        numerator/denominator pair, or a float.

        Examples
        --------

        >>> Fraction(10, -8)
        Fraction(-5, 4)
        >>> Fraction(Fraction(1, 7), 5)
        Fraction(1, 35)
        >>> Fraction(Fraction(1, 7), Fraction(2, 3))
        Fraction(3, 14)
        >>> Fraction('314')
        Fraction(314, 1)
        >>> Fraction('-35/4')
        Fraction(-35, 4)
        >>> Fraction('3.1415') # conversion from numeric string
        Fraction(6283, 2000)
        >>> Fraction('-47e-2') # string may include a decimal exponent
        Fraction(-47, 100)
        >>> Fraction(1.47)  # direct construction from float (exact conversion)
        Fraction(6620291452234629, 4503599627370496)
        >>> Fraction(2.25)
        Fraction(9, 4)

        """
        self._numerator = numerator
        self._denominator = 1
        if denominator is None:
            if type(numerator) is int:
                return

            elif isinstance(numerator, (int, Fraction)):
                self._numerator = numerator.numerator
                self._denominator = numerator.denominator
                return

            elif isinstance(numerator, str):
                # Handle construction from strings.
                parsed = _parse(numerator)
                if parsed is None:
                    raise ValueError('Invalid literal for Fraction: %r' %
                                     (numerator,))
                numerator, denominator = parsed

            elif isinstance(numerator, float) or (
                    not isinstance(numerator, type) and hasattr(numerator, 'as_integer_ratio')):
                # Exact conversion
                self._numerator, self._denominator = numerator.as_integer_ratio()
                return

            else:
                raise TypeError("argument should be a string or a Rational "
                                "instance or have the as_integer_ratio() method")

        elif type(numerator) is int and type(denominator) is int:
            pass # *very* normal case

        elif (isinstance(numerator, (int, Fraction)) and
            isinstance(denominator, (int, Fraction))):
            numerator, denominator = (
                numerator.numerator * denominator.denominator,
                denominator.numerator * numerator.denominator
                )
        else:
            raise TypeError("both arguments should be "
                            "Rational instances")

        if denominator == 0:
            raise ZeroDivisionError('Fraction(%s, 0)' % numerator)
        g = math.gcd(numerator, denominator)
        if denominator < 0:
            g = -g
        self._numerator = numerator // g
        self._denominator = denominator // g

    def is_integer(self) -> bool:
        """Return True if the Fraction is an integer."""
        return self._denominator == 1

    def as_integer_ratio(self) -> tuple[int, int]:
        """Return a pair of integers, whose ratio is equal to the original Fraction.

        The ratio is in lowest terms and has a positive denominator.
        """
        return (self._numerator, self._denominator)

    def limit_denominator(self, max_denominator: int = 1000000) -> "Fraction":
        """Closest Fraction to self with denominator at most max_denominator.

        >>> Fraction('3.141592653589793').limit_denominator(10)
        Fraction(22, 7)
        >>> Fraction('3.141592653589793').limit_denominator(100)
        Fraction(311, 99)
        >>> Fraction(4321, 8765).limit_denominator(10000)
        Fraction(4321, 8765)

        """
        # Algorithm notes: For any real number x, define a *best upper
        # approximation* to x to be a rational number p/q such that:
        #
        #   (1) p/q >= x, and
        #   (2) if p/q > r/s >= x then s > q, for any rational r/s.
        #
        # Define *best lower approximation* similarly.  Then it can be
        # proved that a rational number is a best upper or lower
        # approximation to x if, and only if, it is a convergent or
        # semiconvergent of the (unique shortest) continued fraction
        # associated to x.
        #
        # To find a best rational approximation with denominator <= M,
        # we find the best upper and lower approximations with
        # denominator <= M and take whichever of these is closer to x.
        # In the event of a tie, the bound with smaller denominator is
        # chosen.  If both denominators are equal (which can happen
        # only when max_denominator == 1 and self is midway between
        # two integers) the lower bound---i.e., the floor of self, is
        # taken.

        if max_denominator < 1:
            raise ValueError("max_denominator should be at least 1")
        if self._denominator <= max_denominator:
            return Fraction(self)

        p0, q0, p1, q1 = 0, 1, 1, 0
        n, d = self._numerator, self._denominator
        while True:
            a = n//d
            if q1 and a > (max_denominator-q0)//q1:   # (the next denominator would pass it)
                break
            q2 = q0+a*q1
            if _FIXED:
                _room(a, p1)
            p0, q0, p1, q1 = p1, q1, p0+a*p1, q2
            n, d = d, n-a*d
        k = (max_denominator-q0)//q1

        # Determine which of the candidates (p0+k*p1)/(q0+k*q1) and p1/q1 is
        # closer to self. The distance between them is 1/(q1*(q0+k*q1)), while
        # the distance from p1/q1 to self is d/(q1*self._denominator). So we
        # need to compare 2*(q0+k*q1) with self._denominator/d.
        if d*(q0+k*q1) <= self._denominator//2:
            return _coprime(p1, q1)
        else:
            return _coprime(p0+k*p1, q0+k*q1)

    @property
    def numerator(self) -> int:
        return self._numerator

    @property
    def denominator(self) -> int:
        return self._denominator

    def __repr__(self) -> str:
        """repr(self)"""
        return '%s(%s, %s)' % (type(self).__name__,
                               self._numerator, self._denominator)

    def __str__(self) -> str:
        """str(self)"""
        if self._denominator == 1:
            return str(self._numerator)
        else:
            return '%s/%s' % (self._numerator, self._denominator)

    def _format_general(self, match):
        """Helper method for __format__.

        Handles fill, alignment, signs, and thousands separators in the
        case of no presentation type.
        """
        # Validate and parse the format specifier.
        fill = match["fill"] or " "
        align = match["align"] or ">"
        pos_sign = "" if match["sign"] == "-" else match["sign"]
        alternate_form = bool(match["alt"])
        minimumwidth = int(match["minimumwidth"] or "0")
        thousands_sep = match["thousands_sep"] or ''

        # Determine the body and sign representation.
        n, d = self._numerator, self._denominator
        if d > 1 or alternate_form:
            body = f"{abs(n):{thousands_sep}}/{d:{thousands_sep}}"
        else:
            body = f"{abs(n):{thousands_sep}}"
        sign = '-' if n < 0 else pos_sign

        # Pad with fill character if necessary and return.
        padding = fill * (minimumwidth - len(sign) - len(body))
        if align == ">":
            return padding + sign + body
        elif align == "<":
            return sign + body + padding
        elif align == "^":
            half = len(padding) // 2
            return padding[:half] + sign + body + padding[half:]
        else:  # align == "="
            return sign + padding + body

    def _format_float_style(self, match):
        """Helper method for __format__; handles float presentation types."""
        fill = match["fill"] or " "
        align = match["align"] or ">"
        pos_sign = "" if match["sign"] == "-" else match["sign"]
        no_neg_zero = bool(match["no_neg_zero"])
        alternate_form = bool(match["alt"])
        zeropad = bool(match["zeropad"])
        minimumwidth = int(match["minimumwidth"] or "0")
        thousands_sep = match["thousands_sep"]
        precision = int(match["precision"] or "6")
        frac_sep = match["frac_separators"] or ""
        presentation_type = match["presentation_type"]
        trim_zeros = presentation_type in "gG" and not alternate_form
        trim_point = not alternate_form
        exponent_indicator = "E" if presentation_type in "EFG" else "e"

        if align == '=' and fill == '0':
            zeropad = True

        # Round to get the digits we need, figure out where to place the point,
        # and decide whether to use scientific notation. 'point_pos' is the
        # relative to the _end_ of the digit string: that is, it's the number
        # of digits that should follow the point.
        if presentation_type in "fF%":
            exponent = -precision
            if presentation_type == "%":
                exponent -= 2
            negative, significand = _round_to_exponent(
                self._numerator, self._denominator, exponent, no_neg_zero)
            scientific = False
            point_pos = precision
        else:  # presentation_type in "eEgG"
            figures = (
                max(precision, 1)
                if presentation_type in "gG"
                else precision + 1
            )
            negative, significand, exponent = _round_to_figures(
                self._numerator, self._denominator, figures)
            scientific = (
                presentation_type in "eE"
                or exponent > 0
                or exponent + figures <= -4
            )
            point_pos = figures - 1 if scientific else -exponent

        # Get the suffix - the part following the digits, if any.
        if presentation_type == "%":
            suffix = "%"
        elif scientific:
            suffix = f"{exponent_indicator}{exponent + point_pos:+03d}"
        else:
            suffix = ""

        # String of output digits, padded sufficiently with zeros on the left
        # so that we'll have at least one digit before the decimal point.
        digits = f"{significand:0{point_pos + 1}d}"

        # Before padding, the output has the form f"{sign}{leading}{trailing}",
        # where `leading` includes thousands separators if necessary and
        # `trailing` includes the decimal separator where appropriate.
        sign = "-" if negative else pos_sign
        leading = digits[: len(digits) - point_pos]
        frac_part = digits[len(digits) - point_pos :]
        if trim_zeros:
            frac_part = frac_part.rstrip("0")
        separator = "" if trim_point and not frac_part else "."
        if frac_sep:
            frac_part = frac_sep.join(frac_part[pos:pos + 3]
                                      for pos in range(0, len(frac_part), 3))
        trailing = separator + frac_part + suffix

        # Do zero padding if required.
        if zeropad:
            min_leading = minimumwidth - len(sign) - len(trailing)
            # When adding thousands separators, they'll be added to the
            # zero-padded portion too, so we need to compensate.
            leading = leading.zfill(
                3 * min_leading // 4 + 1 if thousands_sep else min_leading
            )

        # Insert thousands separators if required.
        if thousands_sep:
            first_pos = 1 + (len(leading) - 1) % 3
            leading = leading[:first_pos] + "".join(
                thousands_sep + leading[pos : pos + 3]
                for pos in range(first_pos, len(leading), 3)
            )

        # We now have a sign and a body. Pad with fill character if necessary
        # and return.
        body = leading + trailing
        padding = fill * (minimumwidth - len(sign) - len(body))
        if align == ">":
            return padding + sign + body
        elif align == "<":
            return sign + body + padding
        elif align == "^":
            half = len(padding) // 2
            return padding[:half] + sign + body + padding[half:]
        else:  # align == "="
            return sign + padding + body

    def __format__(self, format_spec: str) -> str:
        """Format this fraction according to the given format specification."""

        match = _parse_spec(format_spec, False)
        if match:
            return self._format_general(match)

        match = _parse_spec(format_spec, True)
        if match:
            # Refuse the temptation to guess if both alignment _and_
            # zero padding are specified.
            if match["align"] is None or match["zeropad"] is None:
                return self._format_float_style(match)

        raise ValueError(
            f"Invalid format specifier {format_spec!r} "
            f"for object of type {type(self).__name__!r}"
        )

    def __add__(self, other):
        """a + b"""
        if isinstance(other, Fraction):
            return _add(self, other)
        if isinstance(other, int):
            return _add(self, Fraction(other))
        if isinstance(other, float):
            return float(self) + other
        return NotImplemented

    def __radd__(self, other):
        if isinstance(other, int):
            return _add(Fraction(other), self)
        if isinstance(other, float):
            return other + float(self)
        return NotImplemented

    def __sub__(self, other):
        """a - b"""
        if isinstance(other, Fraction):
            return _sub(self, other)
        if isinstance(other, int):
            return _sub(self, Fraction(other))
        if isinstance(other, float):
            return float(self) - other
        return NotImplemented

    def __rsub__(self, other):
        if isinstance(other, int):
            return _sub(Fraction(other), self)
        if isinstance(other, float):
            return other - float(self)
        return NotImplemented

    def __mul__(self, other):
        """a * b"""
        if isinstance(other, Fraction):
            return _mul(self, other)
        if isinstance(other, int):
            return _mul(self, Fraction(other))
        if isinstance(other, float):
            return float(self) * other
        return NotImplemented

    def __rmul__(self, other):
        if isinstance(other, int):
            return _mul(Fraction(other), self)
        if isinstance(other, float):
            return other * float(self)
        return NotImplemented

    def __truediv__(self, other):
        """a / b"""
        if isinstance(other, Fraction):
            return _div(self, other)
        if isinstance(other, int):
            return _div(self, Fraction(other))
        if isinstance(other, float):
            return float(self) / other
        return NotImplemented

    def __rtruediv__(self, other):
        if isinstance(other, int):
            return _div(Fraction(other), self)
        if isinstance(other, float):
            return other / float(self)
        return NotImplemented

    def __floordiv__(self, other):
        """a // b"""
        if isinstance(other, Fraction):
            return _floordiv(self, other)
        if isinstance(other, int):
            return _floordiv(self, Fraction(other))
        if isinstance(other, float):
            return float(self) // other
        return NotImplemented

    def __rfloordiv__(self, other):
        if isinstance(other, int):
            return _floordiv(Fraction(other), self)
        if isinstance(other, float):
            return other // float(self)
        return NotImplemented

    def __divmod__(self, other):
        """(a // b, a % b)"""
        if isinstance(other, Fraction):
            return _divmod(self, other)
        if isinstance(other, int):
            return _divmod(self, Fraction(other))
        if isinstance(other, float):
            return divmod(float(self), other)
        return NotImplemented

    def __rdivmod__(self, other):
        if isinstance(other, int):
            return _divmod(Fraction(other), self)
        if isinstance(other, float):
            return divmod(other, float(self))
        return NotImplemented

    def __mod__(self, other):
        """a % b"""
        if isinstance(other, Fraction):
            return _mod(self, other)
        if isinstance(other, int):
            return _mod(self, Fraction(other))
        if isinstance(other, float):
            return float(self) % other
        return NotImplemented

    def __rmod__(self, other):
        if isinstance(other, int):
            return _mod(Fraction(other), self)
        if isinstance(other, float):
            return other % float(self)
        return NotImplemented

    def __pow__(self, other, modulo=None):
        """a ** b

        If b is not an integer, the result will be a float or complex
        since roots are generally irrational. If b is an integer, the
        result will be rational.

        """
        if modulo is not None:
            return NotImplemented
        if isinstance(other, (int, Fraction)):
            if other.denominator == 1:
                power = other.numerator
                if power >= 0:
                    return _coprime(_power(self._numerator, power), _power(self._denominator, power))
                elif self._numerator > 0:
                    return _coprime(_power(self._denominator, -power), _power(self._numerator, -power))
                elif self._numerator == 0:
                    raise ZeroDivisionError('Fraction(%s, 0)' %
                                            self._denominator ** -power)
                else:
                    return _coprime(_power(-self._denominator, -power), _power(-self._numerator, -power))
            else:
                # A fractional power will generally produce an
                # irrational number.
                return float(self) ** float(other)
        elif isinstance(other, float):
            return float(self) ** other
        else:
            return NotImplemented

    def __rpow__(self, other, modulo=None):
        """a ** b"""
        if modulo is not None:
            return NotImplemented
        if self._denominator == 1 and self._numerator >= 0:
            # If a is an int, keep it that way if possible.
            return other ** self._numerator

        if isinstance(other, int):
            return Fraction(other, 1) ** self

        if self._denominator == 1:
            return other ** self._numerator

        return other ** float(self)

    def __pos__(self):
        """+a: Coerces a subclass instance to Fraction"""
        return _coprime(self._numerator, self._denominator)

    def __neg__(self):
        """-a"""
        return _coprime(-self._numerator, self._denominator)

    def __abs__(self):
        """abs(a)"""
        return _coprime(abs(self._numerator), self._denominator)

    def __int__(self) -> int:
        """int(a)"""
        if self._numerator < 0:
            return -(-self._numerator // self._denominator)
        else:
            return self._numerator // self._denominator

    def __float__(self) -> float:
        """float(a)"""
        return self._numerator / self._denominator

    def __trunc__(self) -> int:
        """math.trunc(a)"""
        return int(self)

    def __floor__(self) -> int:
        """math.floor(a)"""
        return self._numerator // self._denominator

    def __ceil__(self) -> int:
        """math.ceil(a)"""
        # The negations cleverly convince floordiv to return the ceiling.
        return -(-self._numerator // self._denominator)

    def __round__(self, ndigits=None):
        """round(self, ndigits)

        Rounds half toward even.
        """
        if ndigits is None:
            d = self._denominator
            floor, remainder = divmod(self._numerator, d)
            if remainder < d - remainder:
                return floor
            elif remainder > d - remainder:
                return floor + 1
            # Deal with the half case:
            elif floor % 2 == 0:
                return floor
            else:
                return floor + 1
        shift = _power_of_10(abs(ndigits))
        # See _operator_fallbacks.forward to check that the results of
        # these operations will always be Fraction and therefore have
        # round().
        if ndigits > 0:
            return Fraction(round(self * shift), shift)
        else:
            return Fraction(round(self / shift) * shift)

    def __hash__(self) -> int:
        """hash(self)"""
        return _hash_algorithm(self._numerator, self._denominator)

    def _snakehead_ratio(self) -> tuple[int, int]:
        return self._numerator, self._denominator

    def __eq__(self, other):
        """a == b"""
        if isinstance(other, (int, Fraction)):
            return self._numerator == other.numerator and self._denominator == other.denominator
        if isinstance(other, float):
            if math.isnan(other) or math.isinf(other):
                # comparisons with an infinity or nan should behave in
                # the same way for any finite a, so treat a as zero.
                return 0.0 == other
            else:
                return self == Fraction(other)
        else:
            # Since a doesn't know how to compare with b, let's give b
            # a chance to compare itself with a.
            return NotImplemented

    def _compared(self, other):
        """Two numbers that compare as self and other do, or None where other is
        not a Rational instance or a float"""
        # convert other to a Rational instance where reasonable.
        if isinstance(other, (int, Fraction)):
            if _FIXED:
                _room(self._numerator, other.denominator)
                _room(self._denominator, other.numerator)
            return self._numerator * other.denominator, self._denominator * other.numerator
        if isinstance(other, float):
            if math.isnan(other) or math.isinf(other):
                return 0.0, other
            else:
                return self._compared(Fraction(other))
        else:
            return None

    def __lt__(self, other):
        """a < b"""
        pair = self._compared(other)
        if pair is None:
            return NotImplemented
        return pair[0] < pair[1]

    def __gt__(self, other):
        """a > b"""
        pair = self._compared(other)
        if pair is None:
            return NotImplemented
        return pair[0] > pair[1]

    def __le__(self, other):
        """a <= b"""
        pair = self._compared(other)
        if pair is None:
            return NotImplemented
        return pair[0] <= pair[1]

    def __ge__(self, other):
        """a >= b"""
        pair = self._compared(other)
        if pair is None:
            return NotImplemented
        return pair[0] >= pair[1]

    def __bool__(self) -> bool:
        """a != 0"""
        return self._numerator != 0

    # (class methods in CPython: a class derived from Fraction gets Fractions here)
    from_number = _from_number
    from_float = _from_float

    # support for copy and deepcopy

    def __copy__(self):
        return self     # I'm immutable; therefore I am my own clone

    def __deepcopy__(self, memo):
        return self     # My components are also immutable
