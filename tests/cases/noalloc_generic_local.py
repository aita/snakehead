"""A local assigned in both arms, of a type parameter's type or a container's: nothing is made for it before that."""

from collections.abc import Iterator

from snakehead.pragma import noalloc


@noalloc
def pick[T](a: T, b: T, c: bool) -> T:
    if c:
        r = a
    else:
        r = b
    return r


def both[T](a: T, b: T) -> Iterator[T]:
    for c in (True, False):
        if c:
            r = a
        else:
            r = b
        yield r


@noalloc
def longer(a: list[int], b: list[int]) -> list[int]:
    if len(a) > len(b):
        r = a
    else:
        r = b
    return r


@noalloc
def swapped[K](
    a: dict[str, int], b: frozenset[int], k: K, c: bool
) -> tuple[dict[str, int], frozenset[int], tuple[K, int]]:
    if c:
        d = a
        f = b
        p = (k, 1)
    else:
        p = (k, 2)
        d = a
        f = b
    return d, f, p


class Point:
    def __init__(self, x: int) -> None:
        self.x = x


def main() -> None:
    x = [1]
    y = [2]
    n = 0
    for i in range(1000):
        n += pick(x, y, i % 2 == 0)[0]
    print(n, x, y)
    print(
        pick({"a": 1}, {"b": 2}, False),
        pick({1}, {2}, True),
        pick(bytearray(b"p"), bytearray(b"q"), False),
    )
    print(
        pick("s", "t", True),
        pick(1.5, 2.5, False),
        pick(10**30, 3, True),
        pick(b"u", b"v", False),
    )
    print(pick(([1], "a"), ([2], "b"), False), pick(Point(1), Point(2), False).x)
    print(longer(x, y), longer([1, 2], y))
    print(
        swapped({"a": 1}, frozenset([4]), y, True),
        swapped({"b": 1}, frozenset([5]), "k", False),
    )
    u: list[int] | str = [3]
    v: list[int] | str = "w"
    print(pick(u, v, True), pick(u, v, False))
    print(
        list(both(x, y)), list(both("s", "t")), [p.x for p in both(Point(3), Point(4))]
    )


main()
