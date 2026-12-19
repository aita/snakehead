# SPDX-License-Identifier: MIT
from dataclasses import dataclass


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0

    def describe(self) -> str:
        return f"{self.name} with area {self.area():.2f}"


class Rect(Shape):
    def __init__(self, w: float, h: float) -> None:
        super().__init__("rect")
        self.w = w
        self.h = h

    def area(self) -> float:
        return self.w * self.h


class Circle(Shape):
    def __init__(self, r: float) -> None:
        super().__init__("circle")
        self.r = r

    def area(self) -> float:
        return 3.14159 * self.r * self.r


@dataclass
class Point:
    x: int
    y: int = 0

    def dist2(self) -> int:
        return self.x * self.x + self.y * self.y


class Counter:
    def __init__(self) -> None:
        self.count = 0

    def bump(self) -> int:
        self.count += 1
        return self.count


def main() -> None:
    shapes: list[Shape] = [Rect(2.0, 3.0), Circle(1.0), Rect(1.5, 1.5)]
    total = 0.0
    for s in shapes:
        print(s.describe())
        total += s.area()
    print(f"total {total:.3f}")
    p = Point(3, 4)
    q = Point(3)
    print(p, q, p.dist2(), p == Point(3, 4), p == q)
    pts = [Point(i, i * i) for i in range(4)]
    print(pts)
    c = Counter()
    c.bump()
    c.bump()
    print(c.bump(), isinstance(shapes[0], Rect), isinstance(shapes[1], Rect))


main()
