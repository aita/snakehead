"""super().__init__ under an `if`, in a loop, or not at all (item 6), with every class made
in two phases: the base's fields are default-initialised, the override of a method the
base's __init__ calls runs when it does, a base field the subclass sets itself is set, and
reading a field the base's __init__ would have set, before it is set, is CPython's
AttributeError. The last line reads such a field."""


class Base:
    def __init__(self, n: int) -> None:
        self.n = n
        self.label = ""
        self.label = self.describe()

    def describe(self) -> str:
        return "base " + str(self.n)


class Maybe(Base):
    def __init__(self, n: int, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(n)

    def describe(self) -> str:
        return "maybe " + str(self.n) + " " + str(self.ready)


class Retry(Base):
    def __init__(self, tries: int) -> None:
        self.tries = tries
        for i in range(tries):
            super().__init__(i * 10)

    def describe(self) -> str:
        return "retry " + str(self.n)


class Bare(Base):
    def __init__(self) -> None:
        self.n = 7


class Never(Base):
    def __init__(self) -> None:
        self.extra = 1


def show(b: Base) -> str:
    return b.label + " / " + str(b.n)


def main() -> None:
    m = Maybe(3, True)
    print(show(m), m.ready)
    print(Maybe(4, False).ready)
    r = Retry(3)
    print(show(r), r.tries)
    print(show(Base(5)))
    b = Bare()
    print(b.n)
    b.label = "set later"
    print(show(b))
    nv = Never()
    print(nv.extra)
    print(nv.n)


if __name__ == "__main__":
    main()
