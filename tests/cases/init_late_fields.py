"""Fields that may be read before they are set (follow-up): a subclass's field assigned
after super().__init__(), where the base's __init__ lets `self` be seen, or after a `return`.
Each has a bit that a write sets and a read checks (AttributeError where it is not set yet; the
stops are in tests/expect/init). Here every read finds its field set, as CPython does:

- an override, called from the base's __init__, that reads only fields set before
  super().__init__() and writes a late one (which the later assignment then overwrites);
- an object stored by the base's __init__, whose __init__ then raised: the fields set before
  the raise, a late one set afterwards by a method, by an augmented assignment and by setattr();
- a field assigned after a `return` on another path, read where it was set;
- three levels, each with a late field."""


class Refused(Exception):
    pass


class Base:
    def __init__(self, seen: list["Base"], fail: bool) -> None:
        self.name = "base"
        seen.append(self)
        self.describe()
        if fail:
            raise Refused()

    def describe(self) -> None:
        print("describe", self.name)


class Child(Base):
    def __init__(self, seen: list[Base], fail: bool) -> None:
        self.early = 1
        super().__init__(seen, fail)
        self.late = 10
        self.items: list[int] = [self.late]

    def describe(self) -> None:
        print("child describe", self.name, self.early)
        self.late = 5   # set early here; __init__ sets it again after super().__init__()

    def grow(self, k: int) -> None:
        self.late = k
        self.items = [k]


class Shortened(Base):
    def __init__(self, seen: list[Base], short: bool) -> None:
        super().__init__(seen, False)
        if short:
            return
        self.extra = 3

    def describe(self) -> None:
        print("shortened describe", self.name)


class Grand(Child):
    def __init__(self, seen: list[Base]) -> None:
        super().__init__(seen, False)
        self.depth = 3

    def describe(self) -> None:
        print("grand describe", self.early)


def main() -> None:
    seen: list[Base] = []
    c = Child(seen, False)
    print(c.late, c.items, c.early)
    c.late += 1
    print(c.late)
    try:
        Child(seen, True)
    except Refused:
        print("refused")
    p = seen[1]
    print(p.name)
    if isinstance(p, Child):
        print(p.early, p.late)   # set by describe() before the raise
        p.grow(7)
        print(p.late, p.items)
        p.late += 1
        print(p.late)
    try:
        Child(seen, True)
    except Refused:
        print("refused again")
    q = seen[2]
    if isinstance(q, Child):
        setattr(q, "items", [4, 2])
        print(q.items)
    o = Shortened(seen, False)
    print(o.extra)
    s = Shortened(seen, True)
    s.extra = 9
    print(s.extra)
    g = Grand(seen)
    print(g.early, g.late, g.depth, len(seen))


if __name__ == "__main__":
    main()
