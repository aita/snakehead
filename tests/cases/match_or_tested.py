"""An alternative of a | pattern, the last one too, that takes a part out and tests another, on a
subject of more classes than the alternatives take."""
from dataclasses import dataclass


@dataclass
class Neg:
    of: int


@dataclass
class Test:
    kind: str
    of: int


@dataclass
class Leaf:
    n: int


Node = Neg | Test | Leaf


@dataclass
class Holder:
    e: Node


def last(h: Holder) -> int:
    match h.e:
        case Neg(a) | Test("none", a):
            return a
        case Test(_, a):
            return -a
        case _:
            return 0


def first(e: Node) -> int:
    match e:
        case Test("none", a) | Neg(a):
            return a
        case Leaf(n) | Test("leaf", n):
            return n * 100
        case _:
            return 0


def three(e: Node | None) -> int:
    match e:
        case Neg(a) | Leaf(a) | Test("x" | "y", a) if a > 1:
            return a
        case None:
            return -1
        case _:
            return 0


nodes: list[Node] = [Neg(1), Test("none", 2), Test("leaf", 3), Leaf(4), Test("y", 5), Test("z", 6)]
print([last(Holder(e)) for e in nodes])
print([first(e) for e in nodes])
print([three(e) for e in nodes], three(None))
