"""Classes with a __next__: loops, next() with and without a default, iterator arguments."""

import itertools
from collections.abc import Iterator


class Count:
    def __init__(self, stop: int) -> None:
        self.i = 0
        self.stop = stop

    def __iter__(self) -> "Count":
        return self

    def __next__(self) -> int:
        if self.i >= self.stop:
            raise StopIteration
        self.i += 1
        return self.i


class Doubled(Count):
    def __next__(self) -> int:
        return 2 * super().__next__()


class Lines:
    """An __iter__ annotated Iterator[str] that gives the object itself."""

    def __init__(self, text: str) -> None:
        self.rest = text.split("\n")

    def __iter__(self) -> Iterator[str]:
        return self

    def __next__(self) -> str:
        if not self.rest:
            raise StopIteration
        return self.rest.pop(0)


class Bag:
    """A container whose __iter__ makes an iterator each time."""

    def __init__(self, n: int) -> None:
        self.n = n

    def __iter__(self) -> Count:
        return Count(self.n)


class Broken:
    def __iter__(self) -> "Broken":
        return self

    def __next__(self) -> int:
        raise ValueError("broken")


def main() -> None:
    c = Count(6)
    print(next(c), next(c, None))
    for x in c:
        print(x)
        if x == 4:
            break
    print([x * 10 for x in c], next(c, -1))
    try:
        next(c)
    except StopIteration:
        print("stop")
    for x in Doubled(3):
        print("doubled", x)
    print(sum(Count(4)), max(Count(3)), sorted(Doubled(2)), list(Count(2)))
    lines = Lines("a\nb\nc")
    print(next(lines))
    for line in lines:
        print("line", line)
    bag = Bag(2)
    print([(a, b) for a in bag for b in bag])
    for i, x in enumerate(Count(2)):
        print(i, x)
    print(list(itertools.islice(Count(100), 3)))
    try:
        for x in Broken():
            print(x)
    except ValueError as e:
        print("caught", e)
    shared: Count = Doubled(2)
    print([x for x in shared])


main()
