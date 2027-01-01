# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An index of two kinds that is made two (Semantic.Apart), where it stands in a class's body, a guard, a default of a lambda or a text.
class Pair(object):
    def __getitem__(self, i):
        if isinstance(i, tuple):
            return "pair"
        return i


p = Pair()


class Body(object):
    x = p[2] + 1
    y = p[1, 1]


def matched(m, x):
    match x:
        case 1 if m[0] == 0:
            return "zero"
        case _:
            return m[1, 1]


print(Body.x, Body.y, matched(p, 1), matched(p, 2))


print((lambda q=p[7]: q + 1)(), [p[i] + 1 for i in range(2)], f"{p[4] + 1}")
