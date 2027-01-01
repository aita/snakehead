# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A local that is an Any by its values alone is unbound too before its first assignment.
class P:
    def __init__(self, x):
        self.x = x

    def add(self, v):
        return self


def attempt(f, *args):
    try:
        return f(*args)
    except Exception as e:
        return type(e).__name__


def f1(p0, p1):
    return (0, 7)


def f2(p0, p1):
    if (True or v0):
        try:
            v0 = (v0.add(p1), (p1 % 3))
        except Exception as e:
            print(type(e).__name__)
        try:
            v3 = p1.z
        except Exception as e:
            print(type(e).__name__)
    v3 += f1(2.0, p1)


print(attempt(f2, [1], 3))
