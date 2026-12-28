# error: 6:16: Fraction cannot derive from itself
# snakehead: dynamic
from fractions import Fraction


class Fraction(Fraction):
    def twice(self):
        return self + self

print(Fraction(1).twice())
