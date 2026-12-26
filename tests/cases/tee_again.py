"""tee() of an iterator that tee() gave: a copy of it, which leaves the iterator where it is."""

from collections.abc import Iterator
from itertools import tee


def counted(log: list[int]) -> Iterator[int]:
    for i in range(4):
        log.append(i)
        yield i * 10


def again(held: list[Iterator[int]]) -> Iterator[int]:
    yield 1
    try:
        print(next(held[0], 0))
    except RuntimeError as e:
        print("RuntimeError:", e)
    yield 2


def main() -> None:
    a = tee("xyz", 1)[0]
    t = tee(a)
    b, c = t[0], t[1]
    print(next(a), next(b), next(c))
    d = tee(b, 1)[0]
    print(list(d), next(b), list(a), list(b), list(c), list(d))
    log: list[int] = []
    u = tee(counted(log), 3)
    print(next(u[0]), next(u[0]), next(u[1]), log)
    v = tee(u[1])
    print(list(v[1]), list(u[2]), list(u[1]), list(u[0]), list(v[0]), log)
    print(len(tee("ab", 0)), next(tee(a, 1)[0], "end"))
    held: list[Iterator[int]] = []
    w = tee(again(held))
    held.append(w[1])
    print(list(w[0]), list(w[1]))
    for x in tee([1.5, 2.5])[0]:
        print(x)


main()
