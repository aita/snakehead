# snakehead: mode=python
# statistics of any numbers: ints give an int where the result is one, of any size, and Fractions and Decimals keep their type.
import statistics
from decimal import Decimal
from fractions import Fraction
from statistics import mean, median, mode


def show(f, *xs, **kw):
    try:
        r = f(*xs, **kw)
        print(f.__name__, type(r).__name__, r)
    except (ValueError, TypeError) as e:
        # (which of the two types is named first is the order of a set of them)
        print(f.__name__, type(e).__name__, "coerce" if "coerce" in str(e) else e)


F, D = Fraction, Decimal
sets = [
    [1, 2, 3], [1, 2, 4, 6], [3, 1.5, 2, 8, 5], [2**70, 2**70 + 2], [True, False, True], [0.1, 0.2, 0.3], [5],
    [F(1, 3), F(1, 6), 2], [F(1, 2), 0.25], [D("1.1"), D("2.25"), 3], [D(1), 2.5], [], [float("inf"), 1, 2], (4, 4, 4), range(5), ["b", "a"],
]
for data in sets:
    for f in (mean, median, statistics.median_low, statistics.median_high, statistics.variance, statistics.pvariance,
              statistics.stdev, statistics.pstdev, statistics.harmonic_mean, mode, statistics.multimode, statistics.quantiles):
        show(f, data)
print(mean(x * x for x in range(3)), mean({1: 0, 3: 0}), mode([(1, 2), None, (1, 2)]), statistics.multimode("aabb"))
show(statistics.variance, [1, 2, 3], 2)
show(statistics.pvariance, [1, 2, 3], mu=2.0)
show(statistics.harmonic_mean, [40, 60], weights=[5, 30])
show(statistics.harmonic_mean, [40, -60])
show(statistics.harmonic_mean, [0, 60])
show(statistics.quantiles, [1, 2, 3], n=1)
show(statistics.quantiles, range(10), n=5, method="inclusive")
show(statistics.quantiles, [1, 2], method="x")
