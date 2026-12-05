# expect: OverflowError: timestamp out of range for platform time_t
# expect-line: 10
# expect-cpython: OverflowError
"""time.sleep() of a length past what a 64-bit count of nanoseconds holds: CPython's OverflowError."""

import time


def main() -> None:
    time.sleep(1e10)


if __name__ == "__main__":
    main()
