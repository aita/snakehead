# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A decorated function is known to its decorator by its own name."""

log = []


def logged(prefix="", *, times=1):
    def deco(f):
        def inner(*a, **k):
            for _ in range(times):
                log.append(f"{prefix}{f.__name__}{a}{sorted(k.items())}")
            return f(*a, **k)

        return inner

    return deco


registry = {}


def register(f):
    registry[f.__name__] = f
    print(f.__qualname__)
    return f


@logged("> ")
def add(a, b=2, *c, d=1):
    return a + b + sum(c) + d


@logged(times=2)
def neg(a):
    return -a


@register
def one():
    return 1


print(add(1), add(1, 5, 6, d=7), neg(4), one(), one.__name__, list(registry))
print(log)
try:
    neg()
except TypeError as e:
    print(e)
