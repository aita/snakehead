# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A tuple is one object wherever it is held, and an int beside a float stays an int."""

t = (1, 2)
xs = []
ys = ["a"]
xs.append(t)
ys.append(t)
print(xs[0] is ys[1], xs[0] is t)


def f(p):
    return p


print(f(t) is t, f("a"))
u = (1, [2])
u[1].append(u)
print(u)
for a, b in [t, (3, 4)]:
    print(a + b)


def two():
    return 1, 2


c, d = two()
print(c, d, two() == (1, 2))
print(
    (1 if 1 else 0.5),
    [1 if 1 else 0.5],
    (0 or 0.5),
    (1 or 0.5),
    (1 and 0.5),
    (2 if 0 else 0.5) * 2,
)


def give(a):
    return a


print(
    give(1 if 1 else 0.5),
    give(True if 1 else 3),
    (True if 1 else 3),
    max(1, 0.5),
    max([1, 0.5]),
    min((1, 2.5)),
    sorted([2, 0.5]),
)
i = 3
x = 0.5
print(
    i if i else x,
    max(i, x),
    min(i, x),
    i or x,
    x and i,
    [i, x],
    (i, x),
    {i: x, x: i},
    sum([i, x]),
    abs(i if i else x),
)
print(
    f"{i if i else x}",
    str(i if i else x),
    round(i if i else x),
    len((1, 2)),
    bool((1, 2)),
    len(give((1, 2))),
    len(("a",) + ("b",)),
)
g = lambda: i if i else x
print(
    g(), divmod(i, x), i**2, x**2, i**x, pow(i, 2), -i, +i, i.real, (i if i else x) == 3
)
