# error: 12:19: replace() takes a dataclass instance, not a Point
from dataclasses import replace
from typing import NamedTuple


class Point(NamedTuple):
    x: int


def main() -> None:
    p = Point(1)
    print(replace(p, x=2))


if __name__ == "__main__":
    main()
