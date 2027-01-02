# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""functools.partial: what a call gives its function, by position and by keyword, and the errors of one that takes something else."""

import functools


def show(*args, **kwargs):
    return args, list(kwargs.items())


def three(a, b=2, *, c=3):
    return a, b, c


p = functools.partial(show, 1, 2, x=1, y=2)
print(p(), p(3), p(3, z=4), p(x=5), p(9, y=6, w=7), p(*range(3), **{"y": 0}))
print(functools.partial(p, 8, y="new", v=1)("last", x="x"))
print(
    functools.partial(three, 5)(),
    functools.partial(three, c=1)(4),
    functools.partial(three, b=7)(1, c=8),
)
print(
    functools.partial(show, *range(12), k=1)(
        *range(9), **{f"n{i}": i for i in range(5)}
    )
)
print(
    functools.partial(int, base=2)("101"),
    functools.partial(pow, 2)(10),
    functools.partial(max, 3, key=abs)(-5),
)
for f, args, kwargs in [
    (functools.partial(three), (), {}),
    (functools.partial(three, 1, 2), (3,), {}),
    (functools.partial(three, 1), (), {"a": 2}),
    (functools.partial(three, 1), (), {"d": 2}),
]:
    try:
        print(f(*args, **kwargs))
    except TypeError as e:
        print(e)


class Adder:
    def __init__(self, n):
        self.n = n

    def add(self, x, times=1):
        return self.n + x * times

    def __call__(self, x):
        return self.n - x


a = Adder(10)
print(
    functools.partial(a.add, times=3)(2),
    functools.partial(a)(1),
    functools.partial(Adder, 5)().n,
)
q = functools.partial(show)
q.keywords["added"] = 1
print(q(2), q.args, q.keywords, list(map(functools.partial(three, 0), [1, 2])))


def recursive(n, again=None):
    return n if n > 50 else functools.partial(recursive, n + 1)()


print(recursive(0))
