"""decimal: many digits, and a precision far above them (MAX_PREC), which only an inexact result fills."""

import decimal
from decimal import Context, Decimal, localcontext


def digits(n: int, seed: int) -> str:
    out: list[str] = []
    x = seed
    for _ in range(n):
        x = (x * 1103515245 + 12345) % 2**31
        out.append(str(x >> 16 & 7))
    return "9" + "".join(out)


def factorial(n: Decimal, m: Decimal) -> Decimal:
    if n > m:
        return factorial(m, n)
    if m == 0:
        return Decimal(1)
    if n == m:
        return n
    return factorial(n, (n + m) // 2) * factorial((n + m) // 2 + 1, m)


def products() -> None:
    # (the hash is the value's remainder by 2**61 - 1)
    for na in [0, 1, 7, 8, 9, 17, 18, 100, 430, 431, 432, 2000, 6760]:
        for nb in [0, 8, 9, 433, 3000]:
            a = Decimal(digits(na, na + 1))
            b = Decimal(digits(nb, nb + 2)).scaleb(-nb)
            c = a * b
            both = c.adjusted() - na
            print(na, nb, both, c == b * a, hash(c) == hash(a) * hash(b) % (2**61 - 1), str(c)[:12], str(c)[-12:])
    for n in [1, 9, 10, 500, 5000]:
        nines = Decimal("9" * n)
        square = str(nines * nines)
        print(n, square == "9" * (n - 1) + "8" + "0" * (n - 1) + "1", nines * Decimal(-1) == -nines)


def exact(context: Context) -> None:
    one = Decimal(1)
    print(one / 8, Decimal(6) / 2, Decimal("100") / 4, Decimal("1.00") / Decimal("0.5"), Decimal(7) / Decimal(2) ** 40)
    print(Decimal(144).sqrt(), Decimal("2.25").sqrt(), Decimal("1E+7").sqrt() if context.prec < 100 else Decimal("1E+8").sqrt())
    print(Decimal(2) ** 100, Decimal("1.5") ** 7, Decimal(2) ** -5, Decimal(17) // 5, Decimal(17) % 5, divmod(Decimal(-17), 5))
    print(Decimal("1e30") // 7, Decimal("1.25").quantize(Decimal("0.1")), Decimal("1.500").normalize(), Decimal(9).remainder_near(5))
    print(context.flags[decimal.Inexact], context.flags[decimal.Rounded], context.flags[decimal.Clamped])


def inexact() -> None:
    try:
        print(Decimal(1) / 3)
    except MemoryError:
        print("1 / 3: MemoryError", decimal.getcontext().flags[decimal.InvalidOperation])
    try:
        print(Decimal(2).sqrt())
    except MemoryError:
        print("the root of 2: MemoryError")
    try:
        print(Decimal(3) ** -1)
    except MemoryError:
        print("3 ** -1: MemoryError")


def far(context: Context) -> None:
    # exponents far apart, where the digits between are zeros or nines
    one = Decimal(1)
    for e in [900, 1001, 5000]:
        big = Decimal(f"1E+{e}")
        for c in [big + one, big - one, one - big, big + Decimal("0.05"), big - Decimal(123456), Decimal(f"-37E+{e}") - 5, big + 0, 0 - big]:
            text = str(c)
            print(e, len(text), text[:8], text[-9:], text.count("9"), c + big - c == big)
    print(len(str(Decimal("1E+1000000") + 1)), context.flags[decimal.InvalidOperation])
    for number in ["1E+999999999999999999", "1E-999999999999999999"]:
        for step in range(5):
            x = Decimal(number)
            context.clear_flags()
            try:
                if step == 0:
                    print(str(x + 1)[:9])
                elif step == 1:
                    print(str(1 - x)[:9])
                elif step == 2:
                    print(str(x % 7)[:9])
                elif step == 3:
                    print(str(x // 7)[:9])
                else:
                    print(str(one.quantize(x))[:9])
            except MemoryError:
                print(number, step, "MemoryError", context.flags[decimal.InvalidOperation])
            except decimal.InvalidOperation:
                print(number, step, "InvalidOperation", context.flags[decimal.InvalidOperation])


def main() -> None:
    with localcontext(prec=10000) as context:
        products()
        third = Decimal(1) / 3
        print(str(third) == "0." + "3" * 10000, len(str(Decimal(2).sqrt())))
        exact(context)
    with localcontext(prec=decimal.MAX_PREC, Emax=decimal.MAX_EMAX, Emin=decimal.MIN_EMIN) as context:
        exact(context)
        inexact()
        far(context)
        f = factorial(Decimal(3000), Decimal(0))
        print(len(str(f)), str(f)[:20], hash(f))


main()
