from collections.abc import Iterator


class Ref:
    def __init__(self, n: int) -> None:
        self.n = n


class Box[T]:
    def __init__(self) -> None:
        self.items: list[T | None] = []

    def walk(self) -> Iterator[T | None]:
        for x in self.items:
            yield x


def latest[T](xs: list[T]) -> Iterator[T | None]:
    last: T | None
    last = None
    for x in xs:
        yield last
        last = x
    yield last


b: Box[Ref] = Box()
b.items.append(Ref(1))
b.items.append(None)
print([0 if x is None else x.n for x in b.walk()])
print([0 if x is None else x.n for x in latest([Ref(4), Ref(5)])])
