# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Format specs checked when they run, sum() of floats, ranges and methods compared, % with a list."""


class C:
    def __init__(self, v):
        self.v = v

    def m(self):
        return self.v


def tries(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


def spec(v, s):
    tries(lambda: format(v, s))


def main():
    for v, s in ((3, "s"), ("a", "d"), (3, "q"), (2.5, "d"), (2.5, "s"), ("a", ","), ("a", "+"),
                 ("a", "=5"), (3, ".2"),
                 (3, ".2d"), (True, "s"), (3, "10z"), ("a", "05"), (3, "c"), (1.5, "x"), (3, "_s"),
                 (3, ",x"), ("ab", ".1s"), (None, "5"), ([1], ">5"), (3, "<<<"), (1.5, "10.3f"),
                 (3, "#x"), ("a", "#"), (3, "+c"), (12345, ",d"), (3, "1.")):
        spec(v, s)
    tries(lambda: "{:d}".format(C("a").v))
    tries(lambda: "{:s}".format(C(3).v))
    x = 3
    tries(lambda: f"{x:s}")
    y = "a"
    tries(lambda: f"{C(y).v:d}")
    fs = [0.1] * 10
    print(sum(fs), sum([1e100, 1.0, -1e100]), sum([0.1, 0.2, 0.3], 1), sum([1, 2.5, 0.1, 0.2]), sum([0.1, 1, 0.2]), sum([], 0.5), sum(iter(fs)), sum([1e308, 1e308]), sum([True, 0.1, 0.2]))
    print(range(3) == range(0, 3), range(0, 5, 2) == range(0, 6, 2), range(3) != range(4), range(0) == range(1, 1), hash(range(3)) == hash(range(0, 3)), range(3) == [0, 1, 2], range(3) in [range(0, 3)])
    a = C(1)
    b = C(1)
    print(a.m == a.m, a.m == b.m, a.m is a.m, a.m != a.m, a.m in [a.m], len({a.m, a.m}), hash(a.m) == hash(a.m))
    xs = [1]
    print(xs.append == xs.append)
    tries(lambda: "%%" % [1])
    tries(lambda: "%%" % 1)
    tries(lambda: "%%" % (1,))
    tries(lambda: "%%" % ())
    tries(lambda: "%%" % {"a": 1})
    tries(lambda: "x" % [1])
    tries(lambda: "x" % C(1))
    tries(lambda: "%s" % [1])
    tries(lambda: "x" % "a")


main()
