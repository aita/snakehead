# snakehead: mode=python
# SPDX-License-Identifier: MIT
# int-size: 64
"""Fractions whose numerators and denominators fit: the arithmetic, the rounding and the texts are CPython's."""
import random
from fractions import Fraction


def make(r, big):
    return Fraction(r.randint(-big, big), r.randint(1, big))


def main():
    r = random.Random(4)
    for big in (12, 900, 30000):
        for _ in range(60):
            a, b = make(r, big), make(r, big)
            k = r.randint(0, 6)
            for op in "+-*/%<f=l^r.e":
                try:
                    if op == "+":
                        x = a + b
                    elif op == "-":
                        x = a - b
                    elif op == "*":
                        x = a * b
                    elif op == "/":
                        x = a / b
                    elif op == "%":
                        x = a % b
                    elif op == "<":
                        x = a < b
                    elif op == "f":
                        x = a // b
                    elif op == "=":
                        x = a == b
                    elif op == "l":
                        x = a.limit_denominator(k * 97 + 1)
                    elif op == "^":
                        x = a ** min(k, 3)
                    elif op == "r":
                        x = round(a, k)
                    elif op == ".":
                        x = f"{a:.{k}f}"
                    else:
                        x = f"{a:.{k}e}"
                    print(big, a, b, k, op, x)
                except (OverflowError, ZeroDivisionError) as e:
                    print(big, a, b, k, op, type(e).__name__)
    for f in (0.1, 3.141592653589793, 1e18, 2.5):
        try:
            print(f, str(Fraction(f)), str(Fraction(f).limit_denominator(1000)), [Fraction(f)][0] == [Fraction(1, 3)][0])
        except OverflowError as e:
            print(f, "OverflowError")
    for s in ("1.25", "3/9", "1e5", "2.5e-4", "0.12345678901"):
        try:
            print(s, str(Fraction(s)))
        except OverflowError:
            print(s, "OverflowError")


main()
