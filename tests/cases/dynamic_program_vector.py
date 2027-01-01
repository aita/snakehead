# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A class with __slots__ and the operators, copied.
import copy, operator, functools
class Vec:
    __slots__ = ("x", "y")
    def __init__(self, x=0, y=0): self.x = x; self.y = y
    def __iter__(self): yield self.x; yield self.y
    def __eq__(self, o): return tuple(self) == tuple(o)
    def __repr__(self): return "Vec(%s, %s)" % tuple(self)
    __add__ = lambda s, o: Vec(*map(operator.add, s, o))
    def __truediv__(self, k): return Vec(self.x / k, self.y / k)
    def __abs__(self): return (self.x ** 2 + self.y ** 2) ** .5
    def __matmul__(self, o): return sum(map(operator.mul, self, o))
    def __round__(self, n=None): return Vec(round(self.x, n), round(self.y, n))
    def __pos__(self): return self
    def __invert__(self): return Vec(self.y, self.x)
v = Vec(3, 4)
print(v + Vec(1, 1), abs(v), v @ v, round(v / 3, 2), ~v, +v is v, v == (3, 4), copy.copy(v), copy.deepcopy([v, v])[0] == v, functools.reduce(operator.add, [v] * 3))
try: v.z = 1
except AttributeError as e: print(e)
x, y = v; print(x, y, *v, [*v, 5], max(v), dict(zip("xy", v)))
