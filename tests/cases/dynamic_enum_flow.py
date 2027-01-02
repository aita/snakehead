# snakehead: mode=python
"""An Enum's method under a decorator of the program's, and an Enum made by a call of one that has none: what reaches their functions."""
import enum


def twice(f):
    def inner(self, *more):
        return f(self, *more) * 2
    return inner


class Kind(enum.Enum):
    A = "a"
    B = "b"

    @twice
    def text(self, end="."):
        return self.value + end

    def plain(self):
        return self.name


def show(k):
    return k.text()


class Loud(enum.Enum):
    def shout(self, more=""):
        return self.name.upper() + more


Animal = Loud("Animal", "ant bee")
Plant = Loud("Plant", names=["oak"])


def heard(x):
    return x.shout("!")


print(show(Kind.A), Kind("b").text("?"), [k.text() for k in Kind], Kind.B.plain())
print(heard(Animal.bee), heard(Plant.oak), Animal["ant"].shout(), [a.shout() for a in Animal])
