"""snakehead.ffi: a cdata's type hint, Annotated[ffi.CData, "int *"], in every place a hint goes,
compiled and under CPython's cffi (tests/ffi_test.py compares the output)."""
from dataclasses import dataclass, field
from typing import Annotated, TypeAlias

from _tiny_structs import ffi, lib

Point: TypeAlias = Annotated[ffi.CData, "tiny_point *"]
Ints: TypeAlias = Annotated[ffi.CData, "int[]"]


def move(p: Point, dx: int, dy: int = 0) -> Point:
    lib.tiny_point_move(p, dx, dy)
    return p


def total(p: Annotated[ffi.CData, "int *"], n: int) -> int:
    return sum([p[i] for i in range(n)])


def last(xs: Ints) -> int:
    x: int = xs[len(xs) - 1]
    return x


def mix(a: Annotated[ffi.CData, "tiny_rgb"], b: Annotated[ffi.CData, "tiny_rgb"]) -> Annotated[ffi.CData, "tiny_rgb"]:
    return lib.helper_mix(a, b, 0.5)


def half(n: Annotated[ffi.CData, "unsigned char"]) -> int:
    return int(n) // 2


def find(points: list[Point], x: int) -> Point | None:
    for p in points:
        if p.x == x:
            return p
    return None


def null() -> Annotated[ffi.CData, "tiny_point *"]:
    return ffi.NULL


def past(p: Annotated[ffi.CData, "void *"], n: int) -> Annotated[ffi.CData, "void *"]:
    return p + n


def maybe(n: int) -> Point | None:
    return ffi.NULL if n == 0 else None


def either(p: Annotated[ffi.CData, "int *"] | int) -> int:
    if isinstance(p, int):
        return p
    x: int = p[0]
    return x


def quoted(p: "Annotated[ffi.CData, 'int *']") -> int:
    x: int = p[0]
    return x


def untyped(p: Annotated[ffi.CData, "void *"]) -> bool:
    return bool(p == ffi.NULL)


@dataclass
class Shape:
    name: str
    at: Point
    cells: Annotated[ffi.CData, "int[4]"]
    more: list[Point] = field(default_factory=list)


class Box[T]:
    def __init__(self, value: T) -> None:
        self.value = value

    def get(self) -> T:
        return self.value


class Cursor:
    def __init__(self, first: Point | None) -> None:
        self.at: Point | None = first

    def step(self) -> None:
        if self.at is not None:
            self.at = self.at.next if self.at.next else None


def functions() -> None:
    p: Point = ffi.new("tiny_point *", {"x": 1, "y": 2})
    q = move(move(p, 1), 0, 5)
    print(q, q == p, p.x, p.y)
    a: Annotated[ffi.CData, "tiny_rgb *"] = ffi.new("tiny_rgb *", [0, 10, 200])
    b = ffi.new("tiny_rgb *", [100, 20, 0])
    c = mix(a[0], b[0])
    print(c.r, c.g, c.b, half(ffi.cast("unsigned char", 300)))
    for i in range(2):
        m = maybe(i)
        print(m is None, m is not None and m == ffi.NULL)
    five = ffi.new("int *", 5)
    print(either(4), either(five), quoted(five))
    print(null() == ffi.NULL, untyped(ffi.NULL), untyped(p), untyped(ffi.new("int[2]")))


def arrays() -> None:
    xs = ffi.new("int[3]", [4, 5, 6])
    ys = ffi.new("int[]", [7, 8])
    print(total(xs, 3), total(ys, 2), total(xs + 1, 2), last(xs), last(ys))
    same: Ints = xs
    decayed: Annotated[ffi.CData, "int *"] = xs
    one: Annotated[ffi.CData, "int *"] = xs + 1
    print(past(one, 1) == xs + 2, past(one, -1) == xs, past(xs, 2) == xs + 2)
    # an array stays the array it is, whatever the hint says
    print(same, decayed, len(same), ffi.sizeof(decayed), decayed == xs)
    nothing: Annotated[ffi.CData, "int *"] = ffi.NULL
    print(nothing)
    for p in (decayed, nothing):
        try:
            print(p[3])
        except (IndexError, RuntimeError) as e:
            print(type(e).__name__, e)


def containers() -> None:
    points: list[Point] = [ffi.new("tiny_point *", {"x": i * i}) for i in range(4)]
    found = find(points, 4)
    print(found is not None and found == points[2], find(points, 5) is None)
    by_name: dict[str, Point] = {}
    for i, p in enumerate(points):
        by_name[f"p{i}"] = p
    pair: tuple[Point, int] = (by_name["p3"], 3)
    print(sorted(by_name), pair[0].x, pair[1])


def classes() -> None:
    s = Shape("s", ffi.new("tiny_point *", {"x": 9}), ffi.new("int[4]", [1, 2]))
    s.more.append(move(s.at, 1))
    print(s.name, s.at.x, list(s.cells), len(s.more), s.more[0] == s.at)
    print(Box(s.cells).get()[1], Box(ffi.new("char *", b"c")).get()[0])
    end = ffi.new("tiny_point *", {"x": 2})
    cursor = Cursor(ffi.new("tiny_point *", {"x": 1, "next": end}))
    while cursor.at is not None:
        print(cursor.at.x)
        cursor.step()


def main() -> None:
    functions()
    arrays()
    containers()
    classes()


if __name__ == "__main__":
    main()
