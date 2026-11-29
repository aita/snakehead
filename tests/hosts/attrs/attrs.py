"""Host fields, constructors and module variables (G2), against shapes.pyi.

- fields of a host class read and written as its C++ members (floats, an int, a tuple);
- a host class made with its constructor, its default values filled in (None for a pointer);
- a script subclass without an __init__ made with the host constructor (`using Point::Point`),
  and one deriving from it (the constructors passed on);
- a script subclass's super().__init__(...) calling the host's init(...), from a direct
  subclass and from a grandchild through a script class without an __init__;
- a module variable of the host (counter), made by the runner before main runs;
- read-only host properties (Point.area, Labeled.label, which may be None) and a host method's
  str default value (Point.width_of).
"""
from shapes import Labeled, Point, Tag, counter


class Walker(Point):
    def step(self) -> None:
        self.x += 1.5
        self.hits += 1


class Runner(Walker):
    pass


class Named(Labeled):
    def __init__(self, tag: Tag, name: str) -> None:
        super().__init__(tag, 2.0, 3.0)
        self.name = name


class Middle(Point):
    pass


class Grand(Middle):
    def __init__(self, k: float) -> None:
        super().__init__(k, k * 2.0)
        self.k = k


def main() -> None:
    p = Point()
    print(p.x, p.y, p.hits, p.cell)
    q = Point(1.0, 2.0)
    q.x = q.x + 0.25
    q.cell = (3, 4)
    q.hits += 2
    print(q.x, q.y, q.cell, q.hits, q.norm2())
    w = Walker(5.0, 6.0)
    for _ in range(3):
        w.step()
    print(w.x, w.y, w.hits)
    r = Runner(-1.0)
    r.step()
    print(r.x, r.y, r.hits)
    n = Named(Tag(9), "nine")
    print(n.x, n.y, n.tagged(), n.tag_id(), n.name)
    lab = Labeled()
    print(lab.tagged(), lab.tag_id(), lab.x, lab.y)
    lab2 = Labeled(Tag(), 7.0)
    print(lab2.tagged(), lab2.tag_id(), lab2.x, lab2.y)
    g = Grand(1.5)
    print(g.x, g.y, g.k)
    m = Middle(4.0)
    print(m.x, m.y)
    counter.bump()
    counter.bump()
    print(counter.n)
    print(q.area, Point(2.0, 4.0).area, w.area, q.width_of(), q.width_of("abcd"))
    print(lab.label is None, n.label is None)
    label = n.label
    if label is not None:
        print(label.id)


if __name__ == "__main__":
    main()
