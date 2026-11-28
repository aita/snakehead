"""vars() order (decisions 1 and 2) where set bits come from more than one cause: a class
whose construction a subclass may skip (the order root) above a class with late fields, below
which a write through a Protocol sets a field after the object was made; and a slots=True
dataclass above a skipping class (decision 3), whose fields read and compare through their bits
(it has no vars())."""

from dataclasses import dataclass
from typing import Protocol


class HasTag(Protocol):
    tag: str


class Root:
    def __init__(self) -> None:
        self.tag = "r"
        self.ping()

    def ping(self) -> None:
        pass


class Mid(Root):
    def __init__(self, go: bool) -> None:
        self.mid = 1
        if go:
            super().__init__()


class Leaf(Mid):
    def __init__(self, go: bool) -> None:
        super().__init__(go)
        self.late = 2

    def ping(self) -> None:
        self.late = 20


def retag(h: HasTag, t: str) -> None:
    h.tag = t


def names(o: Root) -> list[str]:
    out: list[str] = []
    for k, v in vars(o).items():
        out.append(k)
    return out


@dataclass(slots=True)
class Slot:
    a: int
    b: int


class Skips(Slot):
    def __init__(self, go: bool) -> None:
        if go:
            super().__init__(1, 2)


def main() -> None:
    a = Leaf(True)
    b = Leaf(False)
    print(names(a), names(b), names(Root()))
    retag(b, "p")
    print(names(b), b.tag)
    retag(a, "q")
    print(names(a), a.tag)
    s: Slot = Skips(True)
    t: Slot = Skips(False)
    print(repr(s), s == Skips(True), hasattr(t, "a"))
    t.b = 2
    t.a = 1
    print(repr(t), s == t)


if __name__ == "__main__":
    main()
