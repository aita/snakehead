# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""heapq of dynamic code over items of every kind, and comparisons that raise or change the heap."""

import heapq
import random

r = random.Random(1)


class P:
    def __init__(self, n, act=None):
        self.n = n
        self.act = act

    def __lt__(self, o):
        if self.act is not None:
            self.act()
        return self.n < o.n

    def __repr__(self):
        return f"P{self.n}"


def order(items, most=False):
    h = []
    for x in items:
        if most:
            heapq.heappush_max(h, x)
        else:
            heapq.heappush(h, x)
    first = list(h)
    heapify(items, most)
    out = []
    while h:
        out.append(heapq.heappop_max(h) if most else heapq.heappop(h))
    return first, items, out


def heapify(h, most):
    if most:
        heapq.heapify_max(h)
    else:
        heapq.heapify(h)


def push(h, x):
    heapq.heappush(h, x)


def numbers(n):
    return [r.randrange(40) for _ in range(n)]


kinds = [
    lambda n: n,
    str,
    lambda n: n / 3,
    lambda n: n if n % 2 else n / 2,
    lambda n: (n % 3, str(n)),
    lambda n: (n % 3, (n % 2, n / 7), "x"),
    lambda n: (n,) * (n % 4),
    lambda n: [n % 5, n],
    lambda n: n + 2**70 if n % 3 else n,
    lambda n: n % 2 == 0,
    lambda n: "é" + chr(200 + n * 300),
    lambda n: bytes([n, 3]),
    P,
    lambda n: (n % 2, P(n)),
]
for i, kind in enumerate(kinds):
    for most in (False, True):
        print(i, most, *order([kind(n) for n in numbers(17)], most))
print([len(order([kind(n) for n in numbers(300)])[2]) for kind in kinds])
nan = float("nan")
print(order([3.0, nan, 1.0, nan, 2.0, 0.5]))
for bad in ([3, 1, "a", 2], [(1, 2), (1, "x"), (0, 0)], [None, 1], [1, None, 0]):
    for most in (False, True):
        h = list(bad)
        try:
            heapify(h, most)
            print(h)
        except TypeError as e:
            print(h, e)
h = [P(n) for n in range(10)]
heapify(h, False)
last = P(-1)
last.act = lambda: h.pop() if len(h) == 11 else None
try:
    push(h, last)
except RuntimeError as e:
    print(e, h)
h = [1, 2, 3, 4, 5]
other = P(0, lambda: h.__setitem__(2, 9))
try:
    push(h, other)
except AttributeError as e:
    print(type(e).__name__, h[:5])
