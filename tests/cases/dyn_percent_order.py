# SPDX-License-Identifier: MIT
# snakehead: mode=python
# tests/cases/percent_order.py without hints
g = 65
shown = 0


class A:
    def __init__(self, n):
        self.n = n

    def __str__(self):
        global g, shown
        g += 1
        shown += 1
        self.n += 1
        return f"P{self.n}"

    def __repr__(self):
        global g
        g += 10
        self.n += 10
        return f"R{self.n}"


a = A(0)
b = A(1)
print("%s %s %s" % (a, g, [b]))
print("%s %s %d" % (a, g, g))
print("%s %d" % (a, a.n))
print("%s %s" % (a, a.n))
print("%s%% %r %s" % (a, b, g))
print("%5s|%-5.2s|%s" % (a, b, g + 1))
print("%100s %s" % (a, g))
print("%.100s %s" % (a, g))
print("%+s %05s %s" % (a, b, g))
print("%s %s %s" % (a, b, a))
print("%s %x %s" % (g, g, a))
t = (a, g, b)
print("%s %s %s" % t, g)
print("%s %*d %s" % (a, 5, g, g))
fmt = "%s %s"
print("%r" % (a,) + "%s" % (g,), "%s" % a, g)
print("%s: %s" % ([a, b], g), shown)


def f(x, y):
    print("%a %s" % (x, y), "%r %5s" % (y, x), "%s %s" % (x, [x, y]), "%.1s%s" % (x, None))


f("é", 2)
f(2.5, {"a": (1, "b")})
f(b"x", True)
f((1, 2), "z")
