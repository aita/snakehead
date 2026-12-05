# expect: ValueError: factorial() not defined for negative values
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.factorial() of a negative int: CPython's ValueError, at the line of Snakehead's math.py."""

import math


def main() -> None:
    print(math.factorial(-1))


if __name__ == "__main__":
    main()
