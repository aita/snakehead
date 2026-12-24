"""The first module of the roster test: it has a main guard, whose call a host does not run."""
import sys

import kit.tools
from kit.tools import Point

print("roster is imported")


def leave(status: int) -> None:
    sys.exit(status)


def middle(a: Point, b: Point) -> Point:
    return Point((a.x + b.x) // 2, (a.y + b.y) // 2)


def total(xs: list[int]) -> int:
    xs.append(0)
    return sum(xs)


def main() -> None:
    print("the program's own main", kit.tools.level("low"))


if __name__ == "__main__":
    main()
