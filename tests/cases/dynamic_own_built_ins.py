# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""max = max: the built-in, before the statement and after it; and one kept under another name."""

max = max
len = len


def f(xs):
    return max(xs), len(xs), range(2)


range = range
print(f([1, 2]), max(3, 4), max is max)


g = max
h = min
s = sorted
l = len
print(
    g(3, 5),
    h(3, 5),
    g([1, 2]),
    g(1, 2, 3),
    g([], default=4),
    g("a", "bb", key=len),
    h(*[3, 1]),
    s([2, 1], reverse=True),
    l("ab"),
)


def call(fn, *a):
    return fn(*a)


print(call(g, 1, 2), call(h, [4, 2]), call(l, [1]))
