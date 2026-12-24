# SPDX-License-Identifier: MIT
"""An index of a container and what is computed of it: small ints, an enumerate()'s position too."""
def scaled(xs: list[int], ys: list[int]) -> int:
    t = 0
    for i in range(len(xs)):
        j = i * 8
        k = i * 8 + 3
        if k < len(ys):
            ys[k] = j
        t += 1
    return t


def pairs(xs: list[float]) -> float:
    t = 0.0
    for i in range(len(xs)):
        for j in range(i + 1, len(xs)):
            t += xs[i] * xs[j] * (i * 2 + j)
    return t


def named(xs: list[float], w: int) -> float:
    n = len(xs)
    t = 0.0
    for i in range(0, n, 2):
        t += xs[i] * float(i * 4)
    while n > 0:
        n -= 1
        t += xs[n] * (n * 12)
    for i in range(n * 16):
        t += i
    return t


def strs(s: str, b: bytes) -> int:
    t = 0
    for i in range(len(s)):
        t ^= i * 31
    for i, c in enumerate(b):
        t ^= i * 31 + c
    return t


print(scaled([1, 2, 3], [0] * 40), pairs([1.0, 2.0, 3.0]), named([1.0, 2.0], 3), strs("abc", b"abc"))


def swapped(a: int, b: list[int]) -> int:
    n = len(b)
    m = 3
    for i in range(2):
        n, m = m, n   # (each reads a target of the other: no range)
    k, j = len(b), 5
    return n * 8 + m + k * 8 + j + a


print(swapped(1, [1, 2]))
