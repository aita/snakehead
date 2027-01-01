# error: 20:1: Cannot create a consistent method resolution order (MRO) for bases A, B (CPython: TypeError)
# SPDX-License-Identifier: MIT
# snakehead: mode=python
class A:
    pass


class B:
    pass


class C(A, B):
    pass


class D(B, A):
    pass


class E(C, D):
    pass
