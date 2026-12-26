# SPDX-License-Identifier: MIT
# snakehead: dynamic
# Loops written twice (docs/design/dynamic-speed.md, 5): who else reads a loop's names: what swallows an exception, del, closures two levels
# down, a target used again; a built-in's name that an enclosing function has; a loop that has to be written once
from contextlib import suppress


def swallowed(n, k):
    i = 0
    t = 0
    with suppress(ZeroDivisionError):
        while i < n:
            t = (t * 3 + i) & 1023
            t += 100 // (k - i)
            i += 1
    return i, t


def deleted(xs, n, a):
    i = 0
    while i < n:
        a = (a * 3 + i * 2 + 1) & 255
        i += 1
    del xs[i]
    return xs, a


def deleted_first(xs, n, a):
    for i in range(n):
        j = (a * 3 + i * 2 + 1) & 1
        a = (a * 5 + j * 2 + i) & 255
    del xs[j]
    return xs, a


def two_down(n, a):
    i = 0

    def g():
        def h():
            return i

        return h()

    while i < n:
        a = (a * 3 + i * 2 + 1) & 255
        i += 1
    return g(), a


def two_down_set(n, a):
    i = 0

    def g():
        def h():
            nonlocal i
            i = 100

        h()

    while i < n:
        a = (a * 3 + i * 2 + 1) & 255
        i += 1
        if a > 3:
            g()
    return i, a


def lambdas(n, a):
    i = 0
    f = lambda: [lambda: i][0]()
    while i < n:
        a = (a * 3 + i * 2 + 1) & 255
        i += 1
    return f(), a


def target_again(xs, a, b):
    out = []
    for i in xs:
        for i in range(3):
            a = (a * 3 + i * b + 1) & 255
        out.append(i)
    return out, a


def target_after(xs, n, a):
    for i in range(n):
        a = (a * 3 + i * 2 + 1) & 255
    for i in xs:
        a += i
    return i, a


def shadowed(n, a):
    def abs(x):
        return "own"

    def g(n, a):
        i = 0
        while i < n:
            a = (a * 3 + i * 2 + 1) & 255
            b = abs(a)
            i += 1
        return b, a

    return g(n, a)


def shadowed_int(n, a, int):
    def g(n, a):
        i = 0
        while i < n:
            a = (a * 3 + i * 2 + 1) & 255
            b = int(a)
            i += 1
        return b, a

    return g(n, a)


def refused(xs, n, a):
    i = 0
    while i < n:
        a = (a * 3 + i * 2 + 1) & 255
        i += 1
        if i > 100:
            next(a)
    return i, a


def go(f, *a):
    try:
        print(f(*a))
    except Exception as e:
        print(type(e).__name__, e)


go(swallowed, 9, 4)
go(swallowed, 3, 9)
go(deleted, [0, 1, 2, 3], 2, 1)
go(deleted, [0, 1, 2, 3], 9, 1)
go(deleted_first, [0, 1, 2, 3], 2, 1)
go(deleted_first, [0, 1, 2, 3], 0, 1)
go(two_down, 5, 1)
go(two_down_set, 5, 1)
go(lambdas, 5, 1)
go(target_again, [7, 8], 1, 2)
go(target_after, [7, 8], 3, 2)
go(target_after, [], 3, 2)
go(shadowed, 5, 1)
go(shadowed_int, 5, 1, str)
go(refused, 5, 5, 1)
go(refused, 5, 105, 1)
