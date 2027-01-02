# snakehead: mode=python
"""Values of dynamic code given to Fraction()."""
from fractions import Fraction


def ratio(a, b=None):
    try:
        return Fraction(a, b) if b is not None else Fraction(a)
    except (TypeError, ValueError, ZeroDivisionError) as e:
        return type(e).__name__


print(ratio(3, 6), ratio("2/8"), ratio(0.75), ratio(Fraction(1, 3)), ratio(5), ratio(True), ratio("x"), ratio(1, 0))
print(ratio([1]), ratio(None), ratio(Fraction(3, 4), 2))
