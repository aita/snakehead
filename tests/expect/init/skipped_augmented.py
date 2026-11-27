# expect: AttributeError: 'Child' object has no attribute 'n'
# expect-line: 20
# expect-cpython: AttributeError
"""item 6: an augmented assignment of a base field that the subclass's __init__ never had
the base's __init__ set (it is called on no path): it reads the field first, CPython's
AttributeError. Before it, the field once set reads, and hasattr() of it not set is False."""


class Base:
    def __init__(self) -> None:
        self.n = 5


class Child(Base):
    def __init__(self, k: int) -> None:
        self.extra = 2
        if k == 1:
            self.n = 8
        if k == 2:
            self.n += 1


def main() -> None:
    c = Child(1)
    c.n += 1
    print(c.n)
    z = Child(0)
    print(hasattr(z, "n"))
    Child(2)


if __name__ == "__main__":
    main()
