# python: >= 3.13
# expect: ValueError: invalid operation in fma
# expect-line: 11
# expect-cpython: ValueError
"""math.fma() of an infinity times zero: CPython 3.13's ValueError (a nan from numbers)."""

import math


def main() -> None:
    print(math.fma(math.inf, 0.0, 1.0))


if __name__ == "__main__":
    main()
