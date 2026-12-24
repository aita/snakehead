# SPDX-License-Identifier: MIT
"""fractions (a dynamic module) from typed code: an operator's result is an Any, narrowed to a Fraction or a float
(CPython's own tests of it are run by tests/cpython_lib_test.py). Not in tests/cases, whose
numbers.py CPython would import instead of its own."""
import math
from fractions import Fraction

from snakehead.types import narrow


def harmonic(n: int) -> Fraction:
    total = Fraction(0)
    for k in range(1, n + 1):
        total = narrow(Fraction, total + Fraction(1, k))
    return total


def main() -> None:
    a = Fraction(1, 3)
    b = Fraction("2.50")
    print(a, b, repr(a), Fraction(0.1), Fraction(6, -4), Fraction(" -3/9 "), Fraction("1_0e-2"))
    print(narrow(Fraction, a + b), narrow(Fraction, a * 3), narrow(Fraction, 1 / b), narrow(float, a + 0.5))
    print(narrow(int, b // 1), narrow(Fraction, b % 1), narrow(Fraction, b**-3), narrow(Fraction, -a))
    print(a < b, a == Fraction(2, 6), b == 2.5, a > 1, 0 < a, hash(b) == hash(2.5), {a: "third"}[Fraction(3, 9)])
    print(float(a), int(b), a.numerator, a.denominator, b.as_integer_ratio(), Fraction(4, 2).is_integer())
    print(Fraction(math.pi).limit_denominator(1000), harmonic(20))
    print(f"{b:.3f} {a:.10e} {b:>8} {a:%} {harmonic(30):,}")
    for bad in ["1/0", "x", "1.2.3", "3 / 4 5"]:
        try:
            print(Fraction(bad))
        except (ValueError, ZeroDivisionError) as e:
            print(type(e).__name__, e)


if __name__ == "__main__":
    main()
