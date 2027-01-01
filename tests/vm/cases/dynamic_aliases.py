# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists that reach an Any through an iterator, `is` and id() of tuples, ** with an exponent known when it runs, and
a generator that returns a value: as CPython has them, whatever types are inferred."""

ys = [[1], [2]]


def first(it):
    return next(it)


print(first(iter("ab")))
r = first(iter(ys))
r.append(5)
print(ys)


def gen(zs):
    for z in zs:
        yield z


for it in [gen(ys), (y for y in ys), map(lambda y: y, ys), reversed(ys), iter("ab")]:
    v = first(it)
    if not isinstance(v, str):
        v.append(9)
print(ys)
for it in [zip(ys, ys), enumerate(ys), iter("ab")]:
    v = first(it)
    if not isinstance(v, str):
        v[1].append(7)
print(ys)

t = (1, 2)
u = t
print(t is u, id(t) == id(u), t is not u)


def same(a, b):
    return a is b


print(same(t, u))
w = [t, u]
print(w[0] is w[1], w[0] is t)

i = 7
j = -2
print(i**j)
e = 5
print(2**e)
x = 4
x **= -1
print(x)
print(pow(i, j), pow(2, e), pow(3, 4, 5))


def p(a, b):
    return a**b


print(p(2, 3), p(2, -3), 2**-1, 2**3)


def countdown(n):
    while n > 0:
        yield n
        n -= 1
    return "done"


def wrap():
    r = yield from countdown(2)
    print(r)
    yield "end"


for v in wrap():
    print(v)
