"""== and != call the right operand's method first where its class is a proper subclass of the
left one's (CPython's reflected operand): b.__eq__(a) for a == b, b.__ne__(a) for a != b,
whatever the static types say, in a hierarchy whose __eq__ or __ne__ a subclass overrides, and
with the operands swapped where the subclass only inherits it (an __eq__ that is not symmetric
shows it). The
containers compare with the stored element on the left (a list's in, index(), count(), remove(),
a dict's and a set's lookups, a list's ==), the same rule applied there, as is a dataclass's
generated __eq__ on a field and a TypedDict's ==.
"""
from dataclasses import dataclass
from typing import Any, TypedDict


class Base:
    def __init__(self, v: int) -> None:
        self.v = v

    def __hash__(self) -> int:
        return 0

    def __eq__(self, other: Any) -> bool:
        print("  Base.__eq__", self.v)
        return isinstance(other, Base) and self.v == other.v


class Sub(Base):
    def __eq__(self, other: Any) -> bool:
        print("  Sub.__eq__", self.v)
        return False

    def __hash__(self) -> int:
        return 0


class Ne(Base):
    def __ne__(self, other: Any) -> bool:
        print("  Ne.__ne__", self.v)
        return False


class Deep(Sub):
    pass


class Left:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: Any) -> bool:
        print("  Left.__eq__ of", self.v)
        return isinstance(other, Left) and self.v < other.v


class Right(Left):
    pass


@dataclass
class Holder:
    b: Base


class Entry(TypedDict):
    b: Base


def same(x: Base, y: Base) -> bool:
    return x == y


def differ(x: Base, y: Base) -> bool:
    return x != y


def main() -> None:
    b1: Base = Base(1)
    b2: Base = Base(2)
    s: Base = Sub(3)
    n: Base = Ne(4)
    d: Base = Deep(5)
    print("b1 == s")
    print(b1 == s)
    print("s == b1")
    print(s == b1)
    print("b1 != s")
    print(b1 != s)
    print("b1 != n")
    print(b1 != n)
    print("n != b1")
    print(n != b1)
    print("b1 == b2")
    print(b1 == b2)
    print("s == d")
    print(s == d)
    print("d == s")
    print(d == s)
    print("same")
    print(same(b1, s), same(b2, b1))
    print("differ")
    print(differ(b1, n), differ(b1, b2))
    print("b1 == Sub(6)")
    print(b1 == Sub(6))
    print("in a list")
    print(s in [b1], b1 in [s], b2 in [b1])
    xs = [b1, b2]
    print("index, count")
    print(xs.index(Base(2)), xs.count(s))
    print("in a set")
    print(s in {b1}, b1 in {s})
    print("in a dict")
    print(s in {b1: 1}, {b1: 1}.get(s))
    print("list ==")
    print([b1] == [s], [s] == [b1])
    print("dataclass field")
    print(Holder(b1) == Holder(s))
    print("TypedDict field")
    e1: Entry = {"b": b1}
    e2: Entry = {"b": s}
    print(e1 == e2)
    print("inherited, not symmetric")
    lo = Left(1)
    hi: Left = Right(2)
    print(lo == hi, hi == lo, lo != hi, hi == Right(3))
    print(hi in [lo], lo in [hi], [lo].count(hi))


main()
