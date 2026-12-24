# SPDX-License-Identifier: MIT
"""a, b = v of a value whose length is known only when the program runs, counted as CPython counts it."""

from collections.abc import Iterator


def count() -> Iterator[int]:
    n = 0
    while True:
        print("yield", n)
        yield n
        n += 1


A, B, C = range(3)
w, h = "640x480".split("x")
print(A, B, C, w, h)


class P:
    def __init__(self) -> None:
        self.x = 0
        self.y = 0


def size(s: str) -> tuple[int, int]:
    a, b = s.split("x")
    return int(a), int(b)


def attempt(k: int) -> None:
    xs = [1, 2, 3]
    t: tuple[int, ...] = tuple(xs)
    d = {"a": 1, "b": 2, "c": 3}
    one = [1]
    try:
        if k == 0:
            a, b = xs
        elif k == 1:
            a, b = one
        elif k == 2:
            a, b = t
        elif k == 3:
            c, e = d
        elif k == 4:
            a, b = range(3)
        elif k == 5:
            a, b = range(1)
        elif k == 6:
            a, b = count()
        elif k == 7:
            a, b = d.values()
        elif k == 8:
            a, b = iter(one)
        elif k == 9:
            (c, a), (e, b) = d.items()
        elif k == 10:
            a, b = sorted({5})
        elif k == 11:
            a, b = [x for x in xs if x > 5]
        print("no error", k)
    except ValueError as err:
        print(k, err)


def main() -> None:
    print(size("3x4"))
    p = P()
    p.x, p.y = [5, 6]
    print(p.x, p.y)
    xs = [1, 2]
    a, b = xs
    xs[0], xs[1] = xs[1:] + xs[:1]
    print(a, b, xs)
    for i, j in [[1, 2], [3, 4]]:
        print(i + j)
    print([i * j for i, j in [[1, 2], [3, 4]]])
    (m, n), o = [7, 8], 9
    print(m, n, o)
    _, y, _ = [1, 2, 3]
    print(y)
    k, v = {"k": 1, "v": 2}
    print(k, v)
    f, g = map(int, "7 8".split())
    print(f, g)
    a, a = [3, 4]
    print(a)
    q, r = sorted({9, 8})
    print(q, r)
    for z in range(12):
        attempt(z)


main()
