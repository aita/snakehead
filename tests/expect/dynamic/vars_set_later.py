# snakehead: mode=python
# expect: vars() of a 'Dice', whose attributes are not all set in one order, is not supported in dynamic code yet
# expect-line: 26
"""A class below a standard one has a record of the order in which its fields are first set. An attribute set by a computed name
is not in the record: it may have come while __init__ ran, before fields of the class. So vars() says that it does not know."""
import random


class Dice(random.Random):
    def __init__(self):
        super().__init__(1)
        self.sides = 6


class Other:
    def __init__(self):
        self.sides = 1


def put(xs, name, v):
    for x in xs:
        setattr(x, name, v)


def names(o):
    return [k for k, v in vars(o).items()]


d = Dice()
put([d, Other()], "si" + "des", 8)
print(names(d))
put([d, Other()], "na" + "me", "d8")
print(d.name)
print(names(d))
