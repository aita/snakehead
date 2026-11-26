"""Generic classes with bounded and constrained type parameters: a value of the parameter is
used as its bound (methods, fields, an int's operators)."""


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0


class Rect(Shape):
    def __init__(self, w: float, h: float) -> None:
        super().__init__("rect")
        self.w = w
        self.h = h

    def area(self) -> float:
        return self.w * self.h


class Gallery[S: Shape]:
    def __init__(self, first: S) -> None:
        self.items: list[S] = [first]

    def add(self, s: S) -> None:
        self.items.append(s)

    def total(self) -> float:
        t = 0.0
        for s in self.items:
            t += s.area()
        return t

    def names(self) -> str:
        return ", ".join([s.name for s in self.items])

    def biggest(self) -> S:
        best = self.items[0]
        for s in self.items:
            if s.area() > best.area():
                best = s
        return best


class Tally[N: (int, float)]:
    def __init__(self, start: N) -> None:
        self.total: N = start

    def add(self, n: N) -> None:
        self.total = self.total + n

    def over(self, limit: N) -> bool:
        return self.total > limit


def main() -> None:
    g = Gallery(Rect(1.0, 2.0))
    g.add(Rect(3.0, 1.5))
    print(g.total(), g.names(), g.biggest().w)
    shapes: Gallery[Shape] = Gallery(Shape("dot"))
    shapes.add(Rect(2.0, 2.0))
    print(shapes.total(), shapes.names(), shapes.biggest().name)
    ints = Tally(3)
    ints.add(4)
    floats: Tally[float] = Tally(0.5)
    floats.add(0.25)
    print(ints.total, ints.over(5), floats.total, floats.over(1.0))


if __name__ == "__main__":
    main()
