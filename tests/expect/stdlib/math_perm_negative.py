# expect: ValueError: factorial() not defined for negative values
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.perm(n) of a negative n: factorial()'s ValueError, as CPython gives it, at the line of
Snakehead's math.py."""

import math


def main() -> None:
    print(math.perm(-1))


if __name__ == "__main__":
    main()
