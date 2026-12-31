# SPDX-License-Identifier: MIT
# Functions called out of a table that nothing stores into and that goes nowhere, with `*args` and its closures: the
# items of one entry go to its own function alone. No hints (flow_test.py):
# holds: smooth n = int
# holds: smooth make = type
# holds: smooth g = Grid,Loud
# holds: scale x = float
# holds: scale by = int
# holds: words text = str
# holds: words sep = str
# holds: count loops = int
# holds: count text = str
# holds: apart x = int
# holds: apart y = str
# holds: main kept = tuple
# holds: at_end got = int,str,tuple


class Grid:
    def __init__(self, n):
        self.cells = [0.5] * n


class Loud(Grid):
    pass


def smooth(loops, n, make):
    g = make(n)
    for i in range(1, n - 1):
        g.cells[i] = (g.cells[i - 1] + g.cells[i + 1]) / 2
    return g.cells[n // 2] * loops


def scale(loops, x, by):
    return x * by + loops


def words(loops, text, sep):
    return text.split(sep) * loops


def count(loops, text):
    return loops * len(text)


def apart(x, y):
    return y * x


TABLE = {
    "smooth": (smooth, 9, Grid),
    "loud": (smooth, 9, Loud),
    "scale": (scale, 1.5, 2),
    "words": (words, "a b c", " "),
    "count": (count, "abc"),
}


class Runner:
    def __init__(self, loops):
        self.loops = loops

    def now(self, name, func, *args):
        return name, func(self.loops, *args)

    def later(self, name, func, *args, **kwargs):
        def task(loops):
            return func(loops, *args)

        return name, task(self.loops)


class Options:
    def __init__(self):
        self.only = None
        self.loops = 2


def main():
    args = Options()
    runner = Runner(args.loops)
    for name in sorted(TABLE):
        args = TABLE[name]
        kept = args
        print(runner.now(name, *args), runner.later(name, *args), len(kept))


# (as many as it takes, or a TypeError that nothing of the function runs in)
def fits(*args):
    try:
        return apart(*args)
    except TypeError:
        return None


# a value that the end of a loop leads to again, and one that a jump keeps
def at_end(items):
    got = 0
    out = []
    for x in items:
        out.append(got)
        got = str(x)
        out.append(got)
        if x == 2:
            continue
        got = (x, x)
    return out, got


main()
print(fits(2, "ab"), fits("ab"), fits(None, None, None))
print(at_end([1, 2, 3]))
