"""The work that less_run.cpp has by hand in its stackless form; here as ordinary functions and as generators."""
from collections.abc import Generator


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.tail = [v, v + 1]


def leaf(v: int) -> int:
    if v < 0:
        raise ValueError("deep inside")
    return v + 1


def walk(d: int, n: Node) -> int:
    if d == 0:
        return leaf(n.v)
    m = Node(n.v + 1)
    r = walk(d - 1, m)
    return r + m.tail[0]


def fib(n: int) -> int:
    if n < 2:
        return leaf(n)
    return fib(n - 1) + fib(n - 2)


def g_leaf(v: int, stop: bool) -> Generator[int, int, int]:
    if stop:
        r = yield v
        return r
    return v + 1


def g_walk(d: int, n: Node, stop: bool) -> Generator[int, int, int]:
    if d == 0:
        a = yield from g_leaf(n.v, stop)
        return a
    m = Node(n.v + 1)
    r = yield from g_walk(d - 1, m, stop)
    return r + m.tail[0]


def g_fib(n: int) -> Generator[int, int, int]:
    if n < 2:
        a = yield from g_leaf(n, False)
        return a
    x = yield from g_fib(n - 1)
    y = yield from g_fib(n - 2)
    return x + y


def g_looped(rounds: int, d: int) -> Generator[int, int, int]:
    if d == 0:
        s = 0
        for i in range(rounds):
            r = yield i
            s += r
        return s
    t = yield from g_looped(rounds, d - 1)
    return t + 1


def walks(times: int, d: int) -> int:
    s = 0
    for i in range(times):
        s += walk(d, Node(i))
    return s


def churn(n: int) -> int:
    keep: list[Node] = []
    for i in range(n):
        keep.append(Node(i))
        if len(keep) > 50:
            keep = []
    return len(keep)
