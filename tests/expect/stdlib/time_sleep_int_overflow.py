# expect: OverflowError: timestamp too large to convert to C PyTime_t
# expect-line: 10
# expect-cpython: OverflowError
"""time.sleep() of an int past what a 64-bit count of nanoseconds holds: CPython's OverflowError for an int, whose text differs from a float's."""

import time


def main() -> None:
    time.sleep(10**10)


if __name__ == "__main__":
    main()
