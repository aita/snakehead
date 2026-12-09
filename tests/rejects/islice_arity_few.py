# error: 6:14: islice expected at least 2 arguments, got 1: CPython raises this TypeError when the call runs, mypy rejects it
from itertools import islice


def main() -> None:
    for x in islice([1, 2]):
        print(x)


main()
