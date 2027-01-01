# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""*args and **kwargs without hints: the one type of what the calls give."""
def f(*args):
    t = 0
    for a in args:
        t += a
    return t


def g(**kw):
    t = 0
    for k, v in kw.items():
        t += v
    print(sorted(kw), len(kw))
    return t


def h(a, *rest, sep="-", **kw):
    print(a, rest, sep, kw)


print(f(1, 2, 3), f())
print(g(a=1, b=2), g())
h(1, "x", "y", sep="+", q=2)
h(2)
