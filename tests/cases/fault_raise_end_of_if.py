# A raise as the last statement of an if block, followed by a return in the same method: the
# fault is reported at the raise's line, not at the next statement's (item 1).


class Box:
    def __init__(self, a: int) -> None:
        self.a = a

    def get(self, limit: int) -> int:
        if self.a > limit:
            raise ValueError("too big")
        return self.a


class Pair[T]:
    def __init__(self, a: T, n: int) -> None:
        self.a = a
        self.n = n

    def first(self, limit: int) -> T:
        if self.n > limit:
            raise IndexError("too far")
        return self.a


def main() -> None:
    b = Box(5)
    print(b.get(10))
    p = Pair("x", 3)
    print(p.first(5))
    print(b.get(5))
    print(p.first(1))


if __name__ == "__main__":
    main()
