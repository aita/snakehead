# SPDX-License-Identifier: MIT
# snakehead: mode=python
# divmod() of dynamic code: a Decimal's and a Fraction's method on either side, and the operands that both decline
from datetime import timedelta
from decimal import Decimal
from fractions import Fraction


class Left:
    def __divmod__(self, other):
        return NotImplemented if isinstance(other, Right) else ("left", type(other).__name__)


class Right:
    def __rdivmod__(self, other):
        return ("right", type(other).__name__)


class Below(Left):
    def __rdivmod__(self, other):
        return ("below", type(other).__name__)


def main():
    values = [7, True, 2.5, Decimal(7), Fraction(5, 2), timedelta(seconds=7), Left(), Right(), Below()]
    for x in values:
        for y in values:
            if {type(x), type(y)} == {float, Fraction}:
                continue  # (not supported yet)
            try:
                print(type(x).__name__, type(y).__name__, divmod(x, y))
            except TypeError as e:
                print(e)


main()
