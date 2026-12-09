# error: 7:11: reduce() takes at most 3 arguments (4 given): CPython raises this TypeError when the call runs, mypy rejects it
import operator
from functools import reduce


def main() -> None:
    print(reduce(operator.add, [1, 2], 0, 5))


main()
