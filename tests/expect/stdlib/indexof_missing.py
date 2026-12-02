# expect: ValueError: sequence.index(x): x not in sequence
"""operator.indexOf() of a value the list does not hold: CPython's ValueError and message."""

import operator


def main() -> None:
    print(operator.indexOf([1, 2], 3))


if __name__ == "__main__":
    main()
