# expect: OverflowError: timestamp too large to convert to C PyTime_t
# expect-line: 10
# expect-cpython: OverflowError
"""time.sleep(-10**10): CPython's OverflowError for an int, which comes before the check of a negative length."""

import time


def main() -> None:
    time.sleep(-(10**10))


if __name__ == "__main__":
    main()
