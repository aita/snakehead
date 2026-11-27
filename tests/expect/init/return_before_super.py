# expect: AttributeError: 'Child' object has no attribute 'n'
# expect-line: 25
# expect-cpython: AttributeError
"""item 6: a `return` before the one top-level super().__init__() skips the base's __init__
on that path, so Base's fields may not be set: reading one is CPython's AttributeError."""


class Base:
    def __init__(self) -> None:
        self.n = 5


class Child(Base):
    def __init__(self, skip: bool) -> None:
        self.extra = 2
        if skip:
            return
        super().__init__()


def main() -> None:
    print(Child(False).n)
    c = Child(True)
    print(c.extra)
    print(c.n)


if __name__ == "__main__":
    main()
