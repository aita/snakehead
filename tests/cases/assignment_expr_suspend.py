# SPDX-License-Identifier: MIT
"""Assignment expressions around a yield: what is evaluated before the generator is suspended, and
what after it is resumed."""

from collections.abc import Generator


def g() -> Generator[int, int, None]:
    x = 1
    x = x + (x := 2) + (yield x) + x
    print("a", x)
    print((y := (yield 5)) + y, y)
    print(x, (x := 7), (yield x), x)
    if (z := (yield 6)) > 3 and z < 9:
        print("z", z)
    while (w := (yield 8)) < 3:
        print("w", w)
    print(w)
    print(x, (x := 3), (yield x), x, max(x, (x := 4) + (yield x)))
    x += (x := 5) + (yield x)
    xs = [1, 2, 3]
    i = 0
    xs[i] += (i := (yield i))
    print(xs, i, x)
    xs[i] = (i := (yield i))
    print(xs, i)


it = g()
print(next(it))
for v in (10, 20, 30, 4, 1, 9, 50, 60, 70, 2, 1):
    print(it.send(v))
try:
    it.send(9)
except StopIteration:
    print("end")
