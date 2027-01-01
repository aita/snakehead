# SPDX-License-Identifier: MIT
import derive_api
from derive_api import Shape


class Star(Shape):
    kind = "star"
    sides = 5
    made = 0

    def __init__(self, name, size, points=5):
        self.points = points
        super().__init__(name, size=size)
        Star.made += 1
        self.__secret = size * 3

    def area(self):
        return super().area() * self.points

    def label(self, prefix="a", *, end="."):
        return "*" + super().label(prefix, end=end) + str(self.secret())

    def secret(self):
        return self.__secret

    @property
    def double(self):
        return self.size * 2

    @double.setter
    def double(self, v):
        self.size = v // 2

    @classmethod
    def small(cls, name):
        return cls(name, 1)

    @staticmethod
    def about():
        return "about stars"


class Nova(Star):
    kind = "nova"

    def area(self):
        inner = [super(Nova, self).area() for _ in range(2)]
        return sum(inner)

    def __str__(self):
        return "nova " + super().__str__()


class Tile(derive_api.Square):
    pass


class Text(Shape):
    def __str__(self):
        return "text:" + self.name

    def __len__(self):
        return self.size

    def __getitem__(self, i):
        return self.name[i]

    def __add__(self, other):
        return Text(self.name + other.name, self.size + other.size)

    def __eq__(self, other):
        return isinstance(other, Text) and self.name == other.name

    def __hash__(self):
        return hash(self.name)

    def __call__(self, x):
        return x * self.size

    def __iter__(self):
        yield self.name
        yield self.size

    def __contains__(self, x):
        return x in self.name


def main():
    s = Star("s", 2)
    print(derive_api.show(s))
    print(s.area(), s.twice, s.scaled(3), s.double, s.about(), Star.about(), s.unit(), s.parts(4))
    s.double = 20
    print(s.size, s.area(), Star.made, s.made, s.sides, Star.kind)
    t = Star.small("t")
    print(type(t).__name__, t.points, t.name, Star.made)
    n = Nova("n", 3, points=2)
    print(derive_api.show(n), str(n), isinstance(n, Star), isinstance(n, Shape), issubclass(Nova, Star), issubclass(Nova, Shape))
    n.extra = [1, 2]
    n.extra.append(3)
    print(n.extra, hasattr(n, "nothing"), getattr(n, "nothing", None), hasattr(s, "extra"))
    q = Tile("q", 4)
    print(q.area(), derive_api.show(q), isinstance(q, derive_api.Square), type(q) is Tile, type(q) is derive_api.Square)
    x = Text("ab", 2)
    y = x + Text("cd", 5)
    print(len(y), y[1], y.name, y == Text("abcd", 0), y != x, hash(x) == hash("ab"), y(3), list(y), "c" in y, str(y), f"{y}", {x: 1}[Text("ab", 9)])
    print(derive_api.made(lambda name: Star(name, 2)), derive_api.made(lambda name: Tile(name)))
    print(Star.__name__, Star, repr(Star.area).split(" at ")[0])
    try:
        s.nothing
    except AttributeError as e:
        print(e)
    try:
        Star()
    except TypeError as e:
        print(e)
    for o in (s, n, q, x):
        derive_api.add(o)

    class Local(Shape):
        def area(self):
            return 7.5

    print(derive_api.show(Local("local")))
