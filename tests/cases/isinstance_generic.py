"""isinstance() with a generic class: any instance of it (Box[int], Box[str]) is one, alone, in a
tuple of classes, of a value that may be None, and as a member of a union, which it narrows."""

from dataclasses import dataclass


class A:
    def name(self) -> str:
        return "A"


class Box[T](A):
    def __init__(self, v: T) -> None:
        self.v = v

    def name(self) -> str:
        return "Box"


class Num[T: (int, float)](A):
    def __init__(self, v: T) -> None:
        self.v: T = v

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Num) and bool(self.v == other.v)


class Other(A):
    pass


class Pair[K, V]:
    def __init__(self, k: K, v: V) -> None:
        self.k = k
        self.v = v


def kind(a: A) -> str:
    if isinstance(a, Box):
        return "box " + a.name()
    if isinstance(a, (Num, Other)):
        return "num or other"
    return "plain"


def opt(b: Box[int] | None) -> int:
    if isinstance(b, Box):
        return b.v
    return -1


def member(x: Box[int] | str) -> str:
    if isinstance(x, Box):
        return f"box of {x.v + 1}"
    return x.upper()


def either(x: Pair[int, str] | Pair[str, int] | None) -> str:
    if isinstance(x, Pair):
        return "pair"
    return "none"


def three(x: Pair[int, str] | Pair[str, int] | int) -> str:
    if isinstance(x, int):
        return str(x + 1)
    if isinstance(x, Pair):
        return "pair"
    return "never"


def not_box(a: A | None) -> bool:
    return not isinstance(a, Box)


@dataclass
class Leaf[T]:
    v: T


@dataclass
class Node[T]:
    left: "Leaf[T] | Node[T]"
    right: "Leaf[T] | Node[T]"


def total(t: Leaf[int] | Node[int]) -> int:
    if isinstance(t, Leaf):
        return t.v
    return total(t.left) + total(t.right)


def main() -> None:
    things: list[A] = [A(), Box(1), Box("s"), Num(1), Num(2.5), Other()]
    print([kind(a) for a in things], [isinstance(a, Num) for a in things])
    print(opt(None), opt(Box(4)), member(Box(5)), member("s"))
    print(
        either(Pair(1, "a")),
        either(Pair("a", 1)),
        either(None),
        three(3),
        three(Pair("a", 1)),
    )
    print(not_box(None), not_box(Box(2.5)), not_box(Other()))
    b = Box(1)
    print(isinstance(b, Box), isinstance(b, A), Num(1) == Num(1), Num(1.5) == Num(2.5))
    l1: Leaf[int] | Node[int] = Leaf(1)
    l2: Leaf[int] | Node[int] = Leaf(2)
    n: Leaf[int] | Node[int] = Node(l1, l2)
    print(
        total(n), total(l1), total(Node(n, n)), isinstance(n, Leaf), isinstance(n, Node)
    )


main()
