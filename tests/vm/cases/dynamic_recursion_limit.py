# snakehead: dynamic
# SPDX-License-Identifier: MIT
"""sys.setrecursionlimit() above 1000 and below: functions, callbacks, generators and an object's own ==, the depth there is
again after each error."""
import sys


def down(n):
    return 0 if n == 0 else 1 + down(n - 1)


def by_key(n):
    return n if n == 0 else sorted([n], key=lambda v: by_key(n - 1))[0]


def counted(n):
    if n:
        yield n
        yield from counted(n - 1)


class Nested:
    def __init__(self, inner):
        self.inner = inner

    def __eq__(self, other):
        return self.inner == other.inner


def nest(n):
    o = Nested(0)
    for _ in range(n):
        o = Nested(o)
    return o


def attempt(f, n):
    try:
        return f(n)
    except RecursionError:
        return "RecursionError"


def main():
    print(attempt(down, 900), attempt(down, 2500))
    sys.setrecursionlimit(3000)
    for _ in range(3):
        print(attempt(down, 2500), attempt(down, 4000), attempt(by_key, 100), attempt(lambda n: sum(counted(n)), 300))
        print(attempt(lambda n: nest(n) == nest(n), 700))
    try:
        sys.setrecursionlimit(1)
    except RecursionError as e:
        print(type(e).__name__)
    sys.setrecursionlimit(500)
    print(attempt(down, 400), attempt(down, 600), sys.getrecursionlimit())


main()
