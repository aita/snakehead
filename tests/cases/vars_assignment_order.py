"""vars() of an object some of whose fields may not be set lists the fields set on it in the
order they were first assigned on that object, as CPython's __dict__ holds them (the
decision 1 and 2): the object records that order. A class with a late
field (one assigned after a super().__init__() that lets self be seen) whose override,
called by the base's __init__, sets it before the base's own later fields; a class whose
construction may skip a base's __init__, with base fields set by setattr() and plain writes after
the object was made, in an order no construction gives; super().__init__() at two places around
different writes; a subclass that assigns a base's field before super().__init__(); and objects
whose construction always sets every field (unchanged)."""


class Base:
    def __init__(self) -> None:
        self.first = 1
        self.hook()

    def hook(self) -> None:
        pass


class Child(Base):
    def __init__(self) -> None:
        super().__init__()
        self.late = 2
        self.after = 3

    def hook(self) -> None:
        self.after = 30
        names: list[str] = []
        for k, v in vars(self).items():
            names.append(k)
        print("in hook", names)


class Point:
    def __init__(self, x: int) -> None:
        self.x = x
        self.label = "p"
        self.y = 0


class Lazy(Point):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(1)


class Twice(Point):
    def __init__(self, k: int) -> None:
        self.k = k
        if k == 0:
            self.y = 0
            super().__init__(5)
        else:
            super().__init__(6)
            self.y = 1


class Early(Point):
    def __init__(self) -> None:
        self.y = 9
        self.mine = True
        super().__init__(2)


class Root:
    def __init__(self) -> None:
        self.r = 0


class Mid(Root):
    def __init__(self) -> None:
        self.m = 1
        super().__init__()


class Leaf(Mid):
    def __init__(self, go: bool) -> None:
        if go:
            super().__init__()
        self.leaf = 2


def names(o: Base | Point | Root) -> list[str]:
    out: list[str] = []
    if isinstance(o, Base):
        for k, v in vars(o).items():
            out.append(k)
    elif isinstance(o, Point):
        for k, v in vars(o).items():
            out.append(k)
    else:
        for k, v in vars(o).items():
            out.append(k)
    return out


def show(name: str, o: Base | Point | Root) -> None:
    print(name, names(o))


def main() -> None:
    show("Child", Child())
    show("Lazy", Lazy(True))
    b = Lazy(False)
    show("Lazy", b)
    setattr(b, "y", 7)
    b.label = "late"
    show("Lazy", b)
    setattr(b, ["x"][0], 3)
    show("Lazy", b)
    b.y = 8
    show("Lazy", b)
    show("Twice", Twice(0))
    show("Twice", Twice(1))
    show("Early", Early())
    show("Point", Point(4))
    show("Leaf", Leaf(True))
    show("Leaf", Leaf(False))
    show("Mid", Mid())


if __name__ == "__main__":
    main()
