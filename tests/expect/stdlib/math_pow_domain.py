# expect: ValueError: math domain error
# expect-line: 10
# expect-cpython: ValueError
"""math.pow() of a negative number to a fractional power: CPython's ValueError."""

import math


def main() -> None:
    print(math.pow(-8.0, 1.0 / 3.0))


if __name__ == "__main__":
    main()
