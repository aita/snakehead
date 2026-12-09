"""Joins of what the calls give, as mypy joins them: a field assigned a parameter whose
default is None (T | None), a field assigned objects of sibling classes (their nearest common
base), and a list literal of sibling objects."""


class Shape:
    def area(self):
        return 0.0


class Square(Shape):
    def area(self):
        return 4.0


class Circle(Shape):
    def area(self):
        return 3.0


class Leaf:
    def __init__(self, v):
        self.v = v


class Pair:
    def __init__(self, val, extra=None):
        self.val = val
        self.extra = extra


class Link:
    def __init__(self, val, nxt=None):
        self.val = val
        self.nxt = nxt


class Holder:
    def __init__(self, shape):
        self.shape = shape


def total(head):
    t = head.val
    node = head.nxt
    while node is not None:
        t += node.val
        node = node.nxt
    return t


def main():
    a = Pair(1, Leaf(2))
    b = Pair(3)
    print(a.val, a.extra is None, b.extra is None)
    print(total(Link(1, Link(2, Link(3)))))
    h = Holder(Square())
    k = Holder(Circle())
    print(h.shape.area() + k.shape.area())
    shapes = [Square(), Circle(), Square()]
    print(sum((s.area() for s in shapes), 0.0))


if __name__ == "__main__":
    main()
