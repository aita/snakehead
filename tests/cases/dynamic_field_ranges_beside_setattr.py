# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Fields that hold small ints, beside an object that a computed name is stored to: those of its class and of the ones above it may hold
anything, a counter's of another class do not."""


class Counter:
    def __init__(self):
        self.k = 0

    def step(self):
        self.k = (self.k + 1) & 255
        return self.k


class Base:
    def __init__(self):
        self.level = 0

    def raise_level(self):
        self.level = (self.level + 3) % 10


class Options(Base):
    def __init__(self):
        super().__init__()
        self.jobs = 1

    def limit(self):
        self.jobs = min(self.jobs, 8)


def put(names):
    o = Options()
    o.raise_level()
    o.limit()
    for n in names:
        setattr(o, n, 2**70)
    return o


def first(xs):
    return xs[0]


print(first([1, "a", None]), first("text"))   # (no ordinary module: dynamic code)
c = Counter()
for _ in range(1000):
    c.step()
o = put(["jo" + "bs", "le" + "vel"])
print(c.k, o.jobs, o.level)
b = Base()
b.raise_level()
print(b.level, Options().jobs)
