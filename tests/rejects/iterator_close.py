# error: 11:5: an Iterator has no close(): annotate the generator Generator[Y, S, R]
from collections.abc import Generator, Iterator


def g() -> Iterator[int]:
    yield 1


def main() -> None:
    it = g()
    it.close()


if __name__ == "__main__":
    main()
