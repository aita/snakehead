# error: 11:11: generator outer may let StopIteration out from this next() or send(), which CPython turns into a RuntimeError: catch it inside, or use next(g, default)
from collections.abc import Generator, Iterator


def inner() -> Iterator[int]:
    yield 1


def outer() -> Iterator[int]:
    it = inner()
    yield next(it)
    yield next(it)


def main() -> None:
    for x in outer():
        print(x)


if __name__ == "__main__":
    main()
