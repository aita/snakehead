# expect: ValueError: cannot convert float NaN to integer
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.floor() of a nan: CPython's ValueError (an infinity is an OverflowError),
reported at the line of Snakehead's math.py (floor() takes an int or a float)."""

import math


def main() -> None:
    print(math.floor(math.nan))


if __name__ == "__main__":
    main()
