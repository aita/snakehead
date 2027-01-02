# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class attribute that hides a base's method, static method or class method, read on the class and on an object."""


def other(self):
    return "other", type(self).__name__


class A:
    def run(self):
        return "A.run"

    @staticmethod
    def sm(x=0):
        return "A.sm", x

    @classmethod
    def cm(cls):
        return "A.cm", cls.__name__


class B(A):
    sm = 5
    run = other


class C(B):
    def run(self):
        return "C.run"


print(A.sm(1), A.cm(), A().run())
print(B.sm, B().sm, B().run())
print(C().run())
try:
    print(B.sm(2))
except TypeError as e:
    print(e)
try:
    print(A.cm())
except TypeError as e:
    print(e)
try:
    print(A().cm())
except TypeError as e:
    print(e)
