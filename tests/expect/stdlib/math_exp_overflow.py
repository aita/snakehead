# expect: OverflowError: math range error
# expect-line: 10
# expect-cpython: OverflowError
"""math.exp() of a large number: CPython's OverflowError."""

import math


def main() -> None:
    print(math.exp(1000.0))


if __name__ == "__main__":
    main()
