"""A class whose field may not be set, bound to a Protocol (item 6), as
CPython allows: stored as the Protocol (an erased value), passed to a function's Protocol
parameter (a template of the class), and a Protocol value passed on as another Protocol. A read
through the Protocol tests the field's set bit (its AttributeError stops are in
tests/expect/init/protocol_unset_*.py); a write through it sets the bit. A class that always sets
its fields, bound to the same Protocols, reads as before. A late field seen through a
Protocol is read the same way."""
from typing import Protocol


class Named(Protocol):
    name: str


class Labelled(Protocol):
    name: str
    size: int


class Base:
    def __init__(self, name: str) -> None:
        self.name = name
        self.size = 3


class Lazy(Base):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__("lazy")


class Plain:
    def __init__(self) -> None:
        self.name = "plain"
        self.size = 1


class Shown:
    def __init__(self) -> None:
        self.size = 0
        self.show()

    def show(self) -> None:
        pass


class Later(Shown):
    def __init__(self) -> None:
        super().__init__()
        self.name = "later"

    def show(self) -> None:
        print("shown, name set:", hasattr(self, "name"))


def show(n: Named) -> str:
    return n.name


def rename(n: Named, to: str) -> None:
    n.name = to


def both(x: Labelled) -> str:
    return x.name + " " + str(x.size)


def keep(x: Labelled) -> Named:
    return x


def main() -> None:
    print(show(Lazy(True)), show(Plain()), show(Later()))
    a: Named = Lazy(True)
    print(a.name)
    p: Named = Plain()
    print(p.name)
    late = Lazy(False)
    rename(late, "set later")
    print(late.name, show(late))
    held: list[Labelled] = [Lazy(True), Plain(), Later()]
    for h in held:
        print(both(h), keep(h).name, show(h))
    b: Named = Lazy(False)
    b.name = "via the protocol"
    print(b.name, hasattr(late, "size"))


if __name__ == "__main__":
    main()
