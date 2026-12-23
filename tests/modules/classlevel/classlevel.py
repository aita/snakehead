"""Class methods inherited from a class of another module: `cls(...)` makes this module's classes,
and a static method overridden here is what the inherited ones call."""
import nodes
from nodes import Node


class Leaf(Node):
    def __init__(self, name: str, n: int = 5, extra: str = "e") -> None:
        super().__init__(name + extra, n * 2)

    @staticmethod
    def tag(n: int) -> str:
        return "[" + str(n) + "]"


class Bud(Leaf):
    def open(self) -> str:
        return "open " + self.name


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    @staticmethod
    def size(n: int) -> int:
        return n * 3

    @classmethod
    def label(cls, n: int) -> str:
        return cls.__name__ + str(n) + str(cls.size(n))

    @classmethod
    def of(cls, x: T) -> "Box[T]":
        return Box(x)

    def about(self) -> str:
        return self.label(self.size(1))


def main() -> None:
    for n in [Node.parse(" a "), Leaf.parse(" b"), Bud.parse("c "), Bud("d")]:
        print(n.show(), type(n).parse("z").show(), n.parse("y").show())
    print(nodes.Node.tag(4), nodes.Node.title(), nodes.Node.parse("q").show())
    print(Bud.named("e").twice().open(), Leaf.named("f").show())
    b = Box.of(4)
    print(Box[str].of("s").x + "t", b.x + 1, b.about(), Box[str].label(2), Box(2.5).about(), Box[str].size(2))


if __name__ == "__main__":
    main()
