# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Values given to a slice by an iterator that raises: its error, and the list as it was."""


def g():
    yield 9
    raise ValueError("mid")


class Bad:
    def __iter__(self):
        raise KeyError("it")


class Bad2:
    def __init__(self):
        self.n = 0

    def __iter__(self):
        return self

    def __next__(self):
        self.n += 1
        if self.n == 3:
            raise ZeroDivisionError("next")
        return self.n


def tries(f, a, v):
    try:
        f(a, v)
    except Exception as e:
        print(type(e).__name__, e, a)


def s1(a, v):
    a[1:3] = v


def s2(a, v):
    a[::2] = v


def s3(a, v):
    a.extend(v)


def s4(a, v):
    a += v


for f in (s1, s2, s3, s4):
    for v in (g, Bad, Bad2):
        tries(f, [1, 2, 3, 4], v())
