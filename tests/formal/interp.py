# The verified interpreter runs this whole program as CPython does (tests/formal_test.py compares them).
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
        return -1


def main() -> None:
    lst = Node(1, Node(2, Node(3, None)))
    print(total(lst), safe_div(7, 2), safe_div(7, 0), -7 // 2, -7 % 2)
    for i in range(10, 0, -3):
        if i % 2:
            print(i, True)
        else:
            print(i, None)
    big = 1234567890123456789
    print(big * big * big)
    x = 0
    while x < 5:
        x += 1
    print(x // 0)


main()
