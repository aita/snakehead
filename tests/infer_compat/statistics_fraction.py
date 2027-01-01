# differs: typed
# a float without a warning, where CPython gives a value of the type of the data
import statistics as s
from fractions import Fraction as F
from decimal import Decimal as D
print(s.mean([F(1, 2), F(1, 2)]), s.mean([D(1), D(2)]), s.median([F(1, 2)]))
a = s.mean([F(1, 2)]); print(a)
