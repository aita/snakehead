# decimal: construction, text, comparisons, hashing, the context, its signals and localcontext().
import decimal
from decimal import (BasicContext, Clamped, Context, Decimal, DecimalException, DefaultContext,
                     DivisionByZero, ExtendedContext, FloatOperation, Inexact, InvalidOperation,
                     Overflow, ROUND_DOWN, ROUND_HALF_UP, Rounded, Underflow, getcontext,
                     localcontext, setcontext)


def construct() -> None:
    for text in ["1.5", "  +.5 ", "1.", "-Inf", "infinity", "nan", "-sNaN007", "1_000.5", "1__0", "_1", "１２.３",
                 "0.00", "-0", "1E+5", "123E-10", "0E-7", "1e000000000000000001"]:
        d = Decimal(text)
        print(repr(d), d, d.to_eng_string())
    print(Decimal(), Decimal(-12), Decimal(10 ** 30), Decimal(True), Decimal(Decimal("2.50")))
    print(Decimal(0.1), Decimal(-0.0), Decimal(2.5), Decimal(1e300).adjusted(), Decimal(float("inf")))
    for bad in ["", "1e", "e5", "1.2.3", "--1", "infin", "0x1", "1 2"]:
        try:
            Decimal(bad)
        except InvalidOperation as e:
            print(repr(bad), e)
    print(Context(traps=[]).create_decimal("x"), Decimal("x", ExtendedContext))


def money() -> None:
    price = Decimal("19.99")
    cent = Decimal("0.01")
    total = price * 3
    tax = (total * Decimal("0.0825")).quantize(cent, rounding=ROUND_HALF_UP)
    print(total, tax, total + tax, round(total, 1), round(total), int(total), float(total))
    print(100 - total, total - 100, 2 * total, total / 3, 1 / Decimal(3), 10 // Decimal(3), 10 % Decimal(3))
    q, r = divmod(total, Decimal(7))
    print(q, r, -total, +total, abs(-total), total.normalize(), Decimal("1200").normalize())
    prices = [Decimal("5"), Decimal("1.5"), Decimal("3.25"), Decimal("-2")]
    print(sorted(prices), min(prices), max(prices))
    running = Decimal(0)
    for p in prices:
        running += p
    print(running, running.as_integer_ratio(), running.as_integer_ratio()[1])


def compare() -> None:
    a = Decimal("1.50")
    b = Decimal("1.5")
    print(a == b, a != b, a < 2, a > 1, 1 < a, 2 >= a, a < 1.6, a >= 1.5, a.compare(b), a.compare_total(b))
    print(hash(a) == hash(b), hash(Decimal(7)) == hash(7), hash(Decimal("0.5")) == hash(0.5), hash(Decimal(-1)),
          hash(Decimal("-Infinity")), len({a, b, Decimal("1.500")}), {a: "x"}[b], b in [a])
    nan = Decimal("NaN")
    print(nan == nan, nan != nan, bool(nan), bool(Decimal("0.00")))
    for k in range(3):
        try:
            if k == 0:
                print(nan < a)
            elif k == 1:
                print(Decimal("sNaN") == a)
            else:
                print(hash(Decimal("sNaN")))
        except (InvalidOperation, TypeError) as e:
            print(type(e).__name__, e)


def contexts() -> None:
    print(getcontext())
    print(DefaultContext)
    print(BasicContext)
    print(ExtendedContext)
    with localcontext(prec=5) as ctx:
        print(Decimal(1) / Decimal(7), getcontext() is ctx, ctx.flags[Inexact], ctx.flags[Clamped])
        with localcontext(rounding=ROUND_DOWN) as inner:
            print(Decimal(2) / Decimal(3), inner.prec)
        print(Decimal(2) / Decimal(3))
        ctx.clear_flags()
        ctx.traps[Inexact] = True
        try:
            Decimal(1) / Decimal(3)
        except Inexact as e:
            print(e, ctx.flags[Inexact], ctx.flags[Rounded])
        try:
            Decimal("123456").quantize(Decimal(1))
        except InvalidOperation as e:
            print(e)
    for zero in [Decimal(0), Decimal(1)]:
        try:
            print(zero / Decimal(0))
        except ZeroDivisionError as e:
            print("ZeroDivisionError", e)
        except InvalidOperation as e:
            print("InvalidOperation", e)
    with localcontext(Context(prec=4, Emax=5, Emin=-5, traps=[])) as ctx:
        print(Decimal("9999E+3") * 10, Decimal("1E-5") / 10000, ctx)
        ctx.traps[Overflow] = True
        try:
            print(Decimal("9999E+3") * 10)
        except Inexact as e:
            print(e)
        ctx.traps[Underflow] = True
        try:
            print(Decimal("1E-5") / 7777777)
        except ArithmeticError as e:
            print(e)
    with localcontext() as ctx:
        ctx.traps[FloatOperation] = True
        for k in range(3):
            try:
                if k == 0:
                    Decimal(0.5)
                elif k == 1:
                    print(Decimal(1) < 0.5)
                else:
                    print(Decimal(1) == Decimal(1))
            except DecimalException as e:
                print(e)
    mine = Context(prec=3, capitals=0)
    old = getcontext()
    setcontext(mine)
    print(Decimal("1E+5") + 0, Decimal(1) / 3, decimal.getcontext().prec)
    setcontext(old)
    print(Decimal(1) / 3)
    print(mine.add(1, Decimal("2.345")), mine.divide(1, 7), mine.multiply(3, 3), mine.subtract(1, 2),
          mine.quantize(Decimal("1.234"), Decimal("0.1")), mine.to_sci_string(Decimal("1e9")), mine.divmod(7, 2))
    for k in range(5):
        try:
            if k == 0:
                Context(prec=0)
            elif k == 1:
                Context(rounding="x")
            elif k == 2:
                Context(Emin=1)
            elif k == 3:
                Context(clamp=2)
            else:
                mine.prec = -1
        except (ValueError, TypeError) as e:
            print(type(e).__name__, e)
    print(getcontext().flags[DivisionByZero], decimal.MAX_PREC, decimal.MIN_EMIN, decimal.ROUND_05UP)


def big() -> None:
    with localcontext(prec=6000):
        x = Decimal(1) / Decimal(7)
        print(len(str(x)), str(x)[-12:], str(x * x)[-12:], (x * 7).adjusted())
    y = Decimal("9" * 5000)
    print(len(str(y)), y)


construct()
money()
compare()
contexts()
big()
