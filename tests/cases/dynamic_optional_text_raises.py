# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The text of an object that may be None, or beside a str, where its __repr__ raises an exception of the program's."""


class Bad(Exception):
    pass


class C:
    def __init__(self, v):
        self.v = v

    def __repr__(self):
        if self.v > 5:
            raise Bad("v")
        return "c" + str(self.v)


def f(n):
    p = C(n)
    x = p if n else None
    return f"{x}"


print(f(1), f(0))


def g(n):
    x = C(n) if n else None
    print(x)
    print(str(x), repr(x), "%s" % x, "{}".format(x))
    y = C(n) if n else "no"
    print(f"{y}", y, str(y))


g(1)
g(0)
for h in (f, g):
    try:
        h(7)
    except Bad as e:
        print("Bad", e)
