"""Classes without hints: fields from __init__, containers filled by methods, fields that
start as None, methods from their calls, overrides from their base class."""


class Inventory:
    def __init__(self, owner):
        self.owner = owner
        self.items = []
        self.counts = {}
        self.last = None

    def add(self, name, n):
        self.items.append(name)
        self.counts[name] = self.counts.get(name, 0) + n
        self.last = name

    def total(self):
        t = 0
        for name in self.items:
            t += self.counts[name]
        return t

    def __str__(self):
        return f"{self.owner}: {len(self.items)} kinds"


class Shape:
    def __init__(self, name):
        self.name = name

    def area(self):
        return 0.0

    def describe(self):
        return self.name + " of area " + str(self.area())


class Square(Shape):
    def __init__(self, side):
        super().__init__("square")
        self.side = side

    def area(self):
        return self.side * self.side


class Circle(Shape):
    def __init__(self, r):
        super().__init__("circle")
        self.r = r

    def area(self):
        return 3.0 * self.r * self.r


class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __eq__(self, other):
        if not isinstance(other, Point):
            return False
        return self.x == other.x and self.y == other.y

    def moved(self, dx, dy):
        return Point(self.x + dx, self.y + dy)


def largest(shapes):
    best = shapes[0]
    for s in shapes:
        if s.area() > best.area():
            best = s
    return best


def main():
    inv = Inventory("ann")
    inv.add("apple", 3)
    inv.add("pear", 2)
    inv.add("apple", 1)
    print(inv, inv.total(), inv.last)
    shapes = [Square(2.0), Circle(1.5), Square(1.0)]
    for s in shapes:
        print(s.describe())
    print(largest(shapes).name)
    p = Point(1, 2)
    q = p.moved(2, 3)
    print(q.x, q.y, p == Point(1, 2), p == q)


if __name__ == "__main__":
    main()
