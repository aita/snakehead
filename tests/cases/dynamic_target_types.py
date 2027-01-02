# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Names bound in a tuple of targets or by a for, whose later values give them their type; a class's numbers read by its name.


class Kind(object):
    NONE = 0
    SOME = 1
    HALF = 0.5
    TEXT = "text"


class Late(object):
    COUNT = 0


class Shape:
    def __init__(self, name):
        self.name = name
        self.kind = Kind.NONE
        self.next = None

    def grow(self):
        self.kind = Kind.SOME
        return self.kind != Kind.NONE


class Round(Shape):
    def __init__(self, name):
        super().__init__(name)
        self.kind = Kind.NONE


def chain(n):
    prev, first, last = None, None, None
    for i in range(n):
        s = Round(str(i)) if i % 2 else Shape(str(i))
        if prev is not None:
            prev.next = s
        if i == 0:
            first = s
        last = s
        prev = s
    if first is not None:
        first.grow()
        print(first.name, first.kind, last.name, last.kind, first is last, first.next and first.next.name)
    else:
        print(first, last)
    try:
        last.grow()
    except AttributeError as e:
        print(e)


def two_types(n):
    a, b = None, None
    if n:
        a = Shape("a")
        b = "text"
    print(a if a is None else a.name, b)
    a = 3
    print(a, b)


def captured():
    x, y = None, None

    def get():
        return x, y

    x = Shape("x")
    print(get()[0].name, get()[1])
    y = Round("y")
    print(get()[1].name)


top, other = None, None


def of_module():
    global top, other
    top, other = Shape("top"), Round("other")
    print(top.name, other.name)


def swapped():
    a, b = None, None
    a, b = Shape("a"), Round("b")
    a, b = b, a
    print(a.name, b.name, type(a).__name__)
    (a, b), c = (b, a), None
    print(a.name, b.name, c)
    for a, (b, c) in [(Shape("p"), (1, None))]:
        pass
    print(a.name, b, c)


def numbers():
    print(Kind.NONE == 0, Kind.HALF + Kind.SOME, Kind.TEXT, Kind.SOME is Kind.SOME, type(Kind.HALF).__name__)
    Late.COUNT += 1
    print(Late.COUNT, Late().COUNT)
    Late.COUNT = 2.5
    print(Late.COUNT)
    Late.COUNT = "done"
    print(Late.COUNT, Late().COUNT)


def items(shapes):
    for s in shapes:
        s.grow()
    for s in list(shapes):
        print(s.name, end=" ")
    for s in dict.fromkeys(["k"]):
        print(s)
    for t in (x for x in shapes):
        t.kind += 1
        print(t.kind)


chain(0)
chain(1)
chain(4)
two_types(0)
two_types(1)
captured()
of_module()
swapped()
numbers()
items([Shape("1"), Round("2")])
