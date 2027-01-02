# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Objects of the program that do come to argparse and copy: as a type, a default, a file; through lists and
what functions give back. What the module's code does with them by names is as in CPython, whatever types the rest of the program has."""
import argparse
import copy


class Size:
    def __init__(self, text, unit=None):
        self.name = text
        self.dest = unit
        self.choices = [text]

    def __repr__(self):
        return "Size(%r, %r)" % (self.name, self.dest)

    def format(self, x):
        self.name = x
        return self

    def __contains__(self, x):
        return x in ("a", "b")

    def __iter__(self):
        return iter(["a", "b"])


class Out:
    def __init__(self):
        self.text = ""
        self.n = 0

    def write(self, s):
        self.text += s
        self.n += 1

    def flush(self):
        self.n += 100


class Alone:
    """Nothing of it comes to a library."""

    def __init__(self, name, default):
        self.name = name
        self.default = default

    def add(self, x):
        self.default += x
        return self.default


def size(text):
    return Size(text, len(text))


def even(text):
    n = int(text)
    if n % 2:
        raise argparse.ArgumentTypeError("%r is odd" % text)
    return n


def parser(out):
    p = argparse.ArgumentParser(prog="p", description="About it.", exit_on_error=False)
    p.add_argument("first", type=size)
    p.add_argument("--size", type=size, default=Size("none"), help="a size")
    p.add_argument("--keep", action="append")
    p.add_argument("--even", type=even, default="4")
    p.add_argument("--one", choices=Size("x"))
    p.add_argument("--many", nargs="*", type=size, default=[Size("m")])
    p.print_usage(out)
    return p


out = Out()
p = parser(out)
args = p.parse_args(["a", "--keep", "k1", "--keep", "k2", "--one", "b"])
print(args.first, args.size, args.keep, args.even, args.one, args.many)
args = p.parse_args(["abc", "--size", "big", "--many", "x", "yy", "--even", "6"])
print(args.first.dest + 1, args.size.name, args.keep, args.even / 4, [m.dest for m in args.many])
args.first.format(3)
print(args.first, args.first.name + 1)
for bad in (["a", "--even", "3"], ["a", "--one", "z"]):
    try:
        p.parse_args(bad)
    except argparse.ArgumentError as e:
        print("error:", e)
print(out.text.split()[:2], out.n)
a = Alone("x", 2)
print(a.add(3), a.add(4), a.name, a.default)
s = Size("deep", Size("inner", [1, 2]))
c = copy.copy(s)
d = copy.deepcopy(s)
s.dest.dest.append(3)
s.dest.name = 5
print(c, d, c.dest is s.dest, d.dest is s.dest, c.name is s.name)
