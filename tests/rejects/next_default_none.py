# error: 10:21: a default of type None for a generator of int is not supported yet (give one of type int)
from collections.abc import Generator, Iterator


def g() -> Iterator[int]:
    yield 1


def main() -> None:
    print(next(g(), None))


if __name__ == "__main__":
    main()
