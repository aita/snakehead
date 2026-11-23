# error: 5:1: generators that make each other (ping and another) are not supported yet
from collections.abc import Generator, Iterator


def ping(n: int) -> Iterator[int]:
    if n > 0:
        yield from pong(n - 1)


def pong(n: int) -> Iterator[int]:
    yield n
    yield from ping(n)


def main() -> None:
    for x in ping(3):
        print(x)


if __name__ == "__main__":
    main()
