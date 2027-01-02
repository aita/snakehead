# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes of several bases that another module reads."""
class A:
    def a(self):
        return "a"
class B:
    n = 1
    def b(self):
        return "b"
class D(B, A):
    pass
class Sub(D):
    pass
