# error: 11:5: send() needs the generator's send type: annotate it Generator[Y, S, R]
from collections.abc import Generator, Iterator


def g() -> Iterator[int]:
    yield 1


def main() -> None:
    it = g()
    it.send(3)


if __name__ == "__main__":
    main()
