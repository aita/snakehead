# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""[x] * n of a constant x: one list, of any length, and a MemoryError where it cannot be."""


def noisy(n):
    print("n", n)
    return n


def lists(n: int) -> None:
    a = [None] * n
    b = [0] * n
    c = [0.0] * noisy(n)
    d = [True] * n
    e = [-1] * (n - 3)
    print(a, b, c, d, e)
    if n > 0:
        b[0] = 5
        c[-1] = 2.5
    print(b, c)
    rows = [[0] * n for _ in range(2)]
    rows[1] = [7] * 2
    print(rows)


for k in (3, 0, -2, 1):
    lists(k)


def big(n: int) -> None:
    for _ in range(2):
        try:
            print(len([0] * n))
        except (MemoryError, OverflowError) as e:
            print(type(e).__name__)


big(2 ** 62)
x = [None] * 3
x[1] = [None] * 2
x[1][0] = x
print(x[1][0] is x, [2 ** 70] * 2, [1 << 40] * 2)
