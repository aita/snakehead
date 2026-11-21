"""Values and calls: defaults and keyword arguments, Optional with narrowing,
tuples, comparison chains, integer floor semantics, f-strings, evaluation
order of arguments with side effects, and a generator with while and if."""
import random
from collections.abc import Iterator
from dataclasses import dataclass
from typing import Final

LIMIT: Final = 3 * 4
SCALE: Final = 0.5


@dataclass
class Item:
    name_len: int
    weight: float = 1.0
    tag: int = -1


class Node:
    def __init__(self, value: int) -> None:
        self.value = value
        self.next: Node | None = None


def tick(label: str, n: int) -> int:
    print("tick", label)
    return n


def make(n: int, weight: float = 2.5, tag: int = 7) -> Item:
    return Item(n, weight, tag)


def chain(n: int) -> Node:
    head = Node(0)
    cur = head
    for i in range(1, n):
        nxt = Node(i * i)
        cur.next = nxt
        cur = nxt
    return head


def length(node: Node | None) -> int:
    k = 0
    while node is not None:
        k += 1
        node = node.next
    return k


def minmax(xs: list[int]) -> tuple[int, int]:
    lo = xs[0]
    hi = xs[0]
    for x in xs:
        if x < lo:
            lo = x
        if x > hi:
            hi = x
    return lo, hi


def evens(n: int) -> Iterator[int]:
    k = 0
    while k < n:
        if k % 2 == 0:
            yield k * 10
        k += 1


def main() -> None:
    a = make(3)
    b = make(4, tag=9)
    c = make(5, weight=0.25)
    print(a, b, c)
    print(tick("ab", 2) + tick("cde", 3) * tick("f", 1))
    print(length(chain(5)), length(None))
    lo, hi = minmax([5, -3, 9, 0, 9, -7])
    print("minmax", lo, hi)
    for x in [-7, -1, 0, 1, 7]:
        print(x // 2, x % 3, -x // 3, x % -4)
    for v in evens(7):
        print("even", v)
    y = 2.0
    print(1 < y < 3, 0 < y < 1, f"{y * SCALE:.2f}", LIMIT)
    random.seed(7)
    first = random.random()
    second = random.random()
    print(first < 1.0, second < 1.0, first != second)
    items: list[Item] = []
    for i in range(LIMIT):
        if i % 4 == 1:
            continue
        items.append(Item(i, float(i) * SCALE))
        if len(items) > 6:
            break
    s = 0.0
    for it in items:
        s += it.weight
    print("items", len(items), s, items[-1])
    flag = len(items) > 3 and s > 1.0 or len(items) == 0
    print("flag", flag, not flag)


if __name__ == "__main__":
    main()
