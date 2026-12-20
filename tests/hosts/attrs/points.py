"""Host classes of a C++ module from the register VM too (tests/vm_test.py; the VM has no form of
a script class deriving from one, nor of the runner's module variable, which attrs.py uses):
fields read, written and augmented, methods (a virtual one), properties with setters (one that
reports a ValueError), constructors with defaults, an object or None in an Optional parameter and
result.
"""
from shapes import Labeled, Point, Tag


def main() -> None:
    p = Point(3.0, 4.0)
    print(p.x, p.y, p.hits, p.norm2(), p.area, p.width_of("abcd"))
    p.step()
    p.hits += 2
    p.zoom = 2.5
    p.level += 3
    p.title = "t"
    p.title += "!"
    print(p.zoom, p.level, p.title, p.sets)
    try:
        p.zoom = -1.0
    except ValueError as e:
        print("ValueError:", e)
    t = Tag(7)
    q = Labeled(t, 1.0, 2.0)
    r = Labeled()
    print(q.tagged(), r.tagged(), q.tag_id(), r.tag_id(), q.x, r.label is None)
    lab = q.label
    print(lab is t, lab.id if lab is not None else -1)


main()
