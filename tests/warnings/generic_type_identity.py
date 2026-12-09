"""type() of objects of a generic class compared (SPEC.md 8.1): each
instance (Box[int], Box[str]) is a class of its own when compiled, so `type(a) is type(b)` may
be False where CPython says True; a plain class is not warned of."""


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x


class Num[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = x * 2


class Plain:
    pass


def main() -> None:
    a = Box(1)
    b = Box("s")
    print(type(a) is type(b), type(a) == type(b))
    c = Num(1)
    d = Num(1.5)
    print(type(c) is not type(d), type(c) != type(d))
    print(type(Plain()) is type(Plain()))


if __name__ == "__main__":
    main()
