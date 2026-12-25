"""Generators suspended in a `finally` when the program ends while a mark of the collector is under way: what nothing
reaches is closed first, then what module variables hold, as CPython's finalization does."""
from typing import Iterator, Optional

from snakehead import collect_for


class Node:
    def __init__(self, n: int, after: "Optional[Node]") -> None:
        self.n = n
        self.after = after


def gen(name: str) -> Iterator[int]:
    try:
        yield 1
        yield 2
    finally:
        print("finally", name)


def chain(n: int) -> Optional[Node]:
    head: Optional[Node] = None
    for i in range(n):
        head = Node(i, head)
    return head


def begin_mark() -> None:
    """Garbage and steps of the collector until a mark is under way (CPython has none)."""
    for _ in range(50):
        chain(3000)
        if not collect_for(1):
            break


def work() -> int:
    a, b = gen("local a"), gen("local b")   # (roots, which the mark takes first)
    t = next(a) + next(b)
    begin_mark()
    return t


first = gen("global first")
next(first)
last = gen("global last")
next(last)
held = chain(100000)
print("end")
work()
