# SPDX-License-Identifier: MIT
"""The ranges of ints (compiler/ocaml/src/semantic/ranges.ml; docs/design/integers.md, section 2): bounds (2.1), operations
(2.3), and how a value of a range is held (2.7). The facts and the walk over a function are range_walk.py's."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass

from hir.folding import Ints

SHIFT_CAP = 256  # beyond, a power of two times a bound leaves the tracked bits anyway, and a bound shifted right is 0 or -1

# How a value is held
WORD = "word"
WIDE = "wide"
TAGGED = "tagged"


@dataclass(frozen=True)
class Bound:
    """An exact integer (`inf` 0), or missing: -1 for -inf, 1 for +inf."""

    inf: int
    n: int


NEG_INF = Bound(-1, 0)
POS_INF = Bound(1, 0)
ZERO = Bound(0, 0)
ONE = Bound(0, 1)
MINUS_ONE = Bound(0, -1)


def fin(n: int) -> Bound:
    return Bound(0, n)


@dataclass(frozen=True)
class Range:
    """While it is computed: an expression has a range when both bounds are there. `why`: why it has none (the first
    operand that has none, or that it leaves the tracked bits)."""

    lo: Bound
    hi: Bound
    why: str = ""

    def full(self) -> bool:
        return self.lo.inf == 0 and self.hi.inf == 0

    def within(self, lo: int, hi: int) -> bool:
        return self.full() and lo <= self.lo.n and self.hi.n <= hi


def no_range(why: str) -> Range:
    return Range(NEG_INF, POS_INF, why)


# -- bounds ----------------------------------------------------------------------------------------------------------------


def less(a: Bound, b: Bound) -> bool:
    return a.inf < b.inf or (a.inf == b.inf and a.n < b.n)


def lower(a: Bound, b: Bound) -> Bound:
    return b if less(b, a) else a


def higher(a: Bound, b: Bound) -> Bound:
    return b if less(a, b) else a


def lowest(xs: list[Bound]) -> Bound:
    out = xs[0]
    for x in xs:
        out = lower(out, x)
    return out


def highest(xs: list[Bound]) -> Bound:
    out = xs[0]
    for x in xs:
        out = higher(out, x)
    return out


def negated(a: Bound) -> Bound:
    return Bound(-a.inf, -a.n)


def sign(a: Bound) -> int:
    if a.inf != 0:
        return a.inf
    return (a.n > 0) - (a.n < 0)


def plus(a: Bound, b: Bound) -> Bound:
    """A missing bound makes a missing one. (Two lower bounds or two upper ones: -inf + +inf does not arise.)"""
    if a.inf != 0 and b.inf != 0 and a.inf != b.inf:
        raise ValueError("-inf + inf")
    if a.inf != 0:
        return a
    return b if b.inf != 0 else fin(a.n + b.n)


def times(a: Bound, b: Bound) -> Bound:
    """0 times anything is 0."""
    if a.inf == 0 and b.inf == 0:
        return fin(a.n * b.n)
    return Bound(sign(a) * sign(b), 0)


def quotient(a: Bound, b: Bound) -> Bound:
    """The floor quotient, b not 0; by a missing bound 0, or -1 when the signs differ."""
    if b.inf != 0:
        return ZERO if sign(a) == 0 or sign(a) == sign(b) else MINUS_ONE
    return Bound(sign(a) * sign(b), 0) if a.inf != 0 else fin(a.n // b.n)


def shifted_left(x: Bound, k: Bound) -> Bound:
    if x.inf != 0 or x.n == 0:
        return x
    return fin(x.n << k.n) if k.inf == 0 and k.n <= SHIFT_CAP else Bound(sign(x), 0)


def shifted_right(x: Bound, k: Bound) -> Bound:
    """By a missing count a bound becomes 0, or -1 if negative."""
    if k.inf > 0 or (x.inf == 0 and k.n > SHIFT_CAP):
        return MINUS_ONE if sign(x) < 0 else ZERO
    return x if x.inf != 0 else fin(x.n >> k.n)


def raised(x: Bound, n: int) -> Bound:
    """x ** n, n > 0."""
    odd = n % 2 == 1
    if x.inf != 0:
        return NEG_INF if x.inf < 0 and odd else POS_INF
    if x.n == 0 or x.n == 1:
        return x
    if x.n == -1:
        return MINUS_ONE if odd else ONE
    if n > 1_000_000 or (x.n.bit_length() - 1) * n > 2 * SHIFT_CAP:
        return NEG_INF if x.n < 0 and odd else POS_INF
    power: int = x.n**n  # (Any to mypy)
    return fin(power)


# -- ranges -------------------------------------------------------------------------------------------------------------------


def common_power(a: Range, b: Range) -> Bound:
    """The smallest power of two P with -P <= both ranges <= P - 1; missing when a bound is."""
    lo = lowest([a.lo, b.lo, ZERO])
    hi = highest([a.hi, b.hi, ZERO])
    if lo.inf != 0 or hi.inf != 0:
        return POS_INF
    m = max(-lo.n, hi.n + 1)
    return ONE if m <= 1 else fin(1 << (m - 1).bit_length())


def not_negative(r: Range) -> bool:
    return sign(r.lo) >= 0


class Ranges:
    """The operations, for the program's int. Nothing is tracked beyond `wide` bits, the machine's widest integer: a
    bound outside goes missing as soon as it is computed, a lower one as -inf and an upper one as +inf whichever side it
    leaves on. `word`: the bits of the machine integer a value is computed in where it fits, whatever the int's size."""

    def __init__(self, ints: Ints, wide: int = 128, word: int = 64) -> None:
        self.ints = ints
        self.word_lo = -(1 << word - 1)
        self.word_hi = (1 << word - 1) - 1
        self.wide = wide
        self.lo = -(1 << wide - 1)
        self.hi = (1 << wide - 1) - 1

    def make(self, lo: Bound, hi: Bound, why: str = "") -> Range:
        if lo.inf != 0 or not self.lo <= lo.n <= self.hi:
            lo = NEG_INF
        if hi.inf != 0 or not self.lo <= hi.n <= self.hi:
            hi = POS_INF
        if lo.inf == 0 and hi.inf == 0:
            return Range(lo, hi)
        return Range(lo, hi, f"leaves {self.wide} bits" if why == "" else why)

    def of(self, lo: int, hi: int) -> Range:
        return self.make(fin(lo), fin(hi))

    def result(self, operands: list[Range], lo: Bound, hi: Bound) -> Range:
        """The reason is the first operand's that has no range."""
        for r in operands:
            if not r.full():
                made = self.make(lo, hi)
                return made if made.full() else Range(made.lo, made.hi, r.why)
        return self.make(lo, hi)

    def hull(self, a: Range, b: Range) -> Range:
        return self.result([a, b], lower(a.lo, b.lo), higher(a.hi, b.hi))

    def meet(self, a: Range, b: Range) -> Range:
        """What two ranges of one value say together; code that cannot run may leave nothing: the second then."""
        lo = higher(a.lo, b.lo)
        hi = lower(a.hi, b.hi)
        return b if less(hi, lo) else Range(lo, hi, "" if lo.inf == 0 and hi.inf == 0 else a.why if a.why != "" else b.why)

    def wrapping(self, r: Range) -> Range:
        """The result of an operation that may pass its operands' bounds. An int that wraps and is not proven to fit may
        be any int: not even half of what the rule says holds."""
        if self.ints.big or r.within(self.ints.lo, self.ints.hi):
            return r
        return no_range(
            f"it may leave {self.ints.bits} bits, where an int wraps (--int {self.ints.bits})" if r.full() else r.why
        )

    def corners(self, f: Callable[[Bound, Bound], Bound], a: Range, b: Range) -> Range:
        xs = [f(a.lo, b.lo), f(a.lo, b.hi), f(a.hi, b.lo), f(a.hi, b.hi)]
        return self.result([a, b], lowest(xs), highest(xs))

    def add(self, a: Range, b: Range) -> Range:
        return self.result([a, b], plus(a.lo, b.lo), plus(a.hi, b.hi))

    def sub(self, a: Range, b: Range) -> Range:
        return self.result([a, b], plus(a.lo, negated(b.hi)), plus(a.hi, negated(b.lo)))

    def mul(self, a: Range, b: Range) -> Range:
        return self.corners(times, a, b)

    def neg(self, a: Range) -> Range:
        return self.wrapping(self.result([a], negated(a.hi), negated(a.lo)))

    def abs(self, a: Range) -> Range:
        if sign(a.lo) >= 0:
            return self.wrapping(a)
        if sign(a.hi) <= 0:
            return self.neg(a)
        return self.wrapping(self.result([a], ZERO, higher(negated(a.lo), a.hi)))

    def floordiv(self, a: Range, b: Range) -> Range:
        """b is split into its part below 0 and its part above 0 (0 itself raises)."""
        ends: list[Bound] = []
        if not less(MINUS_ONE, b.lo):
            ends += [b.lo, lower(b.hi, MINUS_ONE)]
        if not less(b.hi, ONE):
            ends += [higher(b.lo, ONE), b.hi]
        if len(ends) == 0:
            return no_range("it divides by zero whenever it runs")
        qs = [quotient(a.lo, x) for x in ends] + [quotient(a.hi, x) for x in ends]
        return self.result([a, b], lowest(qs), highest(qs))

    def mod(self, a: Range, b: Range) -> Range:
        if a.full() and b.full() and b.lo == b.hi and b.lo.n != 0 and a.lo.n // b.lo.n == a.hi.n // b.lo.n:
            return self.of(a.lo.n % b.lo.n, a.hi.n % b.lo.n)
        if sign(b.lo) > 0:
            if sign(a.lo) < 0:
                return self.result([b], ZERO, plus(b.hi, MINUS_ONE))
            if less(a.hi, b.lo):
                return a
            return self.result([a, b], ZERO, lower(a.hi, plus(b.hi, MINUS_ONE)))
        if sign(b.hi) < 0:
            if sign(a.hi) > 0:
                return self.result([b], plus(b.lo, ONE), ZERO)
            if less(b.hi, a.lo):
                return a
            return self.result([a, b], higher(a.lo, plus(b.lo, ONE)), ZERO)
        return self.result([b], lower(ZERO, plus(b.lo, ONE)), higher(ZERO, plus(b.hi, MINUS_ONE)))

    def bitand(self, a: Range, b: Range) -> Range:
        if not_negative(a) and not_negative(b):
            return self.result([a, b], ZERO, lower(a.hi, b.hi))
        if not_negative(a):
            return self.result([a], ZERO, a.hi)
        if not_negative(b):
            return self.result([b], ZERO, b.hi)
        return self.below_power(a, b)

    def bitor(self, a: Range, b: Range) -> Range:
        return self.joined(a, b, higher(a.lo, b.lo))

    def bitxor(self, a: Range, b: Range) -> Range:
        return self.joined(a, b, ZERO)

    def joined(self, a: Range, b: Range, lo: Bound) -> Range:
        """| and ^; `lo` where neither operand is negative."""
        if not_negative(a) and not_negative(b):
            return self.result([a, b], lo, plus(common_power(a, b), MINUS_ONE))
        return self.below_power(a, b)

    def below_power(self, a: Range, b: Range) -> Range:
        if not a.full() or not b.full():
            return self.result([a, b], NEG_INF, POS_INF)
        p = common_power(a, b)
        return self.make(negated(p), plus(p, MINUS_ONE))

    def shift(self, f: Callable[[Bound, Bound], Bound], a: Range, n: Range) -> Range:
        """A negative count raises: the range is the cases that do not."""
        if sign(n.hi) < 0:
            return no_range("its shift count is negative whenever it runs")
        k = higher(n.lo, ZERO)
        xs = [f(a.lo, k), f(a.lo, n.hi), f(a.hi, k), f(a.hi, n.hi)]
        return self.result([a, n], lowest(xs), highest(xs))

    def power(self, a: Range, n: int) -> Range:
        if n == 0:
            return self.of(1, 1)
        lo = raised(a.lo, n)
        hi = raised(a.hi, n)
        if n % 2 == 1:
            return self.result([a], lo, hi)
        if sign(a.lo) < 0 and sign(a.hi) > 0:
            return self.result([a], ZERO, higher(lo, hi))
        return self.result([a], lower(lo, hi), higher(lo, hi))

    def min(self, a: Range, b: Range) -> Range:
        return self.result([a, b], lower(a.lo, b.lo), lower(a.hi, b.hi))

    def max(self, a: Range, b: Range) -> Range:
        return self.result([a, b], higher(a.lo, b.lo), higher(a.hi, b.hi))

    def binop(self, op: str, a: Range, b: Range, exponent: int | None) -> Range:
        """`exponent`: a power's, where it is a constant."""
        match op:
            case "add":
                return self.wrapping(self.add(a, b))
            case "sub":
                return self.wrapping(self.sub(a, b))
            case "mult":
                return self.wrapping(self.mul(a, b))
            case "floordiv":  # the lowest // -1
                return self.wrapping(self.floordiv(a, b))
            case "mod":
                return self.mod(a, b)
            case "bitand":
                return self.bitand(a, b)
            case "bitor":
                return self.bitor(a, b)
            case "bitxor":
                return self.bitxor(a, b)
            case "lshift":
                return self.wrapping(self.shift(shifted_left, a, b))
            case "rshift":
                return self.shift(shifted_right, a, b)
            case "pow":
                if exponent is None or exponent < 0:
                    return no_range("its exponent is not a constant")
                return self.wrapping(self.power(a, exponent))
            case _:
                return no_range("not an int operation")

    # -- held as a machine integer --

    def held(self, r: Range) -> str:
        if not r.full():
            return TAGGED
        return WORD if r.within(self.word_lo, self.word_hi) else WIDE

    def small(self, r: Range) -> bool:
        """Inside the tagged word's own ints: such a machine integer is encoded by a shift."""
        return r.within(self.word_lo // 2, self.word_hi // 2)

    def selection(self, r: Range, held: list[str]) -> str:
        """A selection (min, max, a conditional expression, a read) gives one of its operands back: held as a machine
        integer only if every operand it can give back is."""
        return TAGGED if TAGGED in held else self.held(r)


# -- as text -----------------------------------------------------------------------------------------------------------------


def near_power(n: int, k: int) -> str:
    """n as 2**k give or take a power of two or a number far smaller; "" where it is none."""
    s = "-" if n < 0 else ""
    d = abs(n) - (1 << k)
    if d == 0:
        return f"{s}2**{k}"
    op = "-" if (d < 0) != (n < 0) else "+"
    m = abs(d)
    if m < 1_000_000 and m < 1 << k // 2:
        return f"{s}2**{k} {op} {m}"
    j = m.bit_length() - 1
    return f"{s}2**{k} {op} 2**{j}" if m == 1 << j else ""


def show_bound(b: Bound) -> str:
    """In decimal below a million, else as a power of two give or take where it is one (2**60, 2**31 - 1, 2**91 - 2**60)."""
    if b.inf != 0:
        return "-inf" if b.inf < 0 else "inf"
    if abs(b.n) < 1_000_000:
        return str(b.n)
    k = b.n.bit_length()
    below = near_power(b.n, k - 1)
    if below != "":
        return below
    above = near_power(b.n, k)
    return str(b.n) if above == "" else above
