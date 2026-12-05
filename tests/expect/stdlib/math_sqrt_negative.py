# expect: ValueError: expected a nonnegative input, got -2.0
# expect-line: 11
# expect-cpython: ValueError
"""math.sqrt() of a negative number: CPython 3.14's ValueError and message, at the caller's line
(the runtime's function is called there)."""

import math


def main() -> None:
    print(math.sqrt(-2.0))


if __name__ == "__main__":
    main()
