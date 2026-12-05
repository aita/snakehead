# expect: ValueError: expected a positive input, got 0.0
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.log(x, base) of a zero base: the base's ValueError, as CPython's loghelper reports it, at
the line of Snakehead's math.py (log(x, base) is written there)."""

import math


def main() -> None:
    print(math.log(2.0, 0.0))


if __name__ == "__main__":
    main()
