# SPDX-License-Identifier: MIT
# Descriptors whose classes, and the classes that have them, are in other modules
import shapes
from shapes import Shape
from fields import Point
class Near(Shape):
    pass
s = Near()
s.size = 4
s.at = Point(6)
print(s.size, Shape.size.low, Near.size.low, shapes.Shape().size, s.at.x)
