"""An __init__ that names a generator or a class defined after its class: the constructor is
defined out of line, after them."""
from collections.abc import Iterator


class Bag:
    def __init__(self, n: int, step: int = 10) -> None:
        self.items = numbers(n, step)
        self.tag = Tag("bag")

    def take(self) -> int:
        return next(self.items)


class Shelf:
    def __init__(self) -> None:
        self.bag = Bag(2)
        self.count = 0


def numbers(n: int, step: int) -> Iterator[int]:
    for i in range(n):
        yield i * step


class Tag:
    def __init__(self, name: str) -> None:
        self.name = name


def main() -> None:
    b = Bag(3)
    print(b.take(), b.take(), b.tag.name)
    c = Bag(2, step=7)
    print(c.take(), c.take())
    s = Shelf()
    print(s.bag.take(), s.count)


if __name__ == "__main__":
    main()
