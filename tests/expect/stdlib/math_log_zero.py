# expect: ValueError: expected a positive input, got 0.0
# expect-line: 11
# expect-cpython: ValueError
"""math.log10() of a float zero: CPython 3.14's ValueError, naming the float."""

import math


def main() -> None:
    x = 0.0
    print(math.log10(x))


if __name__ == "__main__":
    main()
