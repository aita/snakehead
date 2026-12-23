# The compiler's frame placement, checked by the verified escape analysis (formal/theories/Escape.v):
# an object it puts in its function's frame is never returned, stored in a field, or passed to a
# parameter the callee keeps. tests/formal_test.py also runs it under the verified interpreter and CPython.
from dataclasses import dataclass


@dataclass
class Point:
    x: int
    y: int


@dataclass
class Box:
    p: Point | None


def norm1(p: Point) -> int:             # borrows p: only reads it
    return abs_(p.x) + abs_(p.y)


def abs_(a: int) -> int:
    return -a if a < 0 else a


def make(x: int) -> Point:
    return Point(x, x)                  # returned: on the heap


def keep(b: Box, p: Point) -> None:     # keeps p (stores it): its argument is on the heap
    b.p = p


def main() -> None:
    q = Point(3, -4)                    # lent to norm1 only: in main's frame
    print(norm1(q))
    r = Point(1, 2) if norm1(q) > 5 else Point(5, 6)   # both in the frame
    print(norm1(r))
    b = Box(None)
    keep(b, Point(7, 8))                # passed to a parameter that keeps it: on the heap
    print(norm1(make(2)))
    if b.p is not None:
        print(norm1(b.p))


main()
