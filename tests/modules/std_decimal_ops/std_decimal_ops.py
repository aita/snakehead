"""decimal: the operations beyond arithmetic (as_tuple, the tuple form, logical_*, next_*, rotate, ...)."""

import decimal
from decimal import Context, Decimal, DecimalTuple, FloatOperation, localcontext
from fractions import Fraction

VALUES = ["0", "-0", "1", "-3", "101", "1111111111", "123456789", "-987654321.5", "0.001", "-1E-7", "9999999999",
          "1E-20", "Inf", "-Inf", "NaN", "-NaN12", "sNaN7"]
CTX = [Context(prec=9, Emax=20, Emin=-20),
       Context(prec=4, Emax=5, Emin=-5, traps=[decimal.InvalidOperation, decimal.Underflow, decimal.Overflow])]


def flags(c: Context) -> str:
    out = ""
    if c.flags[decimal.InvalidOperation]:
        out += "0"
    if c.flags[decimal.DivisionByZero]:
        out += "1"
    if c.flags[decimal.Inexact]:
        out += "2"
    if c.flags[decimal.Rounded]:
        out += "3"
    if c.flags[decimal.Subnormal]:
        out += "4"
    if c.flags[decimal.Underflow]:
        out += "5"
    if c.flags[decimal.Overflow]:
        out += "6"
    if c.flags[decimal.Clamped]:
        out += "7"
    return out

def unary(c: Context, a: Decimal, name: str) -> str:
    if name == "logb":
        return str(c.logb(a))
    if name == "next_plus":
        return str(c.next_plus(a))
    if name == "next_minus":
        return str(c.next_minus(a))
    if name == "number_class":
        return c.number_class(a)
    if name == "logical_invert":
        return str(c.logical_invert(a))
    return f"{c.is_normal(a)}{c.is_subnormal(a)}{a.as_tuple()}{again(a)}"

def binary(c: Context, a: Decimal, b: Decimal, name: str) -> str:
    if name == "compare_signal":
        return str(c.compare_signal(a, b))
    if name == "compare_total_mag":
        return str(c.compare_total_mag(a, b))
    if name == "max_mag":
        return str(c.max_mag(a, b))
    if name == "min_mag":
        return str(c.min_mag(a, b))
    if name == "logical_and":
        return str(c.logical_and(a, b))
    if name == "logical_or":
        return str(c.logical_or(a, b))
    if name == "logical_xor":
        return str(c.logical_xor(a, b))
    if name == "next_toward":
        return str(c.next_toward(a, b))
    if name == "remainder_near":
        return str(c.remainder_near(a, b))
    if name == "rotate":
        return str(c.rotate(a, b))
    if name == "shift":
        return str(c.shift(a, b))
    if name == "scaleb":
        return str(c.scaleb(a, b))
    return str(c.fma(a, b, Decimal("-2.5")))

def show(sign: int, digits: tuple[int, ...], exponent: int) -> None:
    try:
        d = Decimal((sign, digits, exponent))
        print(repr(d), d.as_tuple())
    except ValueError as e:
        print("ValueError", e)


def again(a: Decimal) -> str:
    """the Decimal made from a finite one's as_tuple()"""
    t = a.as_tuple()
    exponent = t.exponent
    if isinstance(exponent, int):
        return str(Decimal((t.sign, t.digits, exponent)))
    return "special " + exponent


def with_fractions() -> None:
    values = [Decimal("0.5"), Decimal("-3"), Decimal("Infinity"), Decimal("-Infinity"), Decimal("NaN"), Decimal("0.333")]
    for d in values:
        for f in [Fraction(1, 2), Fraction(-3), Fraction(1, 3)]:
            print(d == f, f == d, d != f)
            if not d.is_nan():
                print(d < f, d <= f, d > f, d >= f)
    print(hash(Decimal("0.5")) == hash(Fraction(1, 2)))
    print(Decimal("0.00") == 0, Decimal("0.5") == 0.5, 0 == Decimal(0), Decimal(1) != 1, Decimal("0.1") == 0.1)


def the_rest() -> None:
    show(2, (1,), 0)
    show(0, (10,), 0)
    show(0, (-1,), 0)
    show(0, (), 0)
    show(1, (0, 0, 5), 2)
    t = DecimalTuple(1, (3, 1, 4), -2)
    print(t, t.sign, t.digits, t.exponent, again(Decimal("-3.14")), Decimal("sNaN12").as_tuple())
    print(Decimal((0, (1, 5), -1)), Context(prec=1).create_decimal((0, (1, 5), -1)))
    print(Decimal.from_float(0.1), Decimal.from_float(7), Decimal.from_float(-0.0), Decimal.from_float(float("inf")))
    print(Decimal.from_number(5), Decimal.from_number(Decimal("1.5")), Decimal.from_number(0.5))
    print(Context(prec=10).create_decimal_from_float(0.1))
    with localcontext() as ctx:
        ctx.traps[FloatOperation] = True
        try:
            Decimal.from_number(0.5)
        except FloatOperation as e:
            print(e)
        print(Decimal.from_float(0.5), ctx.create_decimal_from_float(0.25))
    c = Context(prec=5)
    print(c.copy_abs(Decimal(-3)), c.copy_negate(3), c.copy_sign(3, -1), c.copy_decimal(4), c.canonical(Decimal(2)))
    print(c.is_canonical(Decimal(1)), c.is_finite(1), c.is_infinite(1), c.is_nan(1), c.is_qnan(1), c.is_snan(1), c.is_signed(-1), c.is_zero(0))
    print(c.radix(), Decimal(2).radix(), c.same_quantum(1, 2), c.compare_total(1, 2), c.to_integral(Decimal("2.5")), c.to_integral_exact(Decimal("2.5")))
    print(c.fma(2, 3, 4), Decimal(2).fma(Decimal("123456789"), 1), c.scaleb(1, 3), c.shift(123, 1), c.rotate(123, -1))
    print(Decimal("1.5").number_class(), Decimal("1E-999999999").number_class(), Decimal(5).logb(), Decimal(5).next_plus(c))


def main() -> None:
    values = [Decimal(v) for v in VALUES]
    for i, base in enumerate(CTX):
        for name in ["logb", "next_plus", "next_minus", "number_class", "logical_invert", "tuple"]:
            for a in values:
                c = base.copy()
                try:
                    r = unary(c, a, name)
                except ArithmeticError as e:
                    r = str(e)
                print(i, name, a, r, flags(c))
        for name in ["compare_signal", "compare_total_mag", "max_mag", "min_mag", "logical_and", "logical_or",
                     "logical_xor", "next_toward", "remainder_near", "rotate", "shift", "scaleb", "fma"]:
            for a in values:
                for b in values:
                    c = base.copy()
                    try:
                        r = binary(c, a, b, name)
                    except ArithmeticError as e:
                        r = str(e)
                    print(i, name, a, b, r, flags(c))

the_rest()
main()
with_fractions()
