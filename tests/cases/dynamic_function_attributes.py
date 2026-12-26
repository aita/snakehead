# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A def of the module that is a class's attribute is a method of it: __init__, and what super() finds
def start(self):
    self.n = 1


def other(self):
    return "other"


class A:
    __init__ = start

    def run(self):
        return "A.run"


class B(A):
    run = other


class C(B):
    def run(self):
        return super().run() + "!"


print(A().n, A().run(), B().run(), C().run())
