# expect: ValueError: expected a positive input
# expect-not: got
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.log(x, base) of an int base of zero: CPython's ValueError for an int does not name the
value (a float base's does, math_log_base_zero.py)."""

import math


def main() -> None:
    print(math.log(8, 0))


if __name__ == "__main__":
    main()
