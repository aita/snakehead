# expect: no mode for empty data
# expect-line: 11
"""mode() and multimode() of empty data: CPython's StatisticsError (a ValueError) and message,
reported at the caller's line (the standard module's frame is not shown, SPEC.md 8.1 item 4)."""

from statistics import mode, multimode


def main() -> None:
    empty: list[int] = []
    print(mode(empty))
    print(multimode(empty))


if __name__ == "__main__":
    main()
