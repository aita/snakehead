# SPDX-License-Identifier: MIT
# snakehead: mode=python
# `and` and `or` mixed in dynamic code give an operand, each evaluated only where it is asked for


def told(name, v):
    print(name, end=" ")
    return v


def both(a, b, c):
    return told("a", a) and told("b", b) or told("c", c)


def either(a, b, c):
    return (told("a", a) or told("b", b)) and told("c", c)


def nested(a, b, c, d):
    x = a and b or c and d
    y = (a or b) and (c or d) or not a
    z = [a and b or c, (a and b or c) and d or a][1]
    return x, y, z


def kind(o):
    return callable(o) and not isinstance(o, int) or isinstance(o, str)


for a in [0, "x"]:
    for b in [None, 2.5]:
        for c in ["", [1]]:
            print(both(a, b, c), either(a, b, c), nested(a, b, c, 7))
print(kind("a"), kind(1), kind(kind))
