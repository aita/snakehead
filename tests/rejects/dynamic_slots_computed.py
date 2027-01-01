# error: 9:17: __slots__ takes a tuple or a list of names written out, or one name
# snakehead: mode=python
"""__slots__ whose names are not written in the class."""

names = ("a", "b")


class S:
    __slots__ = names

    def __init__(self, a):
        self.a = a


print(S(1).a, S("x").a)
