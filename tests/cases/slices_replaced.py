# SPDX-License-Identifier: MIT
# A slice replaced by another list and by the list itself.
import random


def check(xs: list[int], lo: int, hi: int, vs: list[int]) -> list[int]:
    ys = xs[:]
    ys[lo:hi] = vs
    return ys


random.seed(3)

for i in range(60):
    xs = [random.randrange(9) for _ in range(random.randrange(12))]
    vs = [random.randrange(100, 109) for _ in range(random.randrange(9))]
    lo = random.choice([0, 1, 3, -2, 20])
    hi = random.choice([0, 2, 5, -1, 20])
    print(check(xs, lo, hi, vs))
    xs[lo:hi] = xs
    print(xs)
    xs[lo:] = []
    print(xs)
a = [1, 2, 3, 4]
a[::2] = [9, 9]
a[1:1] = a
print(a)
