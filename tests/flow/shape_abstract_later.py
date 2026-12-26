# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
from abc import ABC, abstractmethod
class Shape(ABC):
    @abstractmethod
    def area(self):
        ...
    def describe(self):
        return type(self).__name__ + " " + str(self.area())
class Sq(Shape):
    def __init__(self, s):
        self.s = s
    def area(self):
        return self.s * self.s
def total(shapes):
    t = 0
    for s in shapes:
        t += s.area()
    return t
print(total([Sq(2), Sq(3)]), Sq(2).describe())
class Circ(Shape):
    def __init__(self, r):
        self.r = r
    def area(self):
        return 3.5 * self.r
class Named(Shape):
    def area(self):
        return "big"
print(total([Sq(2), Circ(2)]), Circ(1).describe(), Named().describe())
try:
    print(total([Sq(1), Named()]))
except TypeError as e:
    print("TypeError", e)
