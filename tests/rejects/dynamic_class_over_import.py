# error: 8:27: Fraction is both imported (line 3) and assigned at the module's top: not supported
# snakehead: mode=python
from fractions import Fraction


class Fraction(Fraction):
    def twice(self):
        return self + self

print(Fraction(1).twice())
