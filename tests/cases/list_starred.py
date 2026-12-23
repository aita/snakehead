"""[a, *xs, b]: what a star gives is copied where it is written."""

from collections.abc import Iterator
from dataclasses import dataclass


@dataclass
class A:
    x: int


@dataclass
class B:
    y: str


def grow(xs: list[int]) -> int:
    xs.append(99)
    return len(xs)


def count(n: int) -> Iterator[int]:
    for i in range(n):
        print("give", i)
        yield i


def chain(n: int) -> list[int]:
    return [] if n == 0 else [*chain(n - 1), n]


@dataclass
class C(A):
    z: int = 0


def side(xs: list[int], n: int) -> list[int]:
    print("side", n)
    xs.append(n)
    return xs


def parts() -> None:
    xs = [1]
    print([[y for y in xs], *[side(xs, 2)], [y + 1 for y in xs], *([z] for z in xs)])
    print(
        [*side(xs, 3), *side(xs, 4), len(xs), *xs],
        [len([*xs, 1]), *[1, *[2, *[3, *xs]]]],
    )
    cs = [C(5)]
    items: list[A] = [A(1), *cs]
    print(items, [A(3), *cs], [*cs, A(4)])


def many(xs: list[int]) -> int:
    return len(
        [
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            *xs,
            1,
        ]
    )


def main() -> None:
    parts()
    print(many([1, 2]))
    xs = [1, 2]
    print([0, *xs, 3], [*xs], [*xs, *xs, 7, 8, *xs], [*xs, grow(xs)], [grow(xs), *xs])
    ys = [*xs]
    ys.append(5)
    print(xs, ys, [*range(3), 10], [*(4, 5)], [*"ab", "c"], [*{"k": 1, "l": 2}])
    print([*count(2), 7, *count(1)], chain(5), [*(x + 1 for x in xs), 0])
    items: list[A | B] = [A(1), *[B("b")], *[A(2)]]
    some: list[int | None] = [None, *xs]
    print(items, some, [[1], *[[2, 3]]], sum([1, *xs]))
    for v in [*xs, 1000]:
        print(v, end=" ")
    print()


if __name__ == "__main__":
    main()
