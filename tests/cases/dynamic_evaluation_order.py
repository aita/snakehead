# snakehead: mode=python
"""What a call without hints evaluates first: the defaults of an override, a list spread before keywords that
change it, the arguments beside a generator expression."""

class Square:
    def __init__(self, n):
        self.n = n

    def label(self, sep="=", end="."):
        return "sq" + sep + str(self.n) + end


class Tile(Square):
    def label(self, sep="~", end="!"):
        return "tile" + sep + str(self.n) + end


def show(s):
    print(s.label(), s.label(":"), s.label(end="?"))


for s in [Square(1), Tile(2)]:
    show(s)
    print(s.label())


def grow(xs, x):
    xs.append(x)
    return "g" + x


def only(*a, start="", end=""):
    return start + ",".join(a) + end


def ended(first, *a, end=""):
    return first + ",".join(a) + end


names = ["a", "b"]
print(only(*names, end=grow(names, "p")), names)
print(ended("x", *names, end=grow(names, "q")), names)
print(only(*names, grow(names, "r")), names)


class Row:
    def __init__(self, *cells, last=""):
        self.cells = list(cells) + [last]


class Wide(Row):
    def __init__(self, names):
        super().__init__(*names, last=grow(names, "s"))


names = ["a"]
print(Wide(names).cells, Row(*names, last=grow(names, "t")).cells)


def tr(n, x):
    print("tr", n, end="; ")
    return x


def gen(n):
    for i in range(n):
        print("gen", i, end="; ")
        yield i


class Bag:
    def __iter__(self):
        print("yield", end="; ")
        yield 1


b = Bag()
print(max(gen(2), default=tr(1, 9)))
print(max(b, default=tr(2, 9)))
print(sum(b, tr(3, 1)), sum(gen(2), start=tr(4, 1)))
print(sum((x * y for x in b for y in b), tr(5, 1)))
print(max((x for x in b), default=tr(6, 1)))
print(sorted(b, reverse=bool(tr(7, 1))), sorted(gen(2), key=lambda x: -x, reverse=tr(8, 1)))
print(list(enumerate(b, tr(9, 1))))
