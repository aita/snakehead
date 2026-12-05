# expect: OverflowError: timestamp out of range for platform time_t
# expect-line: 10
# expect-cpython: OverflowError
"""time.sleep(-inf): CPython's OverflowError, which comes before the check of a negative length."""

import time


def main() -> None:
    time.sleep(-float("inf"))


if __name__ == "__main__":
    main()
