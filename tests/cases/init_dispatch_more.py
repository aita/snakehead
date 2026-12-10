"""More ways a base class's __init__ reaches a method a subclass overrides, beside
init_dispatch.py: a lambda capturing self, the implicit repr() / str() / f-string of self where
the subclass overrides __repr__, a generic class (PEP 695) whose __init__ runs its base's
__init__ that calls a method the generic class overrides, and a three-level chain whose middle
class overrides the method and has no __init__ of its own, built from a leaf that has one; and a
base's __init__ that reaches a subclass's __eq__ override through `self == self`."""
from collections.abc import Callable


class Lam:
    def __init__(self, n: int) -> None:
        self.n = n
        self.out = 0
        f: Callable[[int], int] = lambda k: self.step() * k
        self.out = f(n)

    def step(self) -> int:
        return 1


class BigLam(Lam):
    def step(self) -> int:
        return 100


class Shown:
    def __init__(self) -> None:
        self.r = ""
        self.f = ""
        self.s = ""
        self.r = repr(self)
        self.f = f"{self!r}|{self}"
        self.s = str(self)

    def __repr__(self) -> str:
        return "Shown()"


class Shown2(Shown):
    def __repr__(self) -> str:
        return "Shown2()"


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item
        self.text = ""
        self.text = self.show()

    def show(self) -> str:
        return "box"


class Labelled:
    def __init__(self) -> None:
        self.label = ""
        self.label = self.show()

    def show(self) -> str:
        return "labelled"


class GBox[T](Labelled):
    def __init__(self, item: T) -> None:
        self.items = [item, item]
        super().__init__()

    def show(self) -> str:
        return "gbox of " + str(len(self.items))


class Root:
    def __init__(self) -> None:
        self.tag = ""
        self.tag = self.kind()

    def kind(self) -> str:
        return "root"


class Mid(Root):
    def kind(self) -> str:
        return "mid"


class Tip(Mid):
    def __init__(self, k: str) -> None:
        self.k = k
        super().__init__()


class EqA:
    def __init__(self) -> None:
        self.same = False
        self.same = self == self

    def __eq__(self, other: object) -> bool:
        return isinstance(other, EqA)


class EqB(EqA):
    def __eq__(self, other: object) -> bool:
        return False


def main() -> None:
    print(BigLam(2).out, Lam(2).out)
    print(Shown().r, Shown().f, Shown().s)
    print(Shown2().r, Shown2().f, Shown2().s)
    print(Box("s").text, Box[int](3).text, GBox(4).label, GBox[str]("x").label, Labelled().label)
    t = Tip("t")
    print(t.tag, t.k, Mid().tag, Root().tag)
    print(EqA().same, EqB().same)


if __name__ == "__main__":
    main()
