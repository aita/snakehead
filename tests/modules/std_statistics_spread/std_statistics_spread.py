# statistics: mean, median, variance, the means, covariance, regression and quantiles of floats.
# (in a directory of its own: CPython's statistics imports numbers, which tests/cases/numbers.py shadows)
import statistics
from statistics import StatisticsError, mean, median, stdev, variance

DATA: list[list[float]] = [
    [1.5, 2.5, 2.5, 2.75, 3.25, 4.75], [2.75, 1.75, 1.25, 0.25, 0.5, 1.25, 3.5], [0.1] * 10, [1e50, 1.0, -1e50, 2.5],
    [1e-300, 3e-300, 7.5], [1e16, 1.0, 1.0, 1.0], [-3.5, -1.25, 0.0, 2.0, 1000000.125], [0.1, 0.2, 0.3],
    [123456789.125, 123456789.25, 123456789.5], [5e-324, 1e-323, 1.5e-323],
]


def spread(d: list[float]) -> None:
    print(mean(d), median(d), variance(d), statistics.pvariance(d), stdev(d), statistics.pstdev(d))
    m = mean(d)
    print(variance(d, m), statistics.pvariance(d, m), stdev(d, m), statistics.pstdev(d, m), statistics.fmean(d))
    print(statistics.quantiles(d), statistics.quantiles(d, n=5, method="inclusive"))


for d in DATA:
    spread(d)

POSITIVE: list[list[float]] = [[40.0, 60.0], [54.0, 24.0, 36.0], [2.5, 3.0, 10.0], [7.25]]
for d in POSITIVE:
    print(statistics.geometric_mean(d), statistics.harmonic_mean(d))
print(statistics.harmonic_mean([1.0, 0.0, 4.0]) == 0, statistics.geometric_mean([1.0, 0.0, 4.0]))
print(statistics.harmonic_mean([40.0, 60.0], [5.0, 30.0]), statistics.fmean([85.0, 92.0, 83.0], [0.2, 0.3, 0.5]))

x = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0]
y = [1.5, 2.0, 3.25, 1.0, 2.0, 3.0, 1.0, 2.5, 30.0]
for a, b in [(x, y), (y, x), ([1e10, 2e10, 3e10], [3.0, 1.0, 2.0])]:
    print(statistics.covariance(a, b), statistics.correlation(a, b), statistics.correlation(a, b, method="ranked"))
    print(statistics.linear_regression(a, b))
    print(statistics.linear_regression(a, b, proportional=True))
line = statistics.linear_regression(x, y)
print(line.slope, line.intercept)


def errors(d: list[float]) -> None:
    for which in range(9):
        try:
            if which == 0:
                print(mean(d))
            elif which == 1:
                print(median(d))
            elif which == 2:
                print(variance(d))
            elif which == 3:
                print(stdev(d))
            elif which == 4:
                print(statistics.pvariance(d))
            elif which == 5:
                print(statistics.quantiles(d))
            elif which == 6:
                print(statistics.geometric_mean(d))
            elif which == 7:
                print(statistics.harmonic_mean(d))
            else:
                print(statistics.correlation(d, d))
        except StatisticsError as e:
            print(e)
        except ValueError as e:
            print(e)


empty: list[float] = [1.0]
empty.pop()
errors(empty)
errors([2.0])
errors([3.0, 3.0])
errors([-1.0, 2.0])
for bad in [[float("inf"), 1.0], [float("nan"), 1.0, 2.0], [float("inf"), float("-inf")]]:
    print(mean(bad), variance(bad), statistics.pvariance(bad))
    try:
        print(stdev(bad))
    except ValueError as e:
        print(e)
