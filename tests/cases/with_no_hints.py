# SPDX-License-Identifier: MIT
"""with of a class whose __enter__ and __exit__ have no hints: the statement says what they take."""


class M:
    def __init__(self, n):
        self.n = n
    def __enter__(self):
        print("in", self.n)
        return self
    def __exit__(self, a, b, c):
        print("out", self.n, a is None, b)
        self.n = 0


class Swallow:
    def __enter__(self):
        return 5
    def __exit__(self, kind, value, tb):
        print("swallows", value)
        return True


class Sub(M):
    pass


def f():
    with M(3) as m:
        v = m.n
        return v + 1


print(f())
with Swallow() as k:
    print(k + 1)
    raise ValueError("x")
with Sub(4) as s, Swallow() as z:
    print(s.n + z)
