# error: 7:5: a NamedTuple's field takes a plain default only
from dataclasses import field
from typing import NamedTuple


class Point(NamedTuple):
    x: int = field(default=0, repr=False)


def main() -> None:
    print(Point())


if __name__ == "__main__":
    main()
