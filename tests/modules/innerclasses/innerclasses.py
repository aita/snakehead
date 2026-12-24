# SPDX-License-Identifier: MIT
"""Classes defined inside another module's classes: m.A.B, an imported A's A.B, and those a subclass inherits."""
from __future__ import annotations
import shapes
from shapes import Circle, Shape
from shapes import Shape as S


def area(s: Shape, p: shapes.Shape.Point) -> int:
    return p.x + s.at.x


def main() -> None:
    c = Circle()
    print(c.is_round(), c.pick(), c.pick(Shape.Kind.ROUND)[0].label())
    p = shapes.Shape.Point(4)
    print(area(c, p.moved(2)), S.Point(1).unit.n, Circle.Point(3).x, Circle.origin().x)
    print(Shape.Kind.ROUND, repr(Shape.Kind("sq")), Shape.Kind["ROUND"], Shape.Level.HIGH + 1, Shape.Opt.A | Shape.Opt.B, Shape.Level.LOW < 2)
    print(repr(Shape.Level.LOW), repr(Shape.Opt.A), Shape.Kind, Shape.Point, Circle.Center, Shape.Point.Unit.NAME, Shape.Point.Unit)
    try:
        Shape.Kind("zz")
    except ValueError as e:
        print(e)
    try:
        Shape.Kind["NO".lower()]
    except KeyError as e:
        print(repr(e))
    k: dict[Shape.Kind, S.Point] = {Shape.Kind.ROUND: p}
    print(k[c.kind].x, isinstance(c.at, Circle.Center), isinstance(p, Circle.Center), type(c.at).__name__)
    a: shapes.Shape.Point = Circle.Center(5)
    if isinstance(a, Circle.Center):
        print(a.far())
    print(type(a).__qualname__, type(a).__name__, type(a).__module__)
    match c.kind:
        case Shape.Kind.ROUND:
            print("round")
        case Shape.Kind.SQUARE:
            print("square")


if __name__ == "__main__":
    main()
