# error: 13:1: functools.total_ordering of a class below one that is not of this module is not supported yet: the orders it has are not known here
# snakehead: mode=python
import fractions
from functools import total_ordering


class Own:
    def __init__(self, v):
        self.v = v


@total_ordering
class A(fractions.Fraction):
    def __lt__(self, o):
        return False
