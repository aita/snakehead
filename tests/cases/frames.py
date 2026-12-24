"""Objects in their function's frame: built again in a loop, aliased,
changed through borrowed parameters, virtual calls on them, recursion, a
@noalloc function that makes one, and a fault while some are alive."""
from dataclasses import dataclass

from snakehead.pragma import noalloc


@dataclass
class Vec:
    x: float
    y: float

    def length2(self) -> float:
        return self.x * self.x + self.y * self.y


class Shape:
    def __init__(self, w: float) -> None:
        self.w = w

    def area(self) -> float:
        return self.w * self.w


class Circle(Shape):
    def area(self) -> float:
        return 3.0 * self.w * self.w


def scale(v: Vec, k: float) -> None:
    v.x *= k
    v.y *= k


def total_area(s: Shape) -> float:
    return s.area()


@noalloc
def dist2(ax: float, ay: float, bx: float, by: float) -> float:
    d = Vec(bx - ax, by - ay)
    return d.length2()


def depth(n: int) -> int:
    v = Vec(float(n), 1.0)
    if n == 0:
        return int(v.x)
    return depth(n - 1) + int(v.y)


def main() -> None:
    acc = 0.0
    for i in range(5):
        v = Vec(float(i), 2.0)
        scale(v, 0.5)
        acc += v.length2()
    print(acc)
    a = Vec(1.0, 1.0)
    b = a
    scale(b, 3.0)
    print(a.x, b.y)
    shapes = 0.0
    for k in range(3):
        s: Shape = Shape(float(k))
        if k % 2 == 0:
            s = Circle(float(k))
        shapes += total_area(s)
        print(k, s.area())
    print(shapes, dist2(0.0, 0.0, 3.0, 4.0), depth(5))
    xs = [1, 2, 3]
    w = Vec(7.0, 8.0)
    print(w.x, w.length2())
    print(xs[int(w.y)])


if __name__ == "__main__":
    main()
