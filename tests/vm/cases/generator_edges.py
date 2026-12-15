# SPDX-License-Identifier: MIT
from collections.abc import Generator, Iterator
from dataclasses import dataclass


@dataclass
class Tree:
    value: int
    left: "Tree | None"
    right: "Tree | None"


def walk(t: Tree | None) -> Iterator[int]:
    if t is not None:
        yield from walk(t.left)
        yield t.value
        yield from walk(t.right)


class Counter:
    def __init__(self, n: int) -> None:
        self.n = n

    def items(self) -> Iterator[str]:
        for i in range(self.n):
            yield f"item{i}"


def stubborn() -> Generator[int, None, None]:
    try:
        yield 1
    finally:
        yield 2


def plain() -> Generator[int, int, None]:
    x = yield 0
    print("sent", x)


holder: list[Iterator[int]] = []


def selfish() -> Iterator[int]:
    yield next(holder[0], 0)


def deep(n: int) -> Iterator[int]:
    if n == 0:
        yield 0
    else:
        yield from deep(n - 1)


def growing(k: int) -> Iterator[list[int]]:
    data = [k] * 20
    while True:
        yield data
        data = data + [k]


def stress() -> None:
    # many suspended generators, each holding a list only its saved registers reach, while
    # the collector runs
    gens = [growing(k) for k in range(60)]
    total = 0
    for _ in range(30):
        for g in gens:
            total += sum(next(g))
    print("stress", total)


def build(lo: int, hi: int) -> Tree | None:
    if lo > hi:
        return None
    mid = (lo + hi) // 2
    return Tree(mid, build(lo, mid - 1), build(mid + 1, hi))


def main() -> None:
    print(list(walk(build(1, 10))))
    print([s for s in Counter(3).items()])
    s = stubborn()
    print(next(s))
    try:
        s.close()
    except RuntimeError as e:
        print("RuntimeError:", e)
    p = plain()
    try:
        p.send(5)
    except TypeError as e:
        print("TypeError:", e)
    next(p)
    try:
        p.send(7)
    except StopIteration:
        print("plain done")
    q = plain()
    try:
        q.throw(ValueError("early"))
    except ValueError as e:
        print("ValueError:", e)
    print(next(q, -5))
    try:
        holder.append(selfish())
        next(holder[0])
    except ValueError as e:
        print("ValueError:", e)
    print(list(deep(50)))
    total = 0
    for x in [i * i for i in range(10)]:
        total += x
    print(total, sum(i * i for i in range(10)), list(x * 2 for x in walk(build(1, 3))))
    stress()


main()
