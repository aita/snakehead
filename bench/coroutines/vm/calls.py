"""Ordinary calls, which the coroutines should not make slower: ms, the least of 5."""
from collections.abc import Iterator
from time import perf_counter_ns


class Node:
    def __init__(self, v: int) -> None:
        self.v = v

    def get(self) -> int:
        return self.v


def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)


def walk(d: int, n: Node) -> int:
    if d == 0:
        return n.get()
    m = Node(n.v + 1)
    r = walk(d - 1, m)
    return r + m.v


def count(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


def loops(n: int) -> int:
    s = 0
    for i in range(n):
        s = (s * 7 + i) % 1000003
    return s


def gens(n: int) -> int:
    s = 0
    for x in count(n):
        s += x
    return s


def walks(n: int) -> int:
    s = 0
    for i in range(n):
        s += walk(20, Node(i))
    return s


def main(where: str) -> None:
    print(where, end="  ")
    for name in ("fib", "walk", "loop", "gens"):
        best = 10**18
        for k in range(5):
            t = perf_counter_ns()
            if name == "fib":
                fib(24)
            elif name == "walk":
                walks(5000)
            elif name == "loop":
                loops(1_000_000)
            else:
                gens(300_000)
            best = min(best, perf_counter_ns() - t)
        print(name, round(best / 1e6, 2), end="  ")
    print()


def co_body(n: int) -> Iterator[int]:
    """The same in a coroutine (frames.patch knows it by its name)."""
    main("in a coroutine")
    yield n


main("outside")
for x in co_body(1):
    pass
