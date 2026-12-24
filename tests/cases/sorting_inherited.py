# SPDX-License-Identifier: MIT
# sorted(), list.sort(), min() and max() of objects whose __lt__ is a base class's.
class Base:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "Base") -> bool:
        return self.n < other.n


class A(Base):
    pass


class B(A):
    def __init__(self, n: int, name: str) -> None:
        super().__init__(n)
        self.name = name


def main() -> None:
    xs = [A(3), A(1), A(2)]
    print([x.n for x in sorted(xs)], min(xs).n, max(A(1), A(5)).n)
    xs.sort(reverse=True)
    print([x.n for x in xs])
    print([x.name for x in sorted([B(2, "two"), B(1, "one"), B(2, "again")])])
    mixed: list[Base] = [B(4, "four"), A(2), Base(3)]
    print([x.n for x in sorted(mixed)])


main()
