# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What parse_args() fills, an action of the program's own, a class whose attributes are stored by a computed name, o.__setattr__(), getattr(*a) and
# locals(): each reaches its own classes alone, and the others keep their types (docs/design/flow-types.md, 22).
# holds: total k = int
# holds: total t = int
# holds: both_of a = Options
# holds: both_of n = int
# holds: tone_of s = str
# holds: size_of z = int,str
# holds: named q = float
import argparse


def joined(*parts):
    return "".join(parts)


class Point:
    def __init__(self, x):
        self.x = x

    def total(self, k):
        t = self.x
        for _ in range(k):
            t += self.x
        return t


class Options:
    def __init__(self):
        self.n = 1
        self.tone = "low"


class Upper(argparse.Action):
    def __init__(self, option_strings, dest, **kwargs):
        super().__init__(option_strings, dest, **kwargs)

    def __call__(self, parser, namespace, values, option_string=None):
        setattr(namespace, self.dest, values.upper())


class Sizes:
    size = 1


class Rates:
    def __init__(self):
        self.rate = 0.5


def both_of(a):
    n = a.n
    return n + 1


def tone_of(a):
    s = a.tone
    return s


def size_of(c):
    z = c.size
    return z


def named(o):
    q = o.rate
    return sorted(locals()), q


p = argparse.ArgumentParser()
p.add_argument("--n", type=int)
p.add_argument("--loud", action=Upper)
options = Options()
p.parse_args(["--n", "3", "--loud", "yes"], namespace=options)
print(both_of(options), tone_of(options), options.loud)
print(Point(2).total(3), getattr(p, "parse_args")(["--n", "4"], Options()).n)
setattr(Sizes, joined("si", "ze"), "wide")
print(size_of(Sizes))
r = Rates()
r.__setattr__(joined("ra", "te"), 1.5)
print(named(r)[1], getattr(*(r, joined("ra", "te"))))
