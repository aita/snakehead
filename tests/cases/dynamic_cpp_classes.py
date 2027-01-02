# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Classes of dynamic code through the C++ path (docs/design/microcontroller.md 9.8, stage 3):
# fields, methods and class attributes by name, attributes set after __init__, bound methods,
# keyword arguments and defaults, the operators' dunder methods, and CPython's errors.


class Money:
    rate = 1

    def __init__(self, cents, cur="EUR"):
        self.cents = cents
        self.cur = cur

    def __add__(self, other):
        if isinstance(other, int):
            return Money(self.cents + other, self.cur)
        return Money(self.cents + other.cents, self.cur)

    def __radd__(self, other):
        return Money(self.cents + other, self.cur)

    def __sub__(self, other):
        return Money(self.cents - other.cents, self.cur)

    def __neg__(self):
        return Money(-self.cents, self.cur)

    def __eq__(self, other):
        return isinstance(other, Money) and self.cents == other.cents and self.cur == other.cur

    def __lt__(self, other):
        return self.cents < other.cents

    def __hash__(self):
        return hash((self.cents, self.cur))

    def __repr__(self):
        return "Money(" + str(self.cents) + ", " + repr(self.cur) + ")"

    def __str__(self):
        return str(self.cents // 100) + "." + str(self.cents % 100).zfill(2) + " " + self.cur

    def scaled(self, k, *, rounding="down"):
        v = self.cents * k * self.rate
        return Money(int(v) if rounding == "down" else int(v + 0.5), self.cur)


class Bag:
    def __init__(self):
        self.items = []

    def add(self, x, times=1):
        while times > 0:
            self.items.append(x)
            times -= 1
        return self

    def __len__(self):
        return len(self.items)

    def __contains__(self, x):
        return x in self.items

    def __getitem__(self, i):
        return self.items[i]

    def __setitem__(self, i, v):
        self.items[i] = v

    def __delitem__(self, i):
        del self.items[i]

    def __call__(self, x):
        return self.items.count(x)


class Empty:
    def __bool__(self):
        return False


class Shape:
    sides = 0
    name = "shape"

    def __init__(self, size):
        self.size = size

    def describe(self):
        return self.name + " of " + str(self.sides) + " sides, size " + str(self.size)

    def area(self):
        return 0

    def __repr__(self):
        return type(self).__name__ + "(" + str(self.size) + ")"


class Square(Shape):
    sides = 4
    name = "square"

    def area(self):
        return self.size * self.size


def money():
    a = Money(150)
    b = Money(275, "EUR")
    print(a + b, a + 5, 5 + a, b - a, -a)
    print(repr(a + b), [a, b], str(a), f"{a}")
    print(a == Money(150), a != Money(150), a == b, a != b, a < b, b > a, a == 1)
    print(sorted([b, a, Money(1)]), max(a, b), min([b, a]))
    seen = {a: "a", b: "b"}
    print(seen[Money(150)], Money(275) in seen, len({a, Money(150), b}))
    print(a.scaled(3), a.scaled(1.5), a.scaled(1.5, rounding="up"), a.scaled(k=2))
    try:
        a.scaled()
    except TypeError as e:
        print("TE", e)
    try:
        a.scaled(1, 2)
    except TypeError as e:
        print("TE", e)
    try:
        a.scaled(1, mode="x")
    except TypeError as e:
        print("TE", e)
    try:
        a.scaled(1, k=2)
    except TypeError as e:
        print("TE", e)
    try:
        print(a < 3)
    except AttributeError as e:
        print("AE", e)


def bags():
    g = Bag()
    g.add("x").add("y", times=2).add("z", 1)
    h = Bag()
    print(len(g), "y" in g, "q" in g, g[0], g[-1], g("y"), bool(g), bool(h))
    g[1] = "w"
    del g[0]
    print(g.items, len(g))
    e = Empty()
    if e:
        print("empty is true")
    else:
        print("empty is false")
    print(not e, not g)


def shapes():
    for s in [Shape(1), Square(3)]:
        print(s.describe(), s.area(), s.sides, s.name)
    sq = Square(2)
    m = sq.area
    print(m(), m)
    sq.size = 5
    print(m(), sq.describe())
    sq.color = "red"
    sq.size = sq.size + 1
    print(sq.color, sq.size, getattr(sq, "color"), getattr(sq, "nope", "dflt"), hasattr(sq, "color"), hasattr(sq, "nope"))
    setattr(sq, "weight", 9)
    print(sq.weight, hasattr(sq, "area"), getattr(sq, "sides"))
    try:
        print(Shape(1).color)
    except AttributeError as e:
        print("AE", e)
    try:
        sq.missing()
    except AttributeError as e:
        print("AE", e)
    try:
        sq.area(1)
    except TypeError as e:
        print("TE", e)
    try:
        sq()
    except TypeError as e:
        print("TE", e)
    try:
        len(sq)
    except TypeError as e:
        print("TE", e)


if __name__ == "__main__":
    money()
    bags()
    shapes()
