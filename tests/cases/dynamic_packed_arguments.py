# SPDX-License-Identifier: MIT
# snakehead: mode=python
# *args and **kwargs of a function whose other names have no hint: the call packs them.


def tries(f, *a):
    return f(*a)


def named(first, *rest, sep=", ", **more):
    return sep.join([str(first)] + [str(r) for r in rest]) + str(sorted(more.items()))


def total(n, *xs: int) -> int:
    return n + sum(xs)


def two(xs, n):
    xs[0] = n
    return xs


class Log:
    def __init__(self, name, *parts):
        self.name = name
        self.parts = parts

    def add(self, *parts):
        self.parts = self.parts + parts
        return len(self.parts)


xs = [1, 2]
print(tries(two, xs, 5), xs, tries(len, xs), tries(list))
print(named(1), named(1, "b", 2.5), named("x", 3, sep="-", k=1, j=None))
print(total(1), total(1, 2, 3))
log = Log("a", 1, "two")
print(log.add(), log.add(3, None), log.parts, log.name)
