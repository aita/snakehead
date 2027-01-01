# error: 17:5: deleting A.x is not supported yet: A is one of several bases of a class
# SPDX-License-Identifier: MIT
# snakehead: mode=python
class A:
    x = 1


class B:
    x = 2


class D(A, B):
    pass


print(D.x)
del A.x
print(D.x)
