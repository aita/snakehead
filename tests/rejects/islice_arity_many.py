# error: 6:14: islice expected at most 4 arguments, got 5
import itertools


def main() -> None:
    for x in itertools.islice([1, 2], 0, 2, 1, 9):
        print(x)


main()
