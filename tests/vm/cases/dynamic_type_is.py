# SPDX-License-Identifier: MIT
# snakehead: mode=python
# type(x) is T, T a variable that holds a type or a class of the program: the types compared, not
# their names.
class P:
    pass


class Q:
    pass


def same(x, T):
    return type(x) is T


T = int
p = P()
print(same(5, int), same("a", int), same(p, P), same(p, Q))
print(type(p) is P, type(p) is not P, type(p) == Q, type(p) != Q)
print(type(5) is T, type("a") is T, type(p) is T, type(5) is int, type([]) is list)
