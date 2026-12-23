"""Cached functions of another module, called, read and cleared from here."""

import cachelib
from cachelib import square, through
from cachelib import square as sq

print(square(2), cachelib.square(2), sq(2), square(x=2), square(2, "n"))
print(through(2), through(2), through(3))
print(square.cache_info(), cachelib.square.cache_info() == sq.cache_info())
cachelib.square.cache_clear()
print(square.cache_info(), [f(4) for f in [through, through]])
info = square.cache_info()
print(info.hits, info.misses, info.maxsize is None, info.currsize)
shape = cachelib.Shape(4)
print(shape.area(), shape.area(), shape.area(k=2), cachelib.Shape(4).area(k=2))
