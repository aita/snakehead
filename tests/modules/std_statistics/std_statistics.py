"""statistics from snakehead's standard modules (stdlib/statistics.py), against CPython's:
median_low, median_high, mode, multimode and fmean. The empty-data errors are in
tests/expect/stdlib/statistics_empty_*.py."""

import statistics
from statistics import StatisticsError, fmean, median_high, median_low, mode, multimode


def medians() -> None:
    print(median_low([1, 2, 3]), median_high([1, 2, 3]))
    print(median_low([1, 2, 3, 4]), median_high([1, 2, 3, 4]))
    print(median_low([3.5, 1.5, 2.5]), median_high([3.5, 1.5, 2.5]))
    print(median_low([3.5, 1.5, 2.5, 4.5]), median_high([3.5, 1.5, 2.5, 4.5]))
    print(median_low(["b", "a", "c"]), median_high(["b", "a", "c"]))
    print(median_low([1]), median_high([1]), median_low([2, 1]), median_high([2, 1]))


def modes() -> None:
    print(mode([1, 2, 2, 3]), mode(["a", "b", "b", "a", "a"]))
    print(mode([4, 4, 5, 5]), mode([1.5, 2.5, 2.5]), mode([True, False, True]))
    print(multimode([1, 2, 2, 3, 3]), multimode([1]), multimode([1, 2, 3]))
    print(multimode(["x", "y", "y", "x"]), multimode([2, 1, 2, 1, 3]))
    # of empty data multimode gives [], where mode() raises (CPython 3.14)
    empty: list[int] = []
    print(multimode(empty))


def means() -> None:
    print(fmean([1, 2, 3, 4]), fmean([0.5, 0.25, 0.125]))
    print(fmean([1]), fmean([True, False, True]), fmean([0.1] * 10))
    print(fmean([1e100, 1.0, -1e100]), fmean([1.0, 2.0, 3.0, 4.0, 5.0]))


def errors_are_values() -> None:
    empty: list[int] = []
    try:
        median_low(empty)
    except ValueError as e:
        print(type(e).__name__, isinstance(e, StatisticsError), str(e))


def main() -> None:
    medians()
    modes()
    means()
    errors_are_values()


if __name__ == "__main__":
    main()
