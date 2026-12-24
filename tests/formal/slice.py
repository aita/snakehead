# Functions inside the Rocq HIR slice, accepted by the verified checker, and ones outside it.
from dataclasses import dataclass


@dataclass
class Node:
    value: int
    next: "Node | None"


def total(n: Node | None) -> int:
    s = 0
    while n is not None:
        s += n.value
        n = n.next
    return s


def safe_div(a: int, b: int) -> int:
    try:
        return a // b
    except ZeroDivisionError:
        return 0


def first(n: Node | None) -> int:
    if n is None:
        return 0
    return n.value


def half(x: float) -> float:          # float division: outside the slice
    return x / 2


def uses_half() -> int:
    half(1.0)
    return 1


def main() -> None:
    print(total(Node(1, Node(2, None))), safe_div(7, 0), first(None), uses_half())


main()
