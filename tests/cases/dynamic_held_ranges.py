# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A range held in a local that one loop reads (Syntax.Held_ranges): what it raises where it stands, and the forms that stay."""
import time
def a(n):
    r = range(n)
    t = time.perf_counter()
    k = 0
    for i in r:
        k += i
    return k
def b(n):
    r = range(0, n)
    k = []
    for i in r:
        k.append(i)
    return k, list(r)
def c(n):
    t = 0
    for j in range(2):
        r = range(n)
        n = "x" if j else 5
        for i in r:
            t += i
    return t
class I:
    def __index__(self): return 3
print(a(5), b(3), c(4), a(I()), a(True), a(-2))
for x in ("a", None, 1.5):
    try: a(x)
    except TypeError as e: print(e, e.__traceback__.tb_next.tb_lineno)
print(a(10**6))


def shown(n):
    r = range(n)
    for i in r:
        pass
    return r, i


def twice(n):
    r = range(n)
    return [i for i in r], [i * 2 for i in r]


def closed(n):
    r = range(n)

    def inner():
        return len(r)
    for i in r:
        pass
    return inner()


def later(n):
    r = range(n)
    n = 0
    out = []
    for i in r:
        out.append((i, n))
        n -= 1
    return out


print(shown(3), twice(3), closed(4), later(3), a(2 ** 3))
