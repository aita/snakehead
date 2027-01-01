# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Empty sequences repeated any number of times, repeats no memory holds, nesting past the recursion
# limit, and equality of ranges and views inside containers
from dataclasses import dataclass

print([] * 2**60, () * 10**12, "" * 2**40)
x = []
x *= 2**60
print(x, [1] * -5, [1, 2] * 2, (1,) * 3)
for v in [[1], (1,)]:
    try:
        print(len(v * 2**60))
    except MemoryError:
        print("MemoryError")


def nested(n):
    l = []
    while n > 0:
        l = [l]
        n -= 1
    return l


def tell(f):
    try:
        f()
        print("done")
    except RecursionError:
        print("RecursionError")


deep = nested(300000)
twin = nested(300000)
tell(lambda: repr(deep))
tell(lambda: deep == twin)
tell(lambda: deep < twin)
tell(lambda: repr(nested(100)))
a = []
a.append(a)
b = []
b.append(b)
tell(lambda: a == b)
print(a, nested(3))

print([range(3)] == [range(3)], (range(0),) == (range(5, 1),), [range(3)] == [range(4)], [range(2)] == [[0, 1]])
d = {1: 2}
print([d.keys()] == [{1: 3}.keys()], [d.items()] == [{1: 3}.items()], [d.keys()] == [{1}])


@dataclass(order=True)
class P:
    x: int
    y: int = 0


class Q(P):
    pass


print(Q(1) < Q(2), Q(1, 2) >= Q(1, 1), sorted([Q(3), Q(1)])[0].x)
try:
    print(Q(1) < P(2))
except TypeError as e:
    print(e)
