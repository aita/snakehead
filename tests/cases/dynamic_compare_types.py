# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""== and != of a class and an object ask the object, on either side."""


class C:
    def __eq__(self, o):
        return True

    def __ne__(self, o):
        return False


class A:
    pass


def f(a, b):
    return a == b, a != b, b == a, b != a


print(
    f(A, C()),
    f(int, C()),
    f(len, C()),
    f([1], C()),
    f(None, C()),
    f((1,), C()),
    f("a", C()),
    f({1: 2}, C()),
    f({1}, C()),
    f(1.5, C()),
    f(range(2), C()),
    f(b"a", C()),
)


class N:
    def __ne__(self, o):
        return False


def g(a, b):
    return a != b, b != a


print(g(N(), N), g(N(), 5), g(N, N), g(N, int), g(N(), None), g(N(), "a"), g(N(), [1]))


class N2:
    def __ne__(self, o):
        return False

    def __eq__(self, o):
        return True


class A2:
    pass


def h(a, b):
    return a != b, b != a, a == b, b == a


print(h(N2(), A2), h(N2(), int), h(A2, N2()))
