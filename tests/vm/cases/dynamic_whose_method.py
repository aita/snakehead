# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method that one class of the program and those below it have, called on objects of any kind, with defaults and with arguments that do not fit."""


class A:
    def go_on(self, x, y=2):
        return x + y

    def nothing_much(self):
        self.k = 1


class B(A):
    def go_on(self, x, y=3):
        return x * y


class H:
    def __init__(self, o):
        self.o = o


def call(h, *a):
    return h.o.go_on(4)


for o in [A(), B(), 1, None, "x", H(1)]:
    h = H(o)
    for f in (lambda: call(h), lambda: h.o.go_on(1, 5), lambda: h.o.go_on(1, 2, 3), lambda: h.o.go_on(), lambda: h.o.go_on("a", "b"), lambda: h.o.nothing_much()):
        try:
            print(f())
        except Exception as e:
            print(type(e).__name__, e)


# on a value whose type is known, and has no such method
def on_an_int():
    n = 5
    try:
        return n.go_on(1)
    except AttributeError as e:
        return str(e)


print(on_an_int())
