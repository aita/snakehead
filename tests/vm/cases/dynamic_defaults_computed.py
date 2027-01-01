# snakehead: mode=python
"""Default values computed where the def runs, of dynamic code's parameters with a hint: through
names, function values and methods."""

from typing import Any

W = 3


def f(w: int = W, x: list[Any] = [], y: int = W + 1, z: int = len("abc")):
    x.append(w)
    return x, y, z


print(f(), f(2), f(y=1))
g = f
print(g(), g(7, z=0))
W = 50


def total(n: int = W, d: dict[str, Any] = {}, s: str = "a" * 3):
    d[str(n)] = s
    return len(d), n, s


print(total(), total(1), [h() for h in [total, total]])


class C:
    def __init__(self, items: list[Any] = []):
        self.items = items

    def add(self, v: int = W * 2):
        self.items.append(v)
        return self.items


a, b = C(), C()
print(a.add(), b.add(1), a.items is b.items, C([]).add())
m = a.add
print(m())


def kwonly(*rest, sep: list[Any] = [], end: int = W):
    sep.append(len(rest))
    return sep, end


print(kwonly(1, 2), kwonly(*[1], end=0))
