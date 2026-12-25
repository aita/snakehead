# SPDX-License-Identifier: MIT
# A literal % format of only %s, %r and %a over a tuple display is compiled as an f-string by CPython 3.14: the text of a
# value is made before the next is read. Of any other format every value is read first.
g = 65
shown = 0


class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        global g, shown
        g += 1
        shown += 1
        self.n += 1
        return f"P{self.n}"

    def __repr__(self) -> str:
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
