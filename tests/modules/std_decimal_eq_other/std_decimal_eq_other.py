"""== of a Decimal with an int, a float and what is no number, as CPython answers it, and its flags."""
from decimal import Decimal, FloatOperation, InvalidOperation, getcontext


def poly(x: Decimal) -> Decimal:
    return x * x + 2 * x + 1


def not_numbers() -> None:
    n = Decimal("NaN")
    s = Decimal("sNaN")
    print(n == 1, n != 1, n == n, n == 0.5, n == "a")
    for o in [1, 2]:
        try:
            print(s == o)
        except InvalidOperation:
            print("invalid")
    try:
        print(s == 0.5)
    except InvalidOperation:
        print("invalid")
    print(s == "a")
    ctx = getcontext()
    ctx.flags[FloatOperation] = False
    print(Decimal(1) == 1, ctx.flags[FloatOperation], Decimal(1) == 1.0, ctx.flags[FloatOperation])
    print(Decimal(1) == True, Decimal("1e400") == 10**400, Decimal("Infinity") == float("inf"), Decimal("0.1") == 0.1)
    print({Decimal(1): "a"}[Decimal("1.0")], poly(Decimal("0.5")))


def main() -> None:
    d = Decimal("0.0")
    print(d == 0, d != 0, d == 0.5, 0 == d, d == "x", Decimal("0.5") == 0.5, d == None)
    print(Decimal(3) in [Decimal(1), Decimal(3)], [Decimal(1)] == [Decimal("1.0")])
    x: int | Decimal = Decimal(2)
    print(x == 2)
    print(sum([Decimal("1.5"), Decimal(2)]), sum([Decimal(1)], Decimal("0.5")))


main()
not_numbers()
