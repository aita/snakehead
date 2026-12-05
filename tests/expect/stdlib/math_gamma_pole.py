# expect: ValueError: expected a noninteger or positive integer, got -3.0
# expect-line: 10
# expect-cpython: ValueError
"""math.gamma() at a pole: CPython 3.14's ValueError."""

import math


def main() -> None:
    print(math.gamma(-3))


if __name__ == "__main__":
    main()
