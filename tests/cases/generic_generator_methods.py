# Generator methods of generic classes, iterated where the call is made, passed on and closed early; and a bounded
# type parameter's value stored where a `T | None` is.
from collections.abc import Iterator


class Item:
    def __init__(self, n: int) -> None:
        self.n = n

    def size(self) -> int:
        return self.n


class Box[T]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def add(self, x: T) -> "Box[T]":
        self.items.append(x)
        return self

    def swap(self, i: int, j: int) -> None:
        a = self.items[i]
        self.items[i] = self.items[j]
        self.items[j] = a

    def walk(self) -> Iterator[T]:
        for x in self.items:
            yield x

    def every(self, step: int, first: int = 0) -> Iterator[T]:
        i = first
        while i < len(self.items):
            yield self.items[i]
            i += step

    def guarded(self) -> Iterator[T]:
        try:
            for x in self.items:
                yield x
        finally:
            print("closed")

    def twice(self) -> Iterator[T]:
        for x in self.walk():
            yield x
        yield from self.walk()

    def count(self) -> int:
        n = 0
        for _ in self.every(2):
            n += 1
        return n

    @staticmethod
    def repeat(x: T, n: int) -> Iterator[T]:
        for _ in range(n):
            yield x


class Named(Box[str]):
    def shout(self) -> Iterator[str]:
        for s in self.walk():
            yield s.upper()


class Base[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    def walk(self) -> Iterator[T]:
        yield self.x


class Below[T](Base[T]):
    def walk(self) -> Iterator[T]:
        yield self.x
        yield self.x


class Largest[T: Item]:
    def __init__(self) -> None:
        self.best: T | None = None
        self.seen: list[T | None] = []

    def offer(self, x: T) -> T | None:
        old = self.best
        if old is None or x.size() > old.size():
            self.best = x
        self.seen.append(x)
        return old


def total(b: Box[int]) -> int:
    t = 0
    for x in b.walk():
        for y in b.every(2, first=1):
            t += x * y
    return t


def lengths[T](b: Box[T]) -> int:
    n = 0
    for _ in b.twice():
        n += 1
    return n


def main() -> None:
    b: Box[int] = Box()
    b.add(1).add(2).add(3)
    b.swap(0, 2)
    print(list(b.walk()), total(b), b.count(), lengths(b))
    for x in b.guarded():
        print(x)
        if x == 2:
            break
    try:
        for x in b.guarded():
            raise ValueError(x)
    except ValueError as e:
        print("raised", e)
    s = Named()
    s.add("a").add("b")
    for w in s.shout():
        print(w)
    for w in s.walk():
        print(w)
    for k in Box.repeat(7, 2):
        print(k)
    objs: Box[Item] = Box()
    for i in range(200):
        objs.add(Item(i))
    t = 0
    for o in objs.every(3):
        t += o.n
    print(t)
    bases: list[Base[int]] = [Base(1), Below(2)]
    for h in bases:
        for v in h.walk():
            print(v)
    big: Largest[Item] = Largest()
    print(big.offer(Item(3)) is None)
    old = big.offer(Item(5))
    print(old.n if old is not None else 0, big.best.n if big.best is not None else 0, len(big.seen))


main()
