# expect: TypeError: reduce() of empty iterable with no initial value
"""reduce() of an empty list without an initial value: CPython's TypeError (a fault)."""

import operator
from functools import reduce


def main() -> None:
    xs: list[int] = []
    print(reduce(operator.add, xs))


if __name__ == "__main__":
    main()
