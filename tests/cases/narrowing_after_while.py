# SPDX-License-Identifier: MIT
# A loop that no `break` leaves ends where its test is false: what that narrows holds after it (Check.check_while)
from typing import TypeIs


class Node:
    def __init__(self, n: int, next: "Node | None" = None) -> None:
        self.n = n
        self.next = next


class Box:
    def __init__(self, v: int | str) -> None:
        self.v = v

    def text(self) -> str:
        while isinstance(self.v, int):
            self.v = "x" * self.v if self.v < 4 else self.v - 1
        return self.v + "!"


def is_int(x: object) -> TypeIs[int]:
    return isinstance(x, int)


def last(v: int | str) -> str:
    while isinstance(v, int):
        v = str(v) if v > 2 else v + 1
    return v + "!"


def told(v: int | str) -> str:
    while is_int(v):
        v = str(v)
    return v.upper()


def first_big(n: Node | None) -> int:
    while n is None or n.n < 3:
        n = Node(1) if n is None else n.next if n.next is not None else Node(9)
    return n.n


def length(n: Node | None) -> int:
    k = 0
    while n is not None:
        k += 1
        n = n.next
    print(n is None)
    return k


def broken(v: int | str) -> str:
    while isinstance(v, int):
        if v > 5:
            break
        v = str(v) if v > 2 else v + 1
    return str(v)


def inner(v: int | str | None) -> str:
    while not isinstance(v, str):
        for i in range(3):
            if i == 1:
                break
        v = None if isinstance(v, int) else "z"
    return v


def taken(xs: list[int | None]) -> int:
    while (x := xs.pop()) is None:
        pass
    return x + 1


def two(a: int | None, b: int | None) -> int:
    while a is None or b is None:
        a = 1
        b = 2
    return a + b


print(last(1), last("a"), told(3), told("b"), first_big(None), first_big(Node(1, Node(5))), length(Node(1, Node(2))))
print(broken(1), broken(9), inner(3), taken([4, 5, None]), two(None, 3), two(3, 4), Box(9).text())
