"""A module that names Numeric and no decimal, checked for a Decimal since the program loads it."""
import geom
from decimal import Decimal

from geom import Vec, poly, total

D = Decimal
print(poly(3), poly(D("0.5")), poly(1.5), geom.half(2.0, 0.5))
print(total([D(1), D("2.25")], D(0)), total([1, 2], 0))
v = Vec(D("1.5"), D(1)) + Vec(D(1), D(2))
print(v.x, v.y, v.dot(v), v.longer(), Vec(1, 2).dot(Vec(3, 4)))
