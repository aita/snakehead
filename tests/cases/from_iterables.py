"""list(), tuple() and set() of any iterable: a range, an iterator any expression gives, a str,
a fixed tuple (evaluated once), a generator expression."""

from collections.abc import Iterator


class Bag:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def items(self) -> Iterator[int]:
        for x in self.xs:
            yield x

    def me(self) -> "Bag":
        return self


def pair() -> tuple[int, int]:
    print("pair")
    return (3, 4)


def gen(n: int) -> Iterator[str]:
    print("start")
    for i in range(n):
        yield str(i)
    print("end")


class Color:
    pass


def main() -> None:
    print(list(range(3)), list(range(2, 9, 3)), list(range(3, 0, -1)), list(range(0)))
    print(
        tuple(range(3)),
        sorted(set(range(3))),
        sum(range(5)),
        max(range(1, 7)),
        sorted(range(3, 0, -1)),
    )
    b = Bag([1, 2, 2])
    print(list(b.me().items()), tuple(b.me().items()), sorted(set(b.me().items())))
    print(list(gen(2)), tuple(gen(2)), sorted(set(gen(3))))
    print(
        list((1, 2)),
        list(pair()),
        tuple((1, 2)),
        tuple(pair()),
        sorted(set((1, 1, 2))),
        sorted(set(pair())),
    )
    t = (5, 6, 7)
    print(list(t), sorted(set(t)))
    print(list("abc"), tuple("añ"), sorted(set("hello")))
    print(
        tuple(x * x for x in range(3)),
        tuple(map(str, [1, 2])),
        tuple(reversed([1, 2])),
        tuple(zip([1], ["a"])),
    )
    print(list(enumerate(["a"])), tuple(enumerate("ab")))
    print([list(range(i)) for i in range(3)])
    n = 4
    xs = list(range(n))
    n = 7
    xs.append(n)
    print(xs, list(range(-1, n, 4)), " ".join(list("ab")))


main()
