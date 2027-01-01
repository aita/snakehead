# snakehead: mode=python
from decimal import Decimal

d = Decimal("0.0")
print(d == 0, d != 0, d == 0.5, 0 == d, d == "x", Decimal("0.5") == 0.5, d == None)
print(sum([Decimal("1.5"), Decimal(2)]))
