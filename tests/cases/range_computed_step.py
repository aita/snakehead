"""range() whose step is computed when the program runs, and print(flush=...)."""

import sys
from collections.abc import Iterator

SIZE = 4
size = 3


def up(a: int, b: int, k: int) -> list[int]:
    out: list[int] = []
    for i in range(a, b, k):
        if i == 6:
            continue
        out.append(i)
        if len(out) > 5:
            break
    return out


def down(a: int, b: int, k: int) -> list[int]:
    return [i for i in reversed(range(a, b, k))]


def gen(n: int, k: int) -> Iterator[int]:
    for i in range(0, n, k):
        yield i
        k = 100
        n = 0


def order() -> None:
    def say(n: int) -> int:
        print("say", n)
        return n

    for i in range(say(0), say(9), say(4)):
        print(i)


for i in range(0, 20, SIZE * 2):
    print(i)
for a, b, k in [
    (0, 10, 3),
    (0, 9, 3),
    (10, 0, -3),
    (9, 0, -3),
    (0, 0, 1),
    (5, 0, 2),
    (0, 5, -1),
    (0, 1, 7),
]:
    print(
        up(a, b, k),
        down(a, b, k),
        [i * i for i in range(a, b, k)],
        sum(i for i in range(a, b, k)),
    )
print(list(gen(20, 5)), [(i, j) for i in range(0, 4, size) for j in range(i, 4, i + 1)])
order()
big = 2**70
for i in range(big, big * 3, big):
    print(i)
for x in range(0, 100, big):
    x += 1
    print(x)
try:
    up(1, 2, 0)
except ValueError as e:
    print(e)
print("a", 1, flush=True)
print("b", end="", flush=False)
print("c", sep="-", flush=None is None)
verbose = SIZE > 3
print("d", file=sys.stderr, flush=verbose)
print("e", flush=len([1]) == 1)
