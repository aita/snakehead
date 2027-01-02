# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A __len__ below 0 and a __float__ that gives an int, in dynamic code: CPython's errors, where the value
# was taken as it is.
from typing import Any


def pick(x):
    return x


class A:
    def __init__(self, n):
        self.n = n
        self.i = pick(1)

    def __len__(self):
        return self.n

    def __float__(self):
        return self.i


class C:
    def __init__(self, n):
        self.n = n

    def __len__(self):
        return self.n


def attempt(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


def main() -> None:
    a: Any = A(-1)
    attempt(lambda: len(a))
    attempt(lambda: len(A(True)))
    attempt(lambda: float(a))
    attempt(lambda: bool(C(-1)))
    attempt(lambda: bool(C(0)))
    attempt(lambda: "yes" if C(-2) else "no")


main()
