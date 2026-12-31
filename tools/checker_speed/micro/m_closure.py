"""List functions given a local function, as python_of_ocaml writes them now."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass


@dataclass(slots=True)
class Cons[T]:
    head: T
    tail: Cons[T] | None


def list_exists[A](l: Cons[A] | None, f: Callable[[A], bool]) -> bool:
    while l is not None:
        if f(l.head):
            return True
        l = l.tail
    return False


def list_map[A, B](l: Cons[A] | None, f: Callable[[A], B]) -> Cons[B] | None:
    if l is None:
        return None
    first = Cons(f(l.head), None)
    last = first
    l = l.tail
    while l is not None:
        c = Cons(f(l.head), None)
        last.tail = c
        last = c
        l = l.tail
    return first


def list_fold_left[A, B](a: A, l: Cons[B] | None, f: Callable[[A, B], A]) -> A:
    while l is not None:
        a = f(a, l.head)
        l = l.tail
    return a


def has(l: Cons[int] | None, k: int) -> bool:
    def fn(x: int) -> bool:
        return x == k
    return list_exists(l, fn)


def shifted(l: Cons[int] | None, d: int) -> Cons[int] | None:
    def fn(x: int) -> int:
        return x + d
    return list_map(l, fn)


def total(l: Cons[int] | None, w: int) -> int:
    def fn(a: int, x: int) -> int:
        return a + x * w
    return list_fold_left(0, l, fn)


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
