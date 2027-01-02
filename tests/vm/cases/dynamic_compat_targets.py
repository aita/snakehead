# SPDX-License-Identifier: MIT
# snakehead: mode=python
# x[k] op= v and x.f op= v: the container and the key are evaluated once, before v, and v may bind
# their names again
class Box:
    def __init__(self):
        self.xs = [1, 2, 3]
        self.old = self.xs
        self.n = 5

    def swap(self):
        self.xs = [100, 200, 300]
        return 10


class Counted:
    def __init__(self):
        self.reads = 0
        self.items = [1, 2]

    @property
    def p(self):
        self.reads += 1
        return self.items


b = Box()
b.xs[0] += b.swap()
print(b.xs, b.old)

c = Counted()
c.p[0] += 1
print(c.reads, c.items)


def nonlocal_key():
    i = 0
    xs = [1, 2, 3]

    def nx():
        nonlocal i, xs
        i = 2
        xs = [7, 7, 7]
        return 10

    ys = xs
    xs[i] += nx()
    print(ys, xs, i)


nonlocal_key()
seen = []


def g(x):
    seen.append(x)
    return x


xs = [1, 2, 3, 4]
xs[g(1) : g(3)] += [9]
xs[g(0) : g(5) : g(2)] *= 1
print(xs, seen)
d = {"a": [1]}
d["a"] += (2, 3)
d[g("k") if "k" in d else g("a")] += [4]
print(d, seen)


def other():
    global b
    b = Box()
    return 1


old = b
b.n += other()
print(old.n, b.n)
total = 1


def bump():
    global total
    total = 50
    return 2


total += bump()
print(total)
