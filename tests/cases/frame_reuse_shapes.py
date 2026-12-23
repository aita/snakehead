"""The storage of a frame object made again in a loop, in the shapes beside the plain ones."""
from collections.abc import Callable, Iterator
from dataclasses import dataclass


class Acc:
    def __init__(self, n: int, big: list[int]) -> None:
        self.n = n
        self.big = big


class Sub(Acc):
    def __init__(self, n: int) -> None:
        super().__init__(n, [n])
        if n == 7:
            raise ValueError("seven")


@dataclass(frozen=True)
class V:
    x: int
    y: int


@dataclass
class Pair:
    left: Acc
    k: int


def peek(a: Acc) -> int:
    return a.n * 2 + len(a.big)


def fresh(n: int) -> Acc:
    return Acc(n, [n])


def through_call() -> int:
    a = Acc(1, [1])
    for i in range(5):
        a = Acc(peek(a), [peek(a), i])
    return a.n + a.big[0]


def through_field() -> int:
    a = Acc(1, [1])
    for i in range(5):
        a = Acc(a.big[0] + 1, a.big + [i])
    return a.n + len(a.big)


def in_finally() -> int:
    a = Sub(0)
    try:
        for i in range(1, 9):
            a = Sub(i)
    except ValueError:
        pass
    finally:
        print("finally", a.n, a.big)
    return a.n


class Guard:
    def __enter__(self) -> "Guard":
        return self

    def __exit__(self, t: object, v: object, tb: object) -> bool:
        return True


def in_with() -> int:
    a = Sub(0)
    with Guard():
        for i in range(5, 9):
            a = Sub(i)
    return a.n + a.big[0]


def nested() -> int:
    total = 0
    for i in range(3):
        a = Acc(i, [i])
        for j in range(3):
            b = Acc(a.n + j, [j])
            a = Acc(b.n + 1, b.big)
            total += a.n * b.n
        total += a.big[0]
    return total


def in_while() -> int:
    a = Acc(1, [1])
    while a.n < 100:
        old = a
        a = Acc(old.n * 3, [old.n])
    return a.n + a.big[0]


def conditional(k: int) -> int:
    a = Acc(1, [1])
    for i in range(6):
        a = Acc(i, [a.n]) if i % 2 == k else a
    return a.n + a.big[0]


def two_locals() -> int:
    a = Acc(1, [1])
    b = Acc(2, [2])
    for i in range(5):
        a, b = b, Acc(a.n + b.n, [a.n])
    return a.n * 1000 + b.n


def values() -> int:
    v = V(1, 2)
    for i in range(5):
        v = V(v.y, v.x + v.y)
    w = V(3, 4)
    for i in range(3):
        w = V(w.y, V(w.x, w.y).x)
    return v.x * 1000 + v.y + w.x * 100000 + w.y


def nested_objects() -> int:
    p = Pair(Acc(1, [1]), 0)
    for i in range(4):
        p = Pair(Acc(p.left.n + 1, p.left.big), p.k + i)
    return p.left.n * 100 + p.k + p.left.big[0]


def containers() -> int:
    xs = [1, 2]
    d = {1: 2}
    for i in range(4):
        xs = [xs[1], xs[0] + xs[1]]
        d = {i: d.get(i - 1, 1) + len(d)}
    t = 0
    for i in range(3):
        ys = [i, t]
        for y in ys:
            ys = [y + 1, ys[0]]
            t += ys[0] + ys[1]
    return xs[0] * 100 + xs[1] + d[3] + t


def targets() -> int:
    t = 0
    for a in [Acc(1, [1]), Acc(2, [2])]:
        for i in range(2):
            a = Acc(a.n + i, a.big)
            t += a.n
        t += a.big[0]
    return t


def gen(n: int) -> Iterator[int]:
    a = Acc(1, [1])
    for i in range(n):
        yield a.n
        a = Acc(a.n + i, [a.n])
        yield a.big[0]


def closure() -> int:
    a = Acc(1, [1])

    def step(k: int) -> int:
        b = Acc(k, [k])
        for i in range(3):
            b = Acc(b.n + a.n, b.big + [i])
        return b.n + len(b.big)
    get: Callable[[], int] = lambda: a.n
    t = 0
    for i in range(3):
        a = Acc(a.n + step(i), [i])
        t += get()
    return t


def main() -> None:
    print(through_call(), through_field(), in_finally(), in_with(), nested(), in_while())
    print(conditional(0), conditional(1), two_locals(), values(), nested_objects(), containers(), targets())
    print(list(gen(4)), closure(), peek(fresh(3)))


main()
