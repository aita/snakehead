"""Loops over generators known only by their type, inside a generator: over a generator value
(held in a variable, so the loop leaves it open) and over an overridden generator method's
call (closed when the loop ends, early or not), with a try/finally in the inner generator."""
from collections.abc import Generator, Iterator


class Shape:
    def corners(self) -> Iterator[int]:
        try:
            yield 0
        finally:
            print("shape done")


class Square(Shape):
    def corners(self) -> Iterator[int]:
        try:
            for i in range(4):
                yield i * 90
        finally:
            print("square done")


def count(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield i


def doubled(src: Iterator[int]) -> Iterator[int]:
    for x in src:
        yield x * 2
        if x == 1:
            break
    yield -1


def all_corners(shapes: list[Shape]) -> Iterator[int]:
    for sh in shapes:
        for c in sh.corners():
            yield c + 1
            if c == 90:
                break


def main() -> None:
    src = count(4)
    for v in doubled(src):
        print("doubled", v)
    print("left", next(src))
    shapes: list[Shape] = [Shape(), Square()]
    for c in all_corners(shapes):
        print("all", c)
    for c in all_corners(shapes):
        print("first", c)
        break
    print("end")


if __name__ == "__main__":
    main()
