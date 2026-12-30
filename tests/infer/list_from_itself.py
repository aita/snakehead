# SPDX-License-Identifier: MIT
"""A list whose items' type comes from the list itself: what is appended reads it."""


class W:
    def __init__(self, a: int, d: list[int]) -> None:
        self.a = a
        self.d = d


def make(n):
    ws = []
    for i in range(n):
        d = [w.a for w in ws]
        ws.append(W(i, d))
    return ws


def halves(n):
    xs = []
    for _ in range(n):
        xs.append(xs[-1] / 2 if xs else 8.0)
    return xs[-1]


def count(n):
    xs = []
    for _ in range(n):
        xs.append(xs[-1] + 1 if xs else 0)
    return len(xs)


for w in make(3):
    print(w.a, w.d)
print(halves(3), count(3))
