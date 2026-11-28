"""A dataclass above a class whose __init__ may skip the dataclass's (item 6, the
decision 3: it used to be rejected). The dataclass's fields may then be
unset on a subclass's object: its generated __init__ sets their bits, and its generated
__repr__ and __eq__ read them through the bits, so an object whose fields are set compares
and prints as CPython's does (ordering and hashing are not supported yet on a dataclass with
subclasses), and one whose field is not set faults with
CPython's AttributeError (tests/expect/init/dataclass_*_unset.py for each method). vars() lists
the fields set, in the order they were set."""

from dataclasses import dataclass


@dataclass
class Pair:
    x: int
    y: str


class Maybe(Pair):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(1, "a")


def names(p: Pair) -> list[str]:
    out: list[str] = []
    for k, v in vars(p).items():
        out.append(k)
    return out


def main() -> None:
    p = Pair(3, "c")
    print(p, p == Pair(3, "c"), names(p))
    a: Pair = Maybe(True)
    b: Pair = Maybe(True)
    print(a, a == b, names(a))
    c: Pair = Maybe(False)
    print(hasattr(c, "x"), hasattr(c, "y"), names(c))
    c.y = "b"
    c.x = 1
    print(c, c == a, names(c))
    d: Pair = Maybe(False)
    d.y = "z"
    print(names(d))
    print(repr(d))


if __name__ == "__main__":
    main()
