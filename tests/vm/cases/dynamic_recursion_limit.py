# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""sys.setrecursionlimit() above 1000 and below: functions, callbacks, generators and an object's own ==, the depth there is
again after each error. A depth that the machine's stack may not hold (docs/design/recursion-limit.md) answers with RecursionError
as well: `reached` takes both. Compiled code reckons the limit in bytes of the stack, so it may go deeper than the limit's number: what
must end in the error goes as deep as no stack holds. tests/vm_jit_test.py has the VM's own depths."""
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


def reached(f, n, answer):
    return attempt(f, n) in (answer, "RecursionError")


def main():
    print(reached(down, 900, 900), attempt(down, 10**6))
    sys.setrecursionlimit(3000)
    for _ in range(3):
        print(reached(down, 2500, 2500), attempt(down, 10**6), reached(by_key, 100, 100), reached(lambda n: sum(counted(n)), 300, 45150))
        print(reached(lambda n: nest(n) == nest(n), 700, True))
        print(attempt(down, 100), attempt(by_key, 10), attempt(lambda n: sum(counted(n)), 50), attempt(lambda n: nest(n) == nest(n), 30))
    try:
        sys.setrecursionlimit(1)
    except RecursionError as e:
        print(type(e).__name__)
    sys.setrecursionlimit(500)
    print(reached(down, 400, 400), attempt(down, 10**6), sys.getrecursionlimit())


main()
