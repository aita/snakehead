"""typing.Self: methods that give self or an object of its class, called on a subclass; class
methods, __enter__, properties, operators, fields, parameters, optionals and generators."""
from collections.abc import Iterator
from dataclasses import dataclass, replace
from types import TracebackType
from typing import Self


class Shape:
    def __init__(self, name: str = "shape") -> None:
        self.name = name
        self.scale = 1.0
        self.parent: Self | None = None

    def set_scale(self, scale: float) -> Self:
        self.scale = scale
        return self

    def renamed(self, name: str) -> Self:
        self.name = name
        return self.set_scale(self.scale * 2)

    @classmethod
    def make(cls, name: str) -> Self:
        made = cls(name)
        made.scale = 0.5
        return made

    def bigger(self, other: Self) -> Self:
        if other.scale > self.scale:
            return other
        return self

    def find(self, name: str) -> Self | None:
        return self if self.name == name else None

    @property
    def me(self) -> Self:
        return self

    def under(self, parent: Self) -> Self:
        self.parent = parent
        return self

    def chain(self) -> Iterator[Self]:
        node: Self | None = self
        while node is not None:
            yield node
            node = node.parent

    def twins(self) -> list[Self]:
        return [self, self]

    def show(self) -> str:
        return f"{type(self).__name__}({self.name}, {self.scale})"


class Circle(Shape):
    def __init__(self, name: str = "circle") -> None:
        super().__init__(name)
        self.radius = 1

    def set_radius(self, r: int) -> Self:
        self.radius = r
        return self

    def set_scale(self, scale: float) -> Self:
        super().set_scale(scale + 1)
        self.radius += 1
        return self

    def grow(self) -> Self:
        return self.set_radius(self.radius + 1).set_scale(3.0).renamed("grown").set_radius(self.radius * 2)


class Dot(Circle):
    pass


class Resource:
    def __init__(self) -> None:
        self.log: list[str] = []

    def __enter__(self) -> Self:
        self.log.append("enter")
        return self

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> None:
        self.log.append("exit")


class File(Resource):
    def lines(self) -> Iterator[str]:
        with File() as inner:
            inner.write("in")
            yield inner.log[-1]
            yield str(len(inner.log))

    def write(self, s: str) -> int:
        self.log.append(s)
        return len(s)


@dataclass(frozen=True)
class Vec:
    x: int
    y: int

    def __add__(self, other: Self) -> Self:
        return replace(self, x=self.x + other.x, y=self.y + other.y)

    @classmethod
    def unit(cls) -> Self:
        return cls(1, 0)

    def times(self, k: int) -> Self:
        return replace(self, x=self.x * k)


@dataclass
class Tree:
    value: int
    left: Self | None = None
    right: Self | None = None

    def total(self) -> int:
        n = self.value
        if self.left is not None:
            n += self.left.total()
        if self.right is not None:
            n += self.right.total()
        return n

    def copy(self) -> Self:
        return type(self)(self.value, self.left, self.right)


def main() -> None:
    c = Circle().set_scale(2.0).set_radius(5)
    print(c.show(), c.radius, c.grow().radius, c.show())
    d = Dot.make("dot").set_radius(9)
    print(d.show(), d.radius, d.me.radius, type(d.renamed("x")).__name__)
    found = d.find("x")
    if found is not None:
        print(found.radius, found.show())
    print(d.find("nope") is None, d.bigger(Dot("big").set_scale(50.0)).radius)
    s: Shape = d
    print(s.set_scale(1.0).show(), s.me.show(), Shape.make("s").set_scale(4.0).show())
    a = Shape("a").under(Shape("b").under(Shape("c")))
    print([n.name for n in a.chain()], len(a.twins()))
    with File() as f:
        print(f.write("hello"))
    print(f.log)
    with File() as g, Resource() as h:
        g.write("x")
        h.log.append("y")
    print(g.log, h.log, [x for x in g.lines()])
    print(Vec.unit() + Vec(2, 3), Vec(1, 2).times(3))
    t = Tree(1, Tree(2), Tree(3, Tree(4)))
    print(t.total(), t.copy())


if __name__ == "__main__":
    main()
