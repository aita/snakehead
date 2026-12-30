# error: 16:1: setting A.n is not supported yet: A is one of several bases of a class (docs/design/multiple-inheritance.md)
# SPDX-License-Identifier: MIT
# snakehead: dynamic
class A:
    n = 1


class B:
    n = 2


class D(A, B):
    pass


A.n = 3
print(D().n)
