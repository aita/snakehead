# SPDX-License-Identifier: MIT
from fields import Int, Keyed, Point, Typed
class Shape(Keyed):
    size = Int(2)
    at = Typed(Point, Point(3))
