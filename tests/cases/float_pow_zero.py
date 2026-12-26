# 0.0 ** b: inf for minus infinity, a ZeroDivisionError for every other negative b.
import math


def power(a: float, b: float) -> str:
    try:
        return str(a ** b)
    except ZeroDivisionError as e:
        return str(e)


for a in (0.0, -0.0):
    for b in (-math.inf, math.inf, math.nan, 0.0, 2.0, -1.0, -0.5, -3.0):
        print(a, b, power(a, b))
