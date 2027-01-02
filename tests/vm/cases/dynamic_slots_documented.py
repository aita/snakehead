# snakehead: mode=python
# __slots__ after a docstring, and of a field that the class's body declares


class Base:
    """The class above."""

    __slots__ = ("line", "column")

    line: int
    column: int

    def __init__(self) -> None:
        self.line = 1


class Name(Base):
    """A name."""

    __slots__ = (
        "text",
    )

    def __init__(self, text) -> None:
        super().__init__()
        self.text = text


class Plain:
    __slots__ = ("a",)
    """not a docstring"""

    a: int


def show(o):
    try:
        print(o.column)
    except AttributeError as e:
        print(e)


n = Name("x")
print(n.text, n.line, n.__slots__, Base.__slots__)
show(n)
n.column = 5
show(n)
n = Name(3)
print(n.text)
p = Plain()
p.a = 2
print(p.a)
show(p)
