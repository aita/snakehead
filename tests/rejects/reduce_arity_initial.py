# error: 7:11: reduce() takes at most 3 arguments (4 given)
import functools
import operator


def main() -> None:
    print(functools.reduce(operator.add, [1, 2], 0, initial=5))


main()
