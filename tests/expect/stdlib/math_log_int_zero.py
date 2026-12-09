# expect: ValueError: expected a positive input
# expect-not: got
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.log() of an int zero: CPython's ValueError for an int does not name the value."""

import math


def main() -> None:
    print(math.log(0))


if __name__ == "__main__":
    main()
