# expect: StatisticsError: fmean requires at least one data point
# expect-line: 11
"""fmean() of empty data: CPython's StatisticsError (a ValueError) and message, reported at the
caller's line (the standard module's frame is not shown, SPEC.md 8.1 item 4)."""

from statistics import fmean


def main() -> None:
    empty: list[float] = []
    print(fmean(empty))


if __name__ == "__main__":
    main()
