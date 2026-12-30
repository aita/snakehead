# error: 16:10: A as a value is not supported yet: it is one of several bases of a class (docs/design/multiple-inheritance.md)
# SPDX-License-Identifier: MIT
# snakehead: dynamic
class A:
    pass


class B:
    pass


class D(A, B):
    pass


kinds = [A]
print(isinstance(D(), kinds[0]))
