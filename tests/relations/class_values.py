"""Class attributes, stored through the class or an object between the test and the index
(docs/design/relations.md, section 3): every index here keeps its check."""


class C:
    n = 0
    xs = [1, 2, 3]

    @classmethod
    def far(cls) -> None:
        C.n = 9

    @staticmethod
    def drop() -> None:
        C.xs = [1]


class D:
    k = 0

    def set(self) -> None:
        self.k = 9


def a(xs: list[int]) -> int:
    if 0 <= C.n < len(xs):
        C.far()
        return xs[C.n]
    return -1


def b(i: int) -> int:
    if 0 <= i < len(C.xs):
        C.drop()
        return C.xs[i]
    return -1


def c(d: D, xs: list[int]) -> int:
    if 0 <= d.k < len(xs):
        d.set()
        return xs[d.k]
    return -1


def main() -> None:
    try:
        print(a([1, 2]))
    except IndexError:
        print("IndexError")
    try:
        print(b(2))
    except IndexError:
        print("IndexError")
    try:
        print(c(D(), [1]))
    except IndexError:
        print("IndexError")


if __name__ == "__main__":
    main()
