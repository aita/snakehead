# error: 8:16: unknown name base
"""A comprehension in a class body does not see the class's names, but in its first iterable (CPython:
NameError)."""


class A:
    base = [1, 2]
    bad = [b * base[0] for b in base]


print(A.bad)
