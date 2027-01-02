# error: 16:1: setting A.n so is not supported yet: A is one of several bases of a class (write A.n = ...)
# SPDX-License-Identifier: MIT
# snakehead: mode=python
class A:
    n = 1


class B:
    n = 2


class D(A, B):
    pass


A.n, other = 3, 4
print(D().n)
