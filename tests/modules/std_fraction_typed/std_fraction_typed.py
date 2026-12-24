"""fractions from typed code: the operators with ints, floats and Fractions, orders, formats."""

from fractions import Fraction


def show(a: Fraction, b: Fraction, k: int, x: float) -> None:
    print(a + b, a - b, a * b, a == b, a != b, a < b, a <= b, a > b, a >= b)
    print(a + k, a - k, a * k, k + a, k - a, k * a, a == k, k == a, a < k, a >= k, k < a)
    print(a + x, a - x, a * x, x + a, x - a, x * a, a == x, a < x, a > x, x < a)
    print(-a, +a, abs(a), bool(a), int(a), float(a), round(a), round(a, 2), round(a, -1), hash(a))
    print(a ** 2, a ** 0, a ** 2.0, a == "x", a != 1, a.numerator, a.denominator, a.is_integer(), a.as_integer_ratio())
    try:
        print(a / b, k / a, a / x, a // b, a % b, divmod(a, b), k // a, k % a, a ** -2, a // k, a % x)
    except ZeroDivisionError as e:
        print("zero", e)
    if a > 0 or b.denominator == 1:
        p = a ** b
        if isinstance(p, Fraction):
            print("F", p)
        else:
            print("f", p)
    if k > 0 or a.denominator == 1:
        print(k ** a)


def main() -> None:
    values = [Fraction(0), Fraction(1), Fraction(-3, 7), Fraction(22, 7), Fraction("1.25"), Fraction("-5/4"), Fraction(2.5), Fraction(4),
              Fraction("  3e-2 "), Fraction(7, -14), Fraction(Fraction(1, 3), Fraction(5, 9)), Fraction(10**12 + 1, 10**6)]
    for i, a in enumerate(values):
        b = values[(i * 5 + 3) % len(values)]
        for k in [0, 3, -2]:
            try:
                if a > 100:
                    break
                show(a, b, k, 0.5)
            except ZeroDivisionError as e:
                print("zero", e)
            except OverflowError as e:
                print("overflow")
    print(sorted(values)[:4], min(values), max(values), sum(values, Fraction(0)), sum(values))
    print(values.index(Fraction(4)), Fraction(4) in values, 4 in values, len({Fraction(1, 2), Fraction(2, 4)}), {Fraction(1, 2): 1}[Fraction(2, 4)])
    for spec in ["", ">10", "^12", "+", "#", ",", ".3f", "10.4e", "+.6g", "08.2f", "%", "z.1f", "#.3g"]:
        print(repr(format(Fraction(-12345, 11), spec)), repr(f"{Fraction(1, 3):{spec}}"))
    print(Fraction.from_float(0.1), Fraction.from_number(3), Fraction("22/7").limit_denominator(5), repr(Fraction(5, 10)), str(Fraction(8, 4)))
    for bad in ["", "1/0", "a", "1.5/2"]:
        try:
            Fraction(bad)
        except ValueError as e:
            print(e)
        except ZeroDivisionError as e:
            print(e)


main()
