# expect: TypeError: Text.__init__() argument 2 must be Cat | None, not Animal
# expect-line: 15
"""cls(...) of a base's class method makes a subclass whose __init__ takes another type: the
argument is tested before the object is made, where CPython runs the __init__ (SPEC.md 8.1 item
31)."""


class Animal:
    pass


class Base:
    @classmethod
    def of(cls, n: int | str, a: Animal | None) -> "Base":
        return cls(n, a)

    def __init__(self, n: int | str, a: Animal | None) -> None:
        self.a = a


class Cat(Animal):
    pass


class Text(Base):
    def __init__(self, n: str, a: Cat | None) -> None:
        print("made")
        super().__init__(n, a)


def main() -> None:
    kind: Base = Text("a", None)
    kind.of("b", Cat())
    kind.of("b", None)
    try:
        kind.of(1, None)
    except TypeError as e:
        print(e)
    kind.of("c", Animal())


if __name__ == "__main__":
    main()
