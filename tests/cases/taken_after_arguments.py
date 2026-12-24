# A builtin that takes all of an iterator's elements takes them when it runs: after its other
# arguments are evaluated.
from collections.abc import Iterator


def tr(n: int, x: int) -> int:
    print("tr", n, end="; ")
    return x


class Bag:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def __iter__(self) -> Iterator[int]:
        for x in self.items:
            print("yield", x, end="; ")
            yield x


def gen(n: int) -> Iterator[int]:
    for i in range(n):
        print("gen", i, end="; ")
        yield i


def bad() -> int:
    raise ValueError("no default")


def down(x: int) -> int:
    return -x


def bags(n: int) -> Bag:
    print("bag", n, end="; ")
    return Bag([n, n + 1])


def main() -> None:
    b = Bag([1, 2])
    print(max(b, default=tr(1, 9)), min(b, default=tr(2, 9)))
    print(max(gen(2), default=tr(3, 9)), min(gen(0), default=tr(4, 9)))
    print(max((x + 1 for x in b), default=tr(5, 9)))
    print(max(gen(2), key=down, default=tr(6, 9)))
    print(max(b, default=tr(7, 9), key=lambda x: -x))
    print(sum(b, tr(8, 1)), sum(gen(2), start=tr(9, 1)))
    print(list(enumerate(b, tr(10, 1))), list(enumerate(gen(1), tr(11, 1))))
    print(sorted(b, reverse=bool(tr(13, 1))), sorted(gen(tr(12, 3)), reverse=bool(tr(14, 1))))
    print(sorted(gen(3), key=down, reverse=bool(tr(14, 0))))
    print(max(map(lambda x: tr(20, x), [1, 2]), default=tr(15, 9)))
    print(max(iter(b), default=tr(18, 1)))
    print(max(bags(tr(21, 4)), default=tr(22, 1)), sum(x * y for x in bags(1) for y in bags(5)), sum((x * y for x in bags(1) for y in bags(5)), tr(23, 1)))
    try:
        print(max(bags(3), default=bad()))
    except ValueError as e:
        print(e)
    print([sum(gen(n), tr(n, n)) for n in range(3)])


main()
