# SPDX-License-Identifier: MIT
"""Constant int expressions (compiler/ocaml/src/semantic/types.ml, "constants"): their values, folded as the program computes
them. How large the program's int is, and whether it grows, is one value (Ints) that the folding and the ranges are
given."""

from __future__ import annotations

import math

from hir.hir import Arith, ConstRef, Expr, FloatLit, IntLit, Neg, TFixed, TFloat, TInt, ToFloat

FOLD_BITS = 1_000_000  # a longer value is computed when the program runs
COUNT_LIMIT = 1 << 62  # (and so is one shifted or raised by such a count, even 0 or 1: OCaml's int holds none)


class Ints:
    """The program's int: of any size, held as a word of `bits` where it fits; or (`big` False: int = "native") that word,
    which wraps."""

    def __init__(self, bits: int = 64, big: bool = True) -> None:
        self.bits = bits
        self.big = big
        self.lo = -(1 << bits - 1)
        self.hi = (1 << bits - 1) - 1

    def fits(self, n: int) -> bool:
        return self.lo <= n <= self.hi

    def wrap(self, n: int) -> int:
        return (n - self.lo & (1 << self.bits) - 1) + self.lo


class Wrapped:
    """What a word's operation gives, and whether CPython's value is another."""

    def __init__(self, value: int, differs: bool) -> None:
        self.value = value
        self.differs = differs


class Folded:
    """What is known of a constant expression against CPython's value of it: its wrapped value, a float near CPython's,
    and whether the wrapped one is CPython's modulo a word's size (`consistent`: + - * << ** & | ^ and unary minus keep
    that; // % >> of a value past a word lose it)."""

    def __init__(self, value: int, near: float, consistent: bool) -> None:
        self.value = value
        self.near = near
        self.consistent = consistent


def fold(op: str, x: int, y: int) -> int | None:
    """x op y of any size; None where a zero divides, a count is negative or the result is too long."""
    match op:
        case "add":
            return x + y
        case "sub":
            return x - y
        case "mult":
            return None if x.bit_length() + y.bit_length() > FOLD_BITS else x * y
        case "floordiv":
            return None if y == 0 else x // y
        case "mod":
            return None if y == 0 else x % y
        case "bitand":
            return x & y
        case "bitor":
            return x | y
        case "bitxor":
            return x ^ y
        case "lshift":
            if y < 0:
                return None
            if x == 0:
                return 0
            return x << y if x.bit_length() + y <= FOLD_BITS else None
        case "rshift":
            return None if y < 0 else x >> min(y, x.bit_length() + 1)
        case "pow":
            if y < 0:
                return None
            if x == 0 or abs(x) == 1:
                return 1 if y % 2 == 0 and (x != 0 or y == 0) else x
            if x.bit_length() * y > FOLD_BITS:
                return None
            power: int = x**y  # (Any to mypy: a negative y gives a float)
            return power
        case _:
            return None


def float_power(x: float, y: float) -> float:
    """x ** y as C's pow gives it, where CPython raises or gives a complex: y may be negative or no whole number though
    the exponent is one, as a float near it."""
    if x == 0.0 and y < 0.0:
        return math.copysign(math.inf, x) if y % 2 == 1 else math.inf
    if x < 0.0 and y % 1 != 0.0:
        return math.nan if math.isfinite(y) and math.isfinite(x) else math.pow(x, y)
    try:
        power: float = x**y
        return power
    except OverflowError:
        return -math.inf if x < 0 and y % 2 == 1 else math.inf


def scaled(x: float, by: int) -> float:
    try:
        return math.ldexp(x, by)
    except OverflowError:
        return -math.inf if x < 0 else math.inf


def floor_quotient(x: float, y: float) -> float:
    """floor(x / y) as C gives it. (y may be 0 though the int is not: a float near it.)"""
    if y == 0.0:
        return math.nan if x == 0.0 else math.copysign(math.inf, x) * math.copysign(1.0, y)
    return float(math.floor(x / y))


class Folding:
    def __init__(self, ints: Ints) -> None:
        self.ints = ints

    def wrapped(self, op: str, a: int, b: int) -> Wrapped | None:
        """a op b of two words, as compiled code computes it without big integers; None where it faults (a zero divisor,
        a negative count) or gives a float (a negative exponent)."""
        w = self.ints
        if op == "lshift" and b >= w.bits:
            return Wrapped(0, a != 0)
        if op == "pow" and b >= w.bits and abs(a) > 1:
            return Wrapped(w.wrap(pow(a, b, 1 << w.bits)), True)
        exact = fold(op, a, b)
        return None if exact is None else Wrapped(w.wrap(exact), not w.fits(exact))

    def const_value(self, x: Expr) -> int | None:
        """The value of a constant int expression that is a word; with big integers, None where it or one on the way to it
        is longer (computed when the program runs)."""
        if isinstance(x.ty, TFixed):
            return None  # wraps: not an int's value
        w = self.ints
        match x.e:
            case IntLit(n):
                return n if w.fits(n) else None
            case ConstRef(k):
                return k.int_value
            case Neg(y):
                v = self.const_value(y)
                if v is None or (w.big and v == w.lo):
                    return None
                return w.wrap(-v)
            case Arith(op, a, b):
                # (the right operand first: in a chain, n + m + ..., it is the short one, and one that is no
                # constant ends the walk)
                right = self.const_value(b)
                left = None if right is None else self.const_value(a)
                if left is None or right is None:
                    return None
                r = self.wrapped(op, left, right)
                return None if r is None or (w.big and r.differs) else r.value
            case _:
                return None

    def const_big(self, x: Expr) -> int | None:
        """A constant int expression's exact value, of any size (big integers on)."""
        if isinstance(x.ty, TFixed):
            return None
        match x.e:
            case IntLit(n):
                return n
            case ConstRef(k):
                if k.int_value is not None:
                    return k.int_value
                match k.value.e:
                    case IntLit(n) if not self.ints.fits(n):
                        return n
                    case _:
                        return None
            case Neg(y):
                v = self.const_big(y)
                return None if v is None else -v
            case Arith(op, a, b):
                right = self.const_big(b)
                if right is not None and right >= COUNT_LIMIT and (op == "lshift" or op == "pow"):
                    return None
                left = None if right is None else self.const_big(a)
                return None if left is None or right is None else fold(op, left, right)
            case _:
                return None

    def const_float(self, x: Expr) -> float | None:
        """The value of a constant float expression (Builtins.const_float); None for one that is not finite."""
        r: float | None = None
        match x.e:
            case FloatLit(_, bits):
                r = float_of(bits)
            case ToFloat(y):
                n = self.const_value(y)
                r = None if n is None else float(n)
            case Neg(y):
                v = self.const_float(y)
                r = None if v is None else -v
            case Arith(op, a, b) if isinstance(x.ty, TFloat):
                left = self.const_float(a)
                right = self.const_float(b)
                if left is not None and right is not None:
                    if op == "add":
                        r = left + right
                    elif op == "sub":
                        r = left - right
                    elif op == "mult":
                        r = left * right
                    elif op == "div" and right != 0.0:
                        r = left / right
            case _:
                pass
        return r if r is not None and math.isfinite(r) else None

    def folds(self, x: Expr) -> bool:
        """Whether an int expression is a constant the compiler folds: it cannot raise where the program runs."""
        if x.ty != TInt():
            return False
        return self.const_value(x) is not None or (self.ints.big and self.const_big(x) is not None)

    def exact(self, x: Expr) -> bool:
        """Whether a constant int expression's folding wrapped nowhere: its value is CPython's."""
        match x.e:
            case Neg(y):
                return self.exact(y) and self.const_value(y) != self.ints.lo
            case Arith(op, a, b):
                if not self.exact(a) or not self.exact(b):
                    return False
                left = self.const_value(a)
                right = self.const_value(b)
                if left is None or right is None:
                    return True
                r = self.wrapped(op, left, right)
                return r is None or not r.differs
            case _:
                return True

    # -- against CPython's value --

    def is_cpython(self, k: Folded) -> bool:
        """Whether the wrapped value is CPython's itself: consistent, and nearer the float than any other value congruent
        to it (`2**63 - 1` wraps on the way and is exact at the end)."""
        return k.consistent and abs(k.near) < 2.0**100 and abs(k.near - float(k.value)) < 2.0 ** (self.ints.bits - 2)

    def folded(self, x: Expr) -> Folded | None:
        if isinstance(x.ty, TFixed):
            return None
        match x.e:
            case IntLit(n):
                return Folded(n, float(n), True) if self.ints.fits(n) else None
            case ConstRef(k):  # a constant's own declaration was warned about
                return None if k.int_value is None else Folded(k.int_value, float(k.int_value), True)
            case Neg(y):
                inner = self.folded(y)
                if inner is None:
                    return None
                return Folded(self.ints.wrap(-inner.value), -inner.near, inner.consistent)
            case Arith(op, a, b):
                left = self.folded(a)
                right = self.folded(b)
                value = self.const_value(x)
                if left is None or right is None or value is None:
                    return None
                return self.combined(op, left, right, value)
            case _:
                return None

    def combined(self, op: str, x: Folded, y: Folded, value: int) -> Folded:
        both = self.is_cpython(x) and self.is_cpython(y)
        consistent = x.consistent and y.consistent
        match op:
            case "add":
                return Folded(value, x.near + y.near, consistent)
            case "sub":
                return Folded(value, x.near - y.near, consistent)
            case "mult":
                return Folded(value, x.near * y.near, consistent)
            case "pow":
                return Folded(value, float_power(x.near, y.near), consistent)
            case "lshift":
                return Folded(value, scaled(x.near, min(y.value, 4096)), consistent)
            case "floordiv" if both:  # the lowest // -1
                return Folded(value, floor_quotient(x.near, y.near), True)
            case "bitand" if (self.is_cpython(x) and x.value >= 0) or (self.is_cpython(y) and y.value >= 0):
                return Folded(value, float(value), True)  # a mask that is not negative bounds it
            case _ if both:
                return Folded(value, float(value), True)
            case "bitand" | "bitor" | "bitxor":
                return Folded(value, math.nan, consistent)
            case _:
                return Folded(value, math.nan, False)


def float_of(bits: int) -> float:
    """The float whose 64 bits these are; infinity for a nan too."""
    exponent = bits >> 52 & 0x7FF
    if exponent == 0x7FF:
        return math.inf
    part = float(bits & (1 << 52) - 1 | (1 << 52 if exponent > 0 else 0))
    r = math.ldexp(part, max(exponent, 1) - 1075)
    return -r if bits >> 63 & 1 == 1 else r


def masked_shift(folding: Folding, whole: Expr, op: str, a: Expr, b: Expr) -> Arith | None:
    """(x << n) & mask on ints, the mask a constant that is not negative (either way round) and the
    shift no constant: the shift (Types.masked_shift)."""
    if op != "bitand" or whole.ty != TInt():
        return None
    for s, m in [(a, b), (b, a)]:
        mask = folding.const_value(m)
        match s.e:
            case Arith("lshift", x, n) as shift if (
                mask is not None and mask >= 0 and s.ty == TInt() and x.ty == TInt() and n.ty == TInt()
            ):
                if m.ty == TInt() and folding.const_value(s) is None:
                    return shift
            case _:
                pass
    return None
