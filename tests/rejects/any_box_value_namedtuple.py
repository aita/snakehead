# error: 11:14: Point where Any is expected: Point is a value
from typing import Any, NamedTuple


class Point(NamedTuple):
    x: int
    y: int


def keep(p: Point) -> bool:
    a: Any = p
    return a is None


def main() -> None:
    print(keep(Point(1, 2)))


if __name__ == "__main__":
    main()
