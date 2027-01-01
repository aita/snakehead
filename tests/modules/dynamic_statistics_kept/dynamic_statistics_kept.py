# snakehead: mode=python
"""What statistics gives of ints or Fractions, kept in names, fields and results: of the data's type, as CPython's."""
import statistics
from fractions import Fraction

m = statistics.mean([1, 2, 3])
print(m, m * 2, type(m).__name__)
data = [4, 4, 1]
median = statistics.median(data)
variance = statistics.variance([1, 3, 5])
spread = statistics.pvariance([2, 2])
print(median, median / 2, variance, spread)


class Report:
    def __init__(self, values):
        self.mean = statistics.mean(values)
        self.middle = statistics.median(values)


r = Report([1, 3])
print(r.mean, r.middle, Report([0.5, 1.5]).mean)


def average(values):
    if not values:
        return 0.0
    return statistics.mean(values)


print(average([1, 3]), average([]), average([1, 2]))
total = 0.0
total += statistics.mean([1, 3])
half = statistics.mean([Fraction(1, 2), Fraction(3, 2)])
low = statistics.harmonic_mean([0, 1])
print(total, half, low, {"mean": m, "of": average([5, 5])})
floats = [0.5, 2.5]
f = statistics.mean(floats)
print(f, f // 1, statistics.fmean([1, 2]), statistics.stdev([1, 3]))
