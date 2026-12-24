"""__slots__ in a class body: a tuple, a list or one name, checked as CPython checks it."""
from abc import ABC, abstractmethod
from dataclasses import dataclass


class P:
    __slots__ = ("x", "y")

    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def __repr__(self) -> str:
        return f"P({self.x}, {self.y})"


class Q(P):
    __slots__ = ["z", "__secret"]

    def __init__(self) -> None:
        super().__init__(1, 2)
        self.z = 3
        self.__secret = "s"

    def tell(self) -> str:
        return self.__secret


class Free(P):
    """No __slots__: any attribute."""

    def __init__(self) -> None:
        super().__init__(5, 6)
        self.more = "more"


class One:
    __slots__ = "only"

    def __init__(self) -> None:
        self.only = [1]


class Empty:
    __slots__: tuple[str, ...] = ()

    LIMIT = 3

    def f(self) -> int:
        return self.LIMIT


class Shape(ABC):
    __slots__ = ()

    @abstractmethod
    def area(self) -> int: ...


class Square(Shape):
    __slots__ = ("side",)

    def __init__(self, side: int) -> None:
        self.side = side

    def area(self) -> int:
        return self.side ** 2


class Node[T]:
    __slots__ = ("value", "next")

    def __init__(self, value: T, next: "Node[T] | None" = None) -> None:
        self.value = value
        self.next = next


@dataclass
class D:
    __slots__ = ("a", "b")
    a: int
    b: str


class Err(Exception):
    __slots__ = ("code",)

    def __init__(self, code: int) -> None:
        super().__init__(f"code {code}")
        self.code = code
        self.extra = code + 1


def main() -> None:
    p = P(1, 2)
    p.x += 4
    print(p, Q().z, Q().tell(), Free().more, One().only, Empty().f(), Square(4).area())
    n = Node(1, Node(2))
    print(n.value, n.next.value if n.next is not None else None)
    print(D(1, "b"), D(1, "b") == D(1, "b"))
    try:
        raise Err(4)
    except Err as e:
        print(e, e.code, e.extra)


main()
