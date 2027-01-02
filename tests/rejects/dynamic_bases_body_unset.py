# error: 6:5: big, which a statement of the body of A may leave without a value or takes away, is not supported yet in one of several bases
# SPDX-License-Identifier: MIT
# snakehead: mode=python
class A:
    n = 0
    if n > 3:
        big = True


class B:
    big = False


class D(A, B):
    pass


print(D.big)
