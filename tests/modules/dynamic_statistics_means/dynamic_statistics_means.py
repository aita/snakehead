# snakehead: mode=python
"""fmean, geometric_mean and median_grouped of what dynamic code gives them: ints, floats, Fractions and Decimals, mixed too."""

from decimal import Decimal
from fractions import Fraction
from statistics import fmean, geometric_mean, median_grouped


def says(f, *args):
    try:
        print(f.__name__, f(*args))
    except Exception as e:
        print(f.__name__, type(e).__name__, e)


class Half:
    def __float__(self):
        return 0.5


for data in [[1, 2, 3], [1, 2.5, True], [Fraction(1, 3), 2], [Decimal("1.5"), Decimal(3)], [], ["a"], [None], (4, 4, 5), {7: 0}, range(1, 5), 5]:
    says(fmean, data)
    says(geometric_mean, data)
    says(median_grouped, data)
says(fmean, [Half(), 1])
says(fmean, (x for x in [1, 2, 4]))
says(fmean, [1, 2, 3], [1, 0.5, 2])
says(fmean, [10**16, 1], [1, 1])
says(fmean, [Fraction(1, 3), 2], [3, 1])
says(fmean, [Decimal(1), 2], [3, 1])
says(fmean, [1, 2], [1])
says(fmean, [1, 2], [1, -1])
says(geometric_mean, [1, 0, 2])
says(geometric_mean, [1, -2])
says(geometric_mean, [float("inf"), 0])
says(geometric_mean, [float("nan"), 1])
says(median_grouped, [1, 2, 2, 3, 4, 4, 4, 4, 4, 5], 2)
says(median_grouped, [Fraction(5, 2), Fraction(5, 2)], Fraction(1, 2))
says(median_grouped, ["a", "b"])
says(fmean, [10**400])
