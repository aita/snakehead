"""Host fields, constructors and module variables (G2), against shapes.pyi.

- fields of a host class read and written as its C++ members (floats, an int, a tuple);
- a host class made with its constructor, its default values filled in (None for a pointer);
- a script subclass without an __init__ made with the host constructor (`using Point::Point`),
  and one deriving from it (the constructors passed on);
- a script subclass's super().__init__(...) calling the host's init(...), from a direct
  subclass and from a grandchild through a script class without an __init__;
- a module variable of the host (counter), made by the runner before main runs;
- read-only host properties (Point.area, Labeled.label, which may be None) and a host method's
  str default value (Point.width_of);
- host properties with setters (Point.zoom, level, title): assigned and augmented, on a name, on
  self (in __init__ too, where it is no new field), through a field and through a call's result,
  the object and the value evaluated once each and in CPython's order;
- host functions taking and returning `X | None` of value types (std::optional in the host's C++):
  an int, a float, a str and a bool, given, None and left to their defaults.
- a host constructor that refuses its arguments (Tag): the exception is raised where the object is
  made, by the call alone, inside an expression, of a subclass with and without an __init__.
"""
from shapes import Labeled, Point, Tag, counter, greet, half, scaled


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


class Zoomer(Point):
    def __init__(self, z: float) -> None:
        super().__init__(1.0, 1.0)
        self.zoom = z
        self.level += 2
        self.steps = 0

    def step(self) -> None:
        self.steps += 1
        self.zoom *= 2.0
        self.level += self.steps
        self.title += "!"


class PlainTag(Tag):
    pass


class MadeTag(Tag):
    def __init__(self, id: int) -> None:
        super().__init__(id)
        print("not reached for", id)


def refused(k: int) -> int:
    try:
        t = Tag(k)
        print("made", t.id)
    except ValueError as e:
        print("refused:", e)
        return 0
    return t.id


def refusals() -> None:
    print(refused(3), refused(-1), refused(4))
    try:
        Tag(-2)
        print("not reached")
    except ValueError as e:
        print("alone:", e)
    try:
        print("not reached", Tag(-3).id)
    except ValueError as e:
        print("inside:", e)
    try:
        print("not reached", PlainTag(-4).id)
    except ValueError as e:
        print("without an __init__:", e)
    try:
        print("not reached", MadeTag(-5).id)
    except ValueError as e:
        print("with an __init__:", e)
    tags = [Tag(1)]
    try:
        tags.append(Tag(-6))
    except ValueError as e:
        print("argument:", e, len(tags))
    try:
        Tag(10**30)
        print("CPython takes it")
    except (ValueError, OverflowError):
        print("CPython takes it")


class Pair:
    def __init__(self) -> None:
        self.a = Point()
        self.b = Point()


def pick(p: Pair, note: str) -> Point:
    print("pick", note)
    return p.a


def value(v: float) -> float:
    print("value", v)
    return v


def setters() -> None:
    p = Point()
    print(p.zoom, p.level, p.title == "", p.sets)
    p.zoom = 3.0
    p.zoom += 1.0
    p.level = 7
    p.level -= 2
    p.level *= 3
    p.title = "t"
    p.title += "s"
    print(p.zoom, p.level, p.title, p.sets)
    z = Zoomer(1.5)
    print(z.zoom, z.level, z.sets, z.x)
    z.step()
    z.step()
    z.step()
    print(z.zoom, z.level, z.title, z.steps, z.sets)
    pr = Pair()
    pr.a.zoom = value(2.0)
    pr.a.zoom = 2.5
    pick(pr, "set").zoom = value(4.0)
    pick(pr, "aug").zoom += value(0.5)
    pr.b.level += 3
    pr.b.level += int(pr.a.zoom)
    print(pr.a.zoom, pr.a.sets, pr.b.level, pr.b.sets)
    q: Point = z
    q.level = -1
    print(z.level, q.zoom > 1.0)


def main() -> None:
    setters()
    refusals()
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
    k: int | None = 21
    print(scaled(), scaled(None), scaled(4), scaled(k, 3), scaled(n=5))
    s = scaled(7)
    if s is not None:
        print(s + 1)
    print(half(None), half(3.0))
    who: str | None = "ada"
    print(greet(None), greet(who), greet("bob", True), greet("eve", False), greet("x", None))


if __name__ == "__main__":
    main()
