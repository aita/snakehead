# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Generic methods of a standard module's class, called from dynamic code."""

import random


class Dice(random.Random):
    def roll(self, n):
        return self.sample(range(1, 7), n)

    def pick(self, xs):
        return self.choice(xs)


r = random.Random(3)
print(r.sample([1, 2, 3], 2), r.choice(["a", "b"]), r.random())
xs = [1, "two", 3.0, None]
r.shuffle(xs)
print(xs)
print(
    r.sample("abcdef", k=3),
    r.sample((1, 2, 3), 1),
    r.sample(population=range(100), k=4),
)
d = Dice(5)
print(d.roll(3), d.pick([7, 8, 9]))
f = r.choice
print(f([1, 2, 3]), getattr(r, "choice")(["x"]), hasattr(r, "shuffle"))
try:
    r.sample([1, 2], 5)
except ValueError as e:
    print(e)
try:
    r.sample([1, 2])
except TypeError as e:
    print("TypeError")
for g in [r, d]:
    print(g.sample([1, 2, 3, 4], 2))


def weighted(xs, w):
    return r.choices(xs, w, k=2)


print(r.choices([1, 2, 3], k=3), r.choices([1, 2, 3], cum_weights=[1, 2, 9], k=4))
print(weighted([5, 6], [0.5, 1.5]), weighted([5, 6], None))
