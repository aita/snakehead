"""The same with each list function's loop written where it is called, the local function's body in it."""
from __future__ import annotations

from dataclasses import dataclass


@dataclass(slots=True)
class Cons[T]:
    head: T
    tail: Cons[T] | None


def has(l: Cons[int] | None, k: int) -> bool:
    while l is not None:
        if l.head == k:
            return True
        l = l.tail
    return False


def shifted(l: Cons[int] | None, d: int) -> Cons[int] | None:
    if l is None:
        return None
    first = Cons(l.head + d, None)
    last = first
    l = l.tail
    while l is not None:
        c = Cons(l.head + d, None)
        last.tail = c
        last = c
        l = l.tail
    return first


def total(l: Cons[int] | None, w: int) -> int:
    a = 0
    while l is not None:
        a = a + l.head * w
        l = l.tail
    return a


def main() -> None:
    l: Cons[int] | None = None
    for i in range(20):
        l = Cons(i, l)
    n = 0
    for r in range(2_000_000):
        if has(l, r % 40):
            n += 1
        m = shifted(l, r % 7)
        n += total(m, 3) % 5
    print(n)


main()
