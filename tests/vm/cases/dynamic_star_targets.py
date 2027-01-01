# snakehead: mode=python
# Starred targets in dynamic code, and CPython's errors of them
def f(xs):
    a, *b = xs
    print(a, b)
    *c, d, e = xs
    print(c, d, e)


f([1, 2, 3])
f("abc")
f((1, "a", 2.5))
f([None, "b", 2.0])
f(range(4))
for h, *t in [(1, 2, 3), "xy"]:
    print(h, t)
try:
    f([1])
except ValueError as e:
    print(e)
try:
    f(5)
except TypeError as e:
    print(e)


def k():
    p, *q = 1, 2, "z"
    print(p, q)
    print(list(range(3)), tuple(range(2)), set(range(3)))


k()
