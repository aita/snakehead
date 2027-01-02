# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A generator that returns a value on one path and reaches its end on another: what `yield from` gives is None there."""


def g(i):
    if i > 3:
        return "pair"
    yield i


def through(i):
    r = yield from g(i)
    print("gave", r)


def always(i):
    yield i
    return i + 1


def twice(i):
    r = yield from always(i)
    print(r + 1)


print(list(through(1)), list(through(5)), list(twice(3)))
