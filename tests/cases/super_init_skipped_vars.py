"""vars() of an object of a class whose construction may skip a base's __init__ (item 6,
decision 4), as CPython: the fields set on that object, from its set bits, in the order
its construction sets them (a field set only later, by setattr() or a plain write, takes its
place in that order: here it is where CPython appends it, COMPILER.md says when it is not). Also a base field the subclass sets under an `if` with no super().__init__() at all,
a subclass of the skipping class, and a properly built base object."""


class Base:
    def __init__(self, n: int) -> None:
        self.n = n
        self.label = "b"


class Lazy(Base):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(4)


class Patch(Base):
    def __init__(self, k: int) -> None:
        self.k = k
        if k == 1:
            self.n = 8


class Top(Lazy):
    def __init__(self) -> None:
        super().__init__(False)
        self.top = True


def show(o: Base) -> None:
    names: list[str] = []
    for k, v in vars(o).items():
        names.append(k)
    print(type(o).__name__, names)


def main() -> None:
    a = Lazy(True)
    b = Lazy(False)
    show(a)
    show(b)
    setattr(b, "n", 9)
    show(b)
    c = Lazy(False)
    c.label = "direct"
    show(c)
    show(Patch(1))
    show(Patch(0))
    show(Top())
    show(Base(2))


if __name__ == "__main__":
    main()
