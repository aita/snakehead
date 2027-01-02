# snakehead: mode=python
"""== and != of an object and None in untyped code call the object's own __eq__ and __ne__, on
either side of the operator."""
from typing import Any


class Eq:
    def __eq__(self, o: Any) -> bool:
        return o is None


class Below(Eq):
    pass


class Plain:
    pass


class Adds(Plain):
    def __eq__(self, o: Any) -> bool:
        return o is None


class Ne:
    def __ne__(self, o: Any) -> bool:
        return False


def f(c):
    print(c == None, None == c, c != None, None != c)


for c in [None, Eq(), Below(), Plain(), Adds(), Ne(), 0, "", []]:
    f(c)
