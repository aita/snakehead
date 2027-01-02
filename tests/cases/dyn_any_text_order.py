# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Values whose class nothing tells: what is read after the text of one that stores
g = None
seen = []


class A:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        global g
        g = A(self.n + 1)
        return f"A{self.n}"


def show(x, y):
    print(x, g, y)
    print([x], g, sep="-")
    print(f"{x} {g} {y}", "%s %d %s" % (x, 1, g), "{} {}".format(x, g))


g = A(1)
for v in (A(5), 3, "s", [A(7)], None, 2.5):
    show(v, g)
seen.append(g)
seen.append("t")
print(seen[0], g, seen[1])
