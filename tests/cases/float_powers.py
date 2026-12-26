# SPDX-License-Identifier: MIT
"""a ** b and math.pow() of floats where one is zero, infinite or a nan: 0.0 ** -inf is inf, not an error."""
import math

inf = float("inf")


def p(a: float, b: float) -> str:
    try:
        return str(a ** b)
    except ZeroDivisionError as e:
        return str(e)


def q(a: float, b: float) -> str:
    try:
        return str(math.pow(a, b))
    except ValueError as e:
        return str(e)


for a in (0.0, -0.0, 1.0, 0.5, inf, -inf, float("nan")):
    print([p(a, b) for b in (inf, -inf, -1.0, -2.0, 0.0, float("nan"))], [q(a, b) for b in (inf, -inf, -1.0)])
