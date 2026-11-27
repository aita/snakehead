"""A class pattern on a field that may not be set (item 6): CPython finds
no match where the object has not set it and goes on to the next case, and so does the compiled
match (the pattern tests the field's set bit first).

The cases after such a pattern must not take the class test as failed when the pattern did not
match: `case Say(n=m)` has an irrefutable sub-pattern, so without the bit it would cover every
Say, and a later case would read the subject as what is left (an int, None). Each function here
gives a wrong answer, or reads a field not set, if the narrowing after the pattern is not sound:

- first(): the subject is `Say | int`; a Say without n must reach `case _`, not `case int()`;
- last(): the subject is `Say | None`; `case Say(n=m)` covers what `case None` leaves, but must
  not become the match's `else`, since a Say without n matches no case;
- again(): `case Say():` after `case Say(n=m)` still matches a Say without n;
- a guard and a later class pattern on the same subject;
- a late field (assigned after super().__init__(), whose __init__ lets self be seen) read
  by a pattern while the base's __init__ runs, and once the object is made;
- an Any subject (the object is held in a hidden local for the test)."""
from typing import Any


class Say:
    def __init__(self, n: int) -> None:
        self.n = n


class Quiet(Say):
    def __init__(self, k: int) -> None:
        self.k = k
        if k > 0:
            super().__init__(k * 10)


def first(v: Say | int) -> str:
    match v:
        case Say(n=m):
            return "say " + str(m)
        case int():
            return "int"
        case _:
            return "a Say without n"


def last(v: Say | None) -> str:
    match v:
        case None:
            return "none"
        case Say(n=m):
            return "say " + str(m)
    return "no case matched"


def again(v: Say) -> str:
    match v:
        case Say(n=0):
            return "zero"
        case Say(n=m):
            return "say " + str(m)
        case Say():
            return "a Say all the same"


def of_any(v: Any) -> str:
    match v:
        case Say(n=m):
            return "say " + str(m)
        case _:
            return "other"


class Base:
    def __init__(self) -> None:
        self.n = 5


class Child(Base):
    def __init__(self, k: int) -> None:
        self.extra = 2
        if k == 1:
            super().__init__()


class Shown:
    def __init__(self) -> None:
        self.ready = True
        self.show()

    def show(self) -> None:
        print("shown")


class Later(Shown):
    def __init__(self) -> None:
        super().__init__()
        self.late = 3

    def show(self) -> None:
        match self:
            case Later(late=v):
                print("late is", v)
            case Later(ready=True):
                print("ready, late not set yet")
            case _:
                print("neither")


def main() -> None:
    vs: list[Say | int] = [Say(1), Quiet(2), Quiet(0), 7]
    for v in vs:
        print(first(v))
    ws: list[Say | None] = [Say(0), Quiet(3), Quiet(0), None]
    for w in ws:
        print(last(w))
    for x in [Say(0), Say(5), Quiet(1), Quiet(0)]:
        print(again(x))
    match Quiet(0):
        case Say(n=m) if m > 0:
            print("guarded")
        case Quiet(k=k):
            print("quiet", k)
    for k in [0, 1]:
        d: Base = Child(k)
        match d:
            case Base(n=0):
                print("zero")
            case Base(n=5):
                print("five")
            case _:
                print("other")
    o = Later()
    o.show()
    anys: list[Any] = [Say(1), Quiet(0), 3]
    for y in anys:
        print(of_any(y))


if __name__ == "__main__":
    main()
