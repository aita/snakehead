# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Powers of floats whose types are inferred: a complex number where CPython gives one."""
def root(x, n):
    return x ** (1 / n)
def iroot(x):
    x **= 0.5
    return x
print(root(4.0, 2), root(-8.0, 3), iroot(-4.0), iroot(9.0))
def norm(a, b):
    d = a * a + b * b
    return d ** 0.5
print(norm(3.0, 4.0))
def sd(xs):
    m = sum(xs) / len(xs)
    v = 0.0
    for x in xs:
        v += (x - m) ** 2
    return (v / len(xs)) ** 0.5
print(sd([1.0, 2.0, 4.0]))
r = [root(-2.0, k) for k in (2, 3)]
print(r, abs(r[0]))
def cube(x):
    return x ** 3.0, x ** 2.5 if x > 0 else 0.0, x ** 0.5
print(cube(2.0), cube(-2.0))
