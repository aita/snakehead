# snakehead: mode=python
"""An Enum made by a call, Enum("E", names), and the values that auto() gives a StrEnum."""

import enum
from enum import Enum, IntEnum, StrEnum, auto

Thing = Enum("Thing", [])
Colour = Enum("Colour", "RED, GREEN BLUE")
Size = IntEnum("Size", ("small", "large"), start=0)
Word = StrEnum("Word", ["Yes", "No"])
Pair = enum.Enum("Pair", [("a", 1), ("b", "two"), ("c", 1)])
Mapped = Enum("Mapped", {"x": (1, 2), "y": None})
Named = Enum("Named", names=["one"], start=7)


class Loud(Enum):
    def shout(self):
        return self.name.upper() + "!"


Animal = Loud("Animal", "ant bee")


class Tag(StrEnum):
    First = auto()
    second = "2"
    THIRD = auto()


print(list(Thing), len(Thing))
print(list(Colour), len(Colour), Colour.GREEN, Colour(3), Colour["RED"].value, Colour.RED is Colour(1))
print(list(Size), Size.large + 1, sorted([Size.large, Size.small]))
print(list(Word), Word.Yes == "yes", Word("no"))
print(list(Pair), Pair.c, Pair("two"), Pair.c is Pair.a)
print(list(Mapped), Mapped((1, 2)), list(Named), Colour.__name__)
print(Animal.bee.shout(), list(Animal), isinstance(Animal.ant, Loud), {Colour.RED: 1}[Colour.RED])
print(list(Tag), Tag.First, Tag.THIRD.value)
try:
    Colour(9)
except ValueError as e:
    print(e)
