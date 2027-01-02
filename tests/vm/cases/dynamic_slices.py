# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A slice replaced by a list, a tuple, a str and the list itself."""

import random


def check(xs, lo, hi, vs):
    ys = xs[:]
    ys[lo:hi] = vs
    return ys


random.seed(3)

for i in range(60):
    xs = [
        random.randrange(9) if random.random() < 0.7 else str(i)
        for _ in range(random.randrange(12))
    ]
    vs = [random.randrange(100, 109) for _ in range(random.randrange(9))]
    lo = random.choice([None, 0, 1, 3, -2, 20])
    hi = random.choice([None, 0, 2, 5, -1, 20])
    print(check(xs, lo, hi, vs), check(xs, lo, hi, tuple(vs)), check(xs, lo, hi, "ab"))
    xs[lo:hi] = xs
    print(xs)
    xs[lo:] = []
    print(xs)
a = [1, 2, 3, 4]
a[::2] = [9, 9]
a[1:1] = a
print(a)
