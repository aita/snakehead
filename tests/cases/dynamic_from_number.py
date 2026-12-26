# snakehead: dynamic
"""float.from_number: a float of a number, and never of a str."""

from fractions import Fraction


class Index:
    def __index__(self):
        return 5


class Float:
    def __float__(self):
        return 2.5


def says(*args):
    try:
        print(repr(float.from_number(*args)))
    except Exception as e:
        print(type(e).__name__ + ":", e)


for x in [1, True, 2.5, "1", b"1", None, [1], Index(), Float(), Fraction(1, 4), 10**400, 1 << 60, says]:
    says(x)
says()
says(1, 2)
make = float.from_number
print(make(3), hasattr(float, "from_number"), list(map(float.from_number, [1, 2])))
