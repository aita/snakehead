# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An override that takes more, in a *args without a hint that no call fills, is the method that a call finds."""


class A:
    def label(self, end="."):
        return "A" + end


class D(A):
    def label(self, end="?", *more):
        return "D" + end


def show(s):
    print(s.label())


show(A())
show(D())
