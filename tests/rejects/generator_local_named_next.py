# error: 5:1: a local of generator count named next is not supported yet
from collections.abc import Iterator


def count(n: int) -> Iterator[int]:
    next = 0
    while next < n:
        yield next
        next += 1


def main() -> None:
    for x in count(3):
        print(x)


if __name__ == "__main__":
    main()
