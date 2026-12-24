"""Objects stored as Any: the box is a value, so an object boxed in a local stays in the frame,
and one whose box escapes (into a list[Any], a field, a result) goes on the heap with it."""
from typing import Any

from snakehead.pragma import noalloc


class Point:
    def __init__(self, x: int) -> None:
        self.x = x


class Holder:
    def __init__(self) -> None:
        self.item: Any = None


def x_of(v: Any) -> int:
    if isinstance(v, Point):
        return v.x
    return -1


@noalloc
def local_box() -> int:
    a: Any = Point(1)   # frame: the box stays in this function
    return x_of(a)


def kept(xs: list[Any]) -> None:
    xs.append(Point(2))   # heap: stored in a list through its box


def held(h: Holder) -> None:
    h.item = Point(3)   # heap: stored in a field through its box


def given() -> Any:
    return Point(4)   # heap: returned in its box


def narrowed_back() -> int:
    b: Any = Point(5)
    if isinstance(b, Point):
        p = b   # the same object, read back from the box: still the frame's
        return p.x
    return 0


def main() -> None:
    xs: list[Any] = []
    kept(xs)
    h = Holder()
    held(h)
    print(local_box(), len(xs), x_of(h.item), x_of(given()), narrowed_back())


if __name__ == "__main__":
    main()
