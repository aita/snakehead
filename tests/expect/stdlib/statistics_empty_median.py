# expect: no median for empty data
# expect-line: 12
"""median_low() and median_high() of empty data: CPython's StatisticsError (a ValueError) and
message, reported at the caller's line (the standard module's frame is not shown, SPEC.md 8.1
item 4)."""

from statistics import median_high, median_low


def main() -> None:
    empty: list[int] = []
    print(median_low(empty))
    print(median_high(empty))


if __name__ == "__main__":
    main()
