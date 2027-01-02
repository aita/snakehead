# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""range(a, b) whose b runs code: a is read before it, and found to be no int after it."""


class S:
    def __init__(self):
        self.xs = self.make()

    def make(self):
        return [1.0, 2.0]

    def f(self):
        t = 0.0
        j = None
        for i in range(0, len(self.xs)):
            for j in range(i + 1, len(self.xs)):
                t += self.xs[j]
        return t, j


def later(n):
    print("later", n)
    return n


def g(a):
    k = 2

    def change():
        nonlocal k
        k = 7
        return 9

    print([i for i in range(k, change())], k)
    k = 2
    for i in range(k, change()):
        print(i, end=" ")
    try:
        for i in range(a, later(3)):
            print(i)
    except TypeError as e:
        print(e)


print(S().f())
g(1)
g("x")


class Idx:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        print("index", self.n)
        return self.n

    def __repr__(self):
        return "Idx"


def loops(a, b, c):
    seen = []
    for i in range(a - 1, b + 1):
        seen.append(i)
        if len(seen) == 4:
            break
    else:
        seen.append("else")
    for i in range(later(a), later(b), 2):
        a = 100
        seen.append(i)
    for i in range(later(b), b - 3, -1):
        seen.append(i)
    try:
        for i in range(later(b), b + 5, c):
            seen.append(i)
    except (TypeError, ValueError) as e:
        seen.append(str(e))
    return seen, i


def values(a, b):
    for i in range(a, later(b)):
        yield i
    yield from (i for i in range(a, later(b)))


for a, b, c in [(1, 5, 3), (2**62, 2**62 + 2, 2**62), (True, 3, 0), (3, 1, 1)]:
    print(loops(a, b, c))
for a, b in [(1, 2.5), (2.5, 1), ("a", 1), (1, None), (Idx(1), Idx(3)), (Idx(4), "x")]:
    try:
        for i in range(a, [b, later(0)][0]):
            print(i)
        print(list(values(a, b)))
    except TypeError as e:
        print(e)
for i in range(later([1, "x"][0]), later([3, "x"][0])):
    print(i)



def far(a, b):
    return [i for i in range(a, later(b))], [i for i in range(later(b), a, -1)]


print(far(2**70, 2**70 + 2))
