"""Escape summaries through generic functions, generic methods, closures and instances of
generic classes."""
from collections.abc import Callable


class Hit:
    def __init__(self, n: int) -> None:
        self.n = n


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item

    def peek[U](self, x: U) -> U:
        return x

    def hold[U](self, x: U, keep: list[U]) -> None:
        keep.append(x)


def same[T](x: T) -> T:
    return x


def look[T](x: T) -> int:
    return 1


def keep_all[T](x: T, out: list[T]) -> None:
    out.append(x)


def main() -> None:
    a = Hit(1)
    print(look(a))                       # borrowed: a stays in the frame
    b = Hit(2)
    print(same(b).n)                     # returned by same: b escapes
    kept: list[Hit] = []
    keep_all(Hit(3), kept)               # kept
    box = Box(5)                         # a Box[int] in the frame
    print(box.item, box.peek(Hit(6)).n)  # peek returns its argument
    box.hold(Hit(7), kept)
    c = Hit(8)
    f: Callable[[], int] = lambda: c.n   # captured by a closure
    print(f(), len(kept))
    g: Callable[[Hit], int] = look       # a generic function as a value
    print(g(Hit(9)))


if __name__ == "__main__":
    main()
