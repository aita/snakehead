# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Changes of a list whose element type is written, by an iterator that raises."""


def g():
    yield 9
    raise ValueError("mid")


class T:
    def __init__(self):
        self.xs: list[int] = [1, 2, 3, 4]


def go(a, k):
    try:
        if k == 0:
            a[1:3] = g()
        elif k == 1:
            a[::2] = g()
        elif k == 5:
            a.insert(0, 1)
        else:
            a += g()
    except Exception as e:
        print(type(e).__name__, e)


t = T()
for k in (0, 1, 3):
    go(t.xs, k)
    print(t.xs)
