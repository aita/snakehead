# expect: ValueError: expected a positive input, got -inf
# expect-line: 10
# expect-cpython: ValueError
"""math.log2() of -inf: CPython 3.14's ValueError, naming it."""

import math


def main() -> None:
    print(math.log2(-math.inf))


if __name__ == "__main__":
    main()
