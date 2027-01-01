# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes with __next__, __enter__ and super() calls, without hints."""
class R:
    def __init__(self, n):
        self.i = 0
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.i >= self.n:
            raise StopIteration
        self.i += 1
        return self.i


class Pairs:
    def __init__(self, words):
        self.words = words
        self.at = 0

    def __iter__(self):
        return self

    def __next__(self):
        if self.at == len(self.words):
            raise StopIteration
        self.at += 1
        return self.at, self.words[self.at - 1]


class Even(R):
    def __next__(self):
        k = super().__next__()
        while k % 2:
            k = super().__next__()
        return k


class Bag:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return R(self.n)


def total(n):
    t = 0
    for x in R(n):
        if x == 7:
            break
        t += x
    return t


print(total(4), total(20))
for i, w in Pairs(["a", "b"]):
    print(i, w)
print([k * 2 for k in Even(9)], sum(R(4)), list(R(3)), max(Bag(5)))
r = R(5)
print(next(r), next(r), next(r, 9))
for x in r:
    print(x)
else:
    print("end")
for b in Bag(2):
    print(b)
print(next(r, 9))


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


class Base:
    def __init__(self, n):
        self.n = n

    def grow(self, k):
        self.n += k
        return self.n

    def name(self):
        return "Base"


class Above(Base):
    def __init__(self, n, m):
        super().__init__(n)
        self.m = m

    def grow(self, k):
        return super().grow(k + 1) * 2

    def name(self):
        return "Above" + super().name()


above = Above(1, 2)
print(above.grow(3), above.name(), Base(5).grow(1), above.n)
xs = [Base(1), Above(2, 3)]
for each in xs:
    print(each.name(), each.grow(1))
